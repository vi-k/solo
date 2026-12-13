part of 'solo.dart';

/// A job of a controller: [Job] plus the queue.
///
/// Returned by [Solo.job], [Solo.enqueueJob] and [Solo.enqueue]. The queue
/// belongs to the controller, so [isQueued] lives here and not on the handle
/// every job has. It is a [ChildJob], so a body runs one as its child with
/// `ctx.run`, and it has no `start` of its own: the queue or the parent starts
/// it.
abstract interface class SoloJob<T> implements ChildJob<T> {
  /// Whether the job waits in the controller's queue.
  bool get isQueued;

  /// The lane this job runs in, or `null` for a job of a [Solo] and for a
  /// job not queued or run yet.
  ///
  /// A root job runs in the lane that queued it, and says so from that call
  /// on, a job the call ends at once included; a child runs in the lane of
  /// the job whose body runs it, whichever lane made it. The lane stays
  /// after the job ends.
  ///
  /// See [Declaring lanes](https://github.com/vi-k/solo/blob/main/packages/solo/doc/lanes.md#declaring-lanes)
  /// on the lanes page.
  SoloLaneId? get lane;
}

final class _SoloJob<S extends Object, W extends S, T> extends JobBase<T>
    implements SoloJob<T> {
  /// The core that made this job: the one queue the job goes into, and the
  /// one [isQueued], [adoptedBy] and [cancelWith] look at.
  final _SoloLaneCore<S> _destination;

  /// The core whose pump runs this job, kept after its end: for a root job
  /// the core that queued it, for a child the core its parent runs in.
  /// `null` until the job is queued or adopted.
  _SoloLaneCore<S>? _execution;

  SoloController<S> get _solo => _destination.controller;

  /// Let go of when the job is over, the way the core lets go of its own
  /// body and of the parent chain. A body runs once, and the handlers of
  /// a job that has an outcome have had their turn; kept after that, they
  /// hold everything they captured -- a controller, a connection, a
  /// buffer -- and `_parentJob` holds a whole tree of jobs that are over,
  /// for as long as anyone holds this handle. A handle is held exactly to
  /// be read later.
  Future<T> Function(SoloContext<S, W> ctx)? _body;
  S Function(S, Object, StackTrace)? _ifFailed;
  S Function(S, Cancelled)? _ifCancelled;

  /// Names the errors the job expects; see `Solo.job`.
  ///
  /// Not let go of in [finished], unlike the handlers above: a [Failed] nobody
  /// observed goes to its answer a microtask after the job is over, and the
  /// answer asks this predicate.
  ///
  /// For a child without a predicate of its own, [adoptedBy] fills it with the
  /// parent's. The predicate is copied rather than read through `_parentJob`,
  /// because `_parentJob` is let go of in [finished], and the answer for
  /// a branch or for a [Failed] nobody observed comes later.
  bool Function(Object error)? _isExpectedError;

  /// Asked once, before the start; [finished] lets go of it, and of all it
  /// captured, along with the body.
  bool Function(W state)? _canStart;

  /// The keep rule outlives the job on purpose: a context that leaked out
  /// of a body reads the state through it long after the outcome, and the
  /// cancellation it builds from a rejection is the whole diagnosis it has
  /// to offer.
  final bool Function(W state)? _keepWhile;
  _AccumulationGroup<Object?>? _accumulation;

  /// This job's place in the queue of [_destination]; `null` while it is
  /// in none.
  _QueueEntry<S>? _queueEntry;

  /// This job's place among the queued jobs of its key; `null` while it is
  /// in no queue or has no key.
  _IndexEntry<S>? _keyEntry;

  /// This job's place among the queued groups of its accumulator; `null`
  /// while it is in no queue or carries no group.
  _IndexEntry<S>? _ownerEntry;

  /// The place of this job in the order of the queue of a pool, set by that
  /// queue whenever it inserts the job; a lane and a [Solo] leave it `0`.
  int _seq = 0;

  /// The number a pool gives each of its root jobs when it queues it, and a
  /// child takes from its parent: what tells a write of another job of the
  /// pool from one of this job's own work. A lane and a [Solo] leave it `0`.
  int _writer = 0;

  /// The revision of the state this job saw last, by a read or by a write
  /// of its own; `null` before the first.
  int? _seenRevision;
  _SoloJob<S, S, Object?>? _parentJob;
  final bool _hasStateHandlers;
  bool _stateCorrectionRevoked = false;
  bool _bodyEntered = false;

  /// Whether the controller has taken this handle already.
  ///
  /// The status and the queue together nearly say it, and for a moment
  /// they do not: a job the pump has taken out and not yet started is
  /// `created` and not queued, and a hook running right then — the error
  /// hook of a rule that threw — would be handed a job that looks brand
  /// new.
  var _taken = false;

  /// Whether the controller has decided how this job, which has not
  /// started, ends, and has not ended it yet.
  ///
  /// Set before the line of [Solo.debug] that says the decision: the
  /// callback is foreign code, and a cancellation it makes of this job, or
  /// a [Policy.droppable] call that would take this job for its key, would
  /// otherwise undo the decision the line has just announced.
  var _ending = false;

  /// The call that has this job now: it is going to end the job, before
  /// the line of [Solo.debug] that says so. See [_SoloClaim].
  ///
  /// A cancellation made of the job meanwhile waits in [_waiting], and a
  /// [Policy.droppable] call or a lookup of the controller looks past it.
  /// A cancelling close made meanwhile leaves it to that call too, and waits
  /// for its end: see [_closedUnderClaim].
  _SoloClaim<S>? _owner;

  /// What was asked of this job while a call had it, in the order asked:
  /// made when the call lets go of it without ending it, as if asked right
  /// after that call. See [_drainWaiting].
  List<_Request>? _waiting;

  /// Whether a cancelling close took this job out of its queue while
  /// another call had it: the job is that call's to remove still, and
  /// [SoloQueue.remove] takes it as if it were queued. The close asked it
  /// to cancel too, and that waits in [_waiting] for the call to let go.
  var _closedUnderClaim = false;

  /// The call that is asking this job, another call's, to end in the place
  /// of its [_ClaimRequest]: the cancellation it asks takes that place in
  /// [_waiting]. See [_SoloClaim.end].
  _SoloClaim<S>? _askingFor;

  /// The call of the [Policy.restart] that queued this job, which holds the
  /// running job of its key to cancel for it. Let go of when the end of
  /// this job is decided first: the restart has nothing left to cancel it
  /// for, and a call made from then on finds it as a call made after the
  /// restart does. See [_decideEnd].
  _SoloClaim<S>? _heldFor;

  /// Marks the end of this job decided, before the line that says so: see
  /// [_ending]. A restart that holds the running job of its key for this
  /// one lets go of it here, before that line, and not once this job is
  /// over: from here a call finds that job as a call made after the
  /// restart does. See [_SoloClaim._letGoOfRoot].
  void _decideEnd() {
    _ending = true;
    _heldFor?._letGoOfRoot();
  }

  /// Whether a lookup of the controller looks past this job: a call has
  /// it, and is going to end it. See [_SoloClaim.hides].
  bool get _hidden => _owner?.hides(this) ?? false;

  /// Makes what [_waiting] holds, in order, until one request ends or
  /// cancels this job, or hands it over to a call that waits for it: what
  /// comes after that waits for that call. One that throws -- a removal
  /// whose key throws -- does not take the next ones away: the first error
  /// is rethrown after them.
  ///
  /// A cancellation made from here that [cancelWith] gives to a call whose
  /// root it reaches would end the loop with the rest of the requests left
  /// out. It does not come to that: only [_SoloClaim.release] drains a
  /// descendant, and by then the root is let go of; a root is handed over
  /// only to a call that is alive, nested in the one that had it, and over
  /// before it.
  void _drainWaiting() {
    final waiting = _waiting;
    if (waiting == null) return;
    _waiting = null;
    (Object, StackTrace)? failure;
    for (final (index, request) in waiting.indexed) {
      if (isFinished || isCancelled || _owner != null) break;
      switch (request) {
        case _CancelRequest(:final cancelled, :final rejectable):
          try {
            cancelWith(cancelled, rejectable: rejectable);
          } on Object catch (error, stackTrace) {
            failure ??= (error, stackTrace);
          }
        case _ClaimRequest<S>(:final claim):
          if (claim._hand(this)) {
            _waiting = [...waiting.skip(index + 1), ...?_waiting];
          }
        case _ClaimRequest():
          break;
      }
    }
    if (failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  _SoloJob(
    this._destination,
    Future<T> Function(SoloContext<S, W> ctx) body, {
    required super.key,
    required bool Function(W state)? canStart,
    required bool Function(W state)? keepWhile,
    required super.cancellable,
    required super.timeout,
    required super.describe,
    required super.observer,
    S Function(S, Object, StackTrace)? ifFailed,
    S Function(S, Cancelled)? ifCancelled,
    bool Function(Object error)? isExpectedError,
  }) : _body = body,
       _canStart = canStart,
       _keepWhile = keepWhile,
       _ifFailed = ifFailed,
       _ifCancelled = ifCancelled,
       _isExpectedError = isExpectedError,
       _hasStateHandlers = ifFailed != null || ifCancelled != null;

  @override
  bool get isQueued => _destination.queue._has(this);

  @override
  SoloLaneId? get lane => _execution?.id;

  /// The result type this job was created with.
  ///
  /// Read off the instance rather than matched against a type argument:
  /// two jobs under one key have to be the same operation, and `is`
  /// answers yes to a supertype — to every job at all when the type
  /// asked about is `void`.
  Type get _resultType => T;

  @override
  void adoptedBy(JobContextBase parent) {
    if (parent is! _SoloContext<S, S, Object?> ||
        !identical(parent._solo, _solo)) {
      throw ArgumentError.value(
        '$this',
        'child',
        // A lane's child runs in a body of any lane of its controller, so
        // the text names the controller and not the lane.
        _destination.id == null
            ? 'runs as a child only in a body of the Solo that made it'
            : 'runs as a child only in a body of the controller that made it',
      );
    }
    if (_destination.queue._has(this)) {
      throw StateError('$this is queued and cannot be run as a child');
    }
    // Taken already, and still `created`: a rule of the child's own runs it
    // again while the first adoption is asking that rule. The core lets a
    // `created` job in, and a second adoption would start it with nobody
    // waiting for it.
    if (_taken) {
      throw StateError('$this has already been enqueued or run');
    }
    // Cancelled before anyone ran it: the core asks who may take it and
    // starts nothing. Taking it would refuse it to the next parent, move it
    // into a lane it never ran in and hold the parent from a job that is
    // over.
    if (isFinished) return;
    // Adoption is the controller taking the handle, the same as `enqueueJob`:
    // from here nothing else may take it, and a rule of the child's own — asked
    // a moment later, while the child is still `created` and in no list — must
    // not be able to put it in the queue.
    _taken = true;
    // The child runs where its parent runs, whichever core made it.
    _execution = parent._job._execution;
    // A write of a child is the work of its root, and not of another job of
    // the pool.
    _writer = parent._job._writer;
    _parentJob = parent._job;
    // A predicate of its own is stronger; a child without one -- `ctx.child`,
    // `each`, a `job(...)` made without it -- takes the one of the job whose
    // body starts it.
    _isExpectedError ??= parent._job._isExpectedError;
  }

  @override
  void cancelWith(Cancelled cancelled, {bool rejectable = true}) {
    // Its end is decided and about to be made, or made: see [_ending]. Not
    // kept for a call either: a job over has no cancellation to wait for.
    if (_ending || isFinished) return;
    // A running job a call does not have, whose ancestor that call is about
    // to cancel: the cascade of that cancellation ends it at once, and is
    // the end the call takes it for, as [_SoloClaim.takeTree] takes the
    // descendants it finds. Not a job that has not started: the refusal the
    // core makes of a child of a doomed job, or a cancel from the start rule
    // of a child, turns it away now. Not a cascade either: it comes once its
    // parent is cancelled, and the walk ends there.
    if (_owner == null &&
        isRunning &&
        _SoloClaim._live > 0 &&
        !_isCascade(cancelled)) {
      if (_SoloClaim._reach<S>(_parentJob) case (:final claim, :final root)) {
        claim.take(this, _ClaimKind.below, root: root);
      }
    }
    // The deadline the section held back as the call took the job goes to
    // the core as it lands: see [_ClaimEntry.held]. So does a cancellation
    // that cannot be turned down, of a job the call took for the
    // cancellation its section holds back while the section is open: the
    // core lays that one over whatever the section holds back at once, the
    // call's own among them, and its place in the order decides nothing.
    if (_owner case final owner?
        when !identical(cancelled, owner._jobs[this]?.held) &&
            !(!rejectable &&
                _inSection &&
                owner._jobs[this]?.kind == _ClaimKind.order)) {
      if (owner._isBelow(this) && _isCascade(cancelled)) {
        // The cascade of the cancellation the call asked of an ancestor, or
        // of one the parent made of itself: that is an end the call took it
        // for. See [_SoloClaim.takeTree].
        _owner = null;
      } else {
        // A call is about to end it: the cancellation waits for that call
        // to let go of it, in the place of the call that asks it, if it
        // waits there too. See [_owner] and [_askingFor].
        final request = _CancelRequest(cancelled, rejectable: rejectable);
        final waiting = _waiting ??= [];
        final asking = _askingFor;
        final place = asking == null
            ? -1
            : waiting.indexWhere(
                (other) =>
                    other is _ClaimRequest<S> && identical(other.claim, asking),
              );
        if (place < 0) {
          waiting.add(request);
        } else {
          waiting[place] = request;
        }
        return;
      }
    }
    final queue = _destination.queue;
    final queued = queue._has(this);
    // A job the pump holds between the queue and the start is queued work
    // too: it has not run a line, and a `cancellable: false` one turns
    // down a rejectable cancellation the same way. Left to the core it
    // would not: a job that has not started is `created`, and `created` is
    // finished without asking.
    if (queued || identical(this, _destination.inTransition)) {
      if (!cancellable && rejectable) {
        SoloController._debug(
          () => _destination.said('remove $this: not cancellable'),
        );
        return;
      }
      if (queued) {
        queue._unlink(this);
        // Diagnostics may add another event synchronously. Detach first so
        // the group being cancelled can no longer receive it.
        _decideEnd();
        SoloController._debug(
          () => _destination.said('remove $this: $cancelled'),
        );
      }
    }
    super.cancelWith(cancelled, rejectable: rejectable);
  }

  /// Whether [cancelled] is the cascade of the cancellation of this job's
  /// parent: a [ParentCancelReason] whose cause is the very cancellation the
  /// parent has. One made by hand, with no cause or with another one, is
  /// not.
  bool _isCascade(Cancelled cancelled) {
    final reason = cancelled.reason;
    final parent = _parentJob;
    return reason is ParentCancelReason &&
        parent != null &&
        reason.cause != null &&
        identical(reason.cause, parent.pendingCancel);
  }

  /// A rejection description if [state] fails the start rules, else null.
  String? _rejectStart(S state) {
    if (state is! W) {
      return 'is not $W';
    }
    final canStart = _canStart;
    if (canStart != null && !canStart(state)) {
      return 'canStart';
    }
    // The keep rules against the state as it is now: `canStart` is the
    // caller's code, and it may write the state while it answers. It is
    // not asked again — it said yes, and whatever it did is done.
    return _rejectKeep(_solo._state);
  }

  /// A rejection description if [state] fails the keep rules, else null.
  ///
  /// `keepWhile` cannot write the state while it answers — the write
  /// throws [StateError] — so the answer is about the state the controller
  /// has now.
  String? _rejectKeep(S state) {
    if (state is! W) {
      return 'is not $W';
    }
    final keepWhile = _keepWhile;
    if (keepWhile == null) {
      return null;
    }
    final bool keep;
    _solo._askingKeepWhile++;
    try {
      keep = keepWhile(state);
    } finally {
      _solo._askingKeepWhile--;
    }
    return keep ? null : 'keepWhile';
  }

  /// A snapshot of what this job is doing, for [SoloController.pending].
  SoloPendingJob _pending({
    required bool closing,
    required bool draining,
    required List<Job<Object?>> queued,
  }) => SoloPendingJob(
    job: this,
    phase: _phase,
    cancellation: pendingCancel,
    heldCancellation: heldCancel,
    children: children.length,
    inUncancellableSection: inUncancellableSection,
    cancellable: cancellable,
    closing: closing,
    draining: draining,
    queued: queued,
  );

  SoloPhase get _phase {
    if (isDisposing) {
      return SoloPhase.cleanup;
    }
    if (!bodyEnded) {
      return SoloPhase.body;
    }

    // Past the body with no child left, what remains is the job's own
    // ending: its cleanup stack if it has one, then the outcome.
    return children.isEmpty ? SoloPhase.cleanup : SoloPhase.children;
  }

  @override
  void started() {
    _solo._running.add(this);
    _accumulation?._started();
  }

  @override
  void finished() {
    try {
      _correctState();
    } finally {
      _accumulation?._release();
      _accumulation = null;
      _solo._onJobFinished(this);
      // After the controller has let go of this job, not before: the
      // state correction above calls these very handlers and reads the
      // parent through `_mayCorrectState`, and the line above takes this
      // job out of `_running` and out of the `current` of the core it runs
      // in.
      _body = null;
      _canStart = null;
      _ifFailed = null;
      _ifCancelled = null;
      _parentJob = null;
      // A cancellation asked while a call had it has nothing left to end.
      _waiting = null;
      // Last, for an end no decision came before: the restart that holds
      // the running job for this one has nothing to cancel it for any more,
      // and what was asked of that job meanwhile is made now. See
      // [_decideEnd].
      final heldFor = _heldFor;
      if (heldFor != null) {
        _heldFor = null;
        heldFor._letGoOfRoot();
      }
    }
  }

  bool get _mayCorrectState =>
      !_stateCorrectionRevoked && (_parentJob?._mayCorrectState ?? true);

  bool _checkCorrectionState(S state) {
    if (!_hasStateHandlers || !_mayCorrectState) return false;
    try {
      final rejection = _rejectKeep(state);
      if (rejection != null) _stateCorrectionRevoked = true;
      return false;
    } on Object catch (error, stackTrace) {
      // Without a valid rule decision, a finishing job must leave the
      // external state alone. Resource cleanup and its outcome still run.
      _stateCorrectionRevoked = true;
      notifyError(error, stackTrace);
      return true;
    }
  }

  void _correctState() {
    if (!_bodyEntered || !_mayCorrectState) return;
    final state = _solo._state;
    final S next;
    switch (outcome) {
      case Failed(:final error, :final stackTrace):
        final handler = _ifFailed;
        if (handler == null) return;
        next = handler(state, error, stackTrace);
      case final Cancelled cancelled:
        final handler = _ifCancelled;
        if (handler == null) return;
        next = handler(state, cancelled);
      default:
        return;
    }
    // A handler can synchronously notify an external state source. Such
    // a transition may revoke permission before the result is applied.
    if (!_mayCorrectState) return;
    // The very state it was given is the answer "as it was", not a write:
    // nothing is published, and a write made from inside the handler, if
    // the rules took it, stays.
    if (identical(next, state)) return;
    _solo._setState(next, emitter: this, correction: true);
  }

  /// Verdicts of [_judge] that [_answersFor] has not taken yet, for the errors
  /// that can be held weakly.
  ///
  /// Held weakly, as the core holds the error it announced last: a verdict for
  /// an error that never reaches [_answersFor] -- the outcome was observed, or
  /// `Job.isCancellationError` named the error -- must not keep it alive.
  Expando<bool>? _verdicts;

  /// The verdicts for the errors [_isPlain] says cannot be held weakly:
  /// strings, numbers, booleans and records. Found by identity.
  List<(Object, bool)>? _plainVerdicts;

  /// A copy of `JobBase._isPlain`, which is private to the core: the same
  /// question has to get the same answer here.
  static bool _isPlain(Object error) {
    if (error is String || error is num || error is bool || error is Record) {
      return true;
    }
    try {
      // Never written, so a lookup that goes through answers false.
      return _weakProbe[error] ?? false;
    } on Object {
      return true;
    }
  }

  static final _weakProbe = Expando<bool>();

  /// Notes the verdict for [error], in place of one noted for it before, as
  /// the [Expando] does.
  void _noteVerdict(Object error, bool expected) {
    if (_isPlain(error)) {
      final plain = _plainVerdicts ??= [];
      for (var i = 0; i < plain.length; i++) {
        if (identical(plain[i].$1, error)) {
          plain[i] = (error, expected);
          return;
        }
      }
      plain.add((error, expected));
    } else {
      (_verdicts ??= Expando<bool>())[error] = expected;
    }
  }

  /// The verdict noted for [error], forgotten by the taking.
  bool? _takeVerdict(Object error) {
    if (_isPlain(error)) {
      final plain = _plainVerdicts;
      if (plain == null) return null;
      for (var i = 0; i < plain.length; i++) {
        if (identical(plain[i].$1, error)) {
          return plain.removeAt(i).$2;
        }
      }
      return null;
    }
    final verdicts = _verdicts;
    if (verdicts == null) return null;
    final verdict = verdicts[error];
    verdicts[error] = null;
    return verdict;
  }

  /// Whether the predicate names [error]. A predicate that throws names
  /// nothing: its error goes to the zone the job was made in, and [error]
  /// goes on by its own route.
  bool _isExpected(Object error) {
    final isExpectedError = _isExpectedError;
    if (isExpectedError == null) return false;
    try {
      return isExpectedError(error);
    } on Object catch (thrown, stackTrace) {
      _reportToZone(thrown, stackTrace);
      return false;
    }
  }

  /// The failures of the listener whose error is being announced, while its
  /// window is open; null outside a window.
  List<Object>? _listenerFailures;

  /// Whether [error] is one the window of a listener holds: what a caller's
  /// listener threw is the caller's to see, not the predicate's to name.
  bool _isListenerFailure(Object error) {
    final failures = _listenerFailures;
    if (failures == null) return false;
    for (final failure in failures) {
      if (identical(failure, error)) return true;
    }
    return false;
  }

  /// [callback], with the errors it throws announced inside a window.
  ///
  /// `StackOverflowError` goes on to the guard of the core, whose rule reads
  /// the private `_outOfStack`. `notifyError` calls `onError` and asks for the
  /// answer synchronously, so the window closes after the answer. The
  /// registrations of `_SharedJob` and `_ThenJob` in the core go through this
  /// wrapper and do not throw.
  void Function(A) _windowed<A>(void Function(A) callback) => (event) {
    try {
      callback(event);
    } on Object catch (error, stackTrace) {
      if (error is StackOverflowError) rethrow;
      final outer = _listenerFailures;
      final failures = [...?outer];
      Job.visitErrors(
        error,
        stackTrace,
        onFailure: (failure, _) => failures.add(failure),
      );
      _listenerFailures = failures;
      try {
        notifyError(error, stackTrace);
      } finally {
        _listenerFailures = outer;
      }
    }
  };

  @override
  void Function() whenFinished(void Function(Outcome<T> outcome) callback) =>
      super.whenFinished(_windowed(callback));

  @override
  void Function() whenCancelled(void Function(Cancelled) callback) =>
      super.whenCancelled(_windowed(callback));

  /// The verdict for `onError`: asks, notes it for [_answersFor] and says
  /// whether [error] is expected.
  bool _judge(Object error) {
    if (_isExpectedError == null || _isListenerFailure(error)) return false;
    final expected = _isExpected(error);
    _noteVerdict(error, expected);
    return expected;
  }

  /// The verdict for `onUnanswered`: the one [_judge] noted, taken, or, for
  /// an error that did not pass `onError`, a question that is not noted.
  bool _answersFor(Object error) {
    if (_isExpectedError == null || _isListenerFailure(error)) return false;
    return _takeVerdict(error) ?? _isExpected(error);
  }

  @override
  JobContextBase createContext() => _SoloContext<S, W, T>(this);

  @override
  Future<T> execute(covariant _SoloContext<S, W, T> ctx) {
    _bodyEntered = true;
    // Non-null while the job runs: a finished job is never started again,
    // and only finishing clears this.
    return _body!(ctx);
  }

  // The engine reaches a job from the side, and `@protected` holds only
  // inside a subclass; these wrappers are how `Solo` and `_SoloQueue`
  // touch it.

  /// Starts the job in the zone the core keeps for it: the zone it was made
  /// in, or the zone the work was started from for a job made inside the
  /// work of `JobContext.unattended`.
  ///
  /// The pump runs in the zone of whatever woke the queue: the call that
  /// queued a job just before this one, the end of the job before, a
  /// window's timer. A body started from there took that zone's timers,
  /// values and error handler for its own, and a future of its own zone
  /// that failed while the body ran under another `runZonedGuarded` never
  /// reached it: the body waited for good. The whole start moves, with
  /// the deadline and the hooks the core calls in it; the rules the pump
  /// asks before the start are still asked from the pump.
  ///
  /// Not the zone current at creation: inside the work that is the fork,
  /// which carries the job that started the work, and a job that kept it
  /// would hold that job for as long as it waited and ran.
  void _launch() => creationZone.run(start);

  void _drop(Outcome<T> outcome) {
    // A job dropped with no decision before it frees the running job a
    // restart holds for it all the same: see [_decideEnd].
    _heldFor?._letGoOfRoot();
    finish(outcome);
  }

  void _requireShared(String reason) => requireShared(reason);

  void _notifyError(Object error, StackTrace stackTrace) =>
      notifyError(error, stackTrace);

  void _reportToZone(Object error, StackTrace stackTrace) =>
      reportToZone(error, stackTrace);

  void _cancelWith(Cancelled cancelled, {bool rejectable = true}) =>
      cancelWith(cancelled, rejectable: rejectable);

  /// Cancels this job with [cancelled] and waits for it, as [cancel] does
  /// with a cancellation it makes.
  Future<void> _cancelAndWait(Cancelled cancelled) {
    cancelWith(cancelled);
    return untilFinished;
  }

  /// What the cancellation of a [Policy.restart] came to, read right after
  /// it was asked, for the line of [Solo.debug].
  String get _restartAnswer {
    if (isCancelled) return 'cancel $this';
    if (_owner != null) {
      return "$this is another call's to end: the cancellation waits for it";
    }
    if (heldCancel != null) {
      return '$this holds the cancellation back until its uncancellable '
          'section closes';
    }
    return '$this turns the cancellation down: it is not cancellable';
  }

  JobStatus get _jobStatus => status;

  bool get _isCancellable => cancellable;

  bool get _inSection => inUncancellableSection;

  Cancelled? get _heldCancellation => heldCancel;

  bool get _holdsOwnTimeout => holdsOwnTimeout;

  List<JobBase<Object?>> get _children => children;

  bool get _bodyEnded => bodyEnded;

  Future<void> get _untilFinished => untilFinished;
}
