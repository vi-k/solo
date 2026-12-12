part of 'solo.dart';

/// What a call is going to do with a job it has taken: see [_SoloClaim].
enum _ClaimKind {
  /// A queued job, or one in the window of its rules, that the call
  /// removes or drops.
  drop,

  /// A running root job the call is going to cancel.
  cancel,

  /// A descendant of a root of kind [cancel]: the cascade of the
  /// cancellation the call asks of that root ends it.
  below,

  /// A running root job in an uncancellable section, which holds back the
  /// cancellation the call is going to ask: the call keeps its place ahead
  /// of a cancellation asked of it meanwhile, and takes none of its
  /// descendants. It hides the job only while the job is out of a section,
  /// where the cancellation the call is going to ask ends it at once.
  order,
}

/// What a claim knows of one job it has taken, or would have taken had
/// another call not had it.
final class _ClaimEntry<S extends Object> {
  _ClaimEntry(
    this.kind,
    this.root, {
    required this.force,
    required this.recorded,
    required this.group,
  });

  /// What the call does with the job: decided as it is taken, and again
  /// when it is handed over. See [_SoloClaim._kindOf].
  _ClaimKind kind;

  /// For a job of kind [_ClaimKind.below], the root it was taken with.
  final _SoloJob<S, S, Object?>? root;

  /// Whether the call takes it whether it is cancellable or not.
  final bool force;

  /// Whether the job was another call's, and this call waits in its queue
  /// as a [_ClaimRequest]: see [_SoloClaim.take].
  bool recorded;

  /// Whether the call is still going to ask the job to end: no longer once
  /// it has asked, in [_SoloClaim.end].
  bool active = true;

  /// The job's own deadline, held back by its section as the call took the
  /// job: when the section closes, the core makes it, and it ends the job
  /// ahead of the call, as it would have without one. See
  /// [_SoloJob.cancelWith].
  Cancelled? held;

  /// The cancellation the call is going to ask of a root it cancels, made
  /// the first time a child of the root is turned away for it, and asked
  /// of the root then: the child's cause is the very cancellation the root
  /// ends with. See [_SoloClaim._refusalOf].
  Cancelled? cancelled;

  /// The accumulation group of the job as it was taken: a job that ends
  /// lets go of its group, and the call tells the accumulator after that.
  /// See [_SoloClaim._shown].
  final _AccumulationGroup<Object?>? group;
}

/// The jobs one call of the controller that ends jobs -- a replacing
/// enqueue, `clear`, `cancelAll`, a cancelling `close` -- is going to end,
/// taken before its first line of [Solo.debug].
///
/// The line, and the finish handlers and cancellation callbacks of the jobs
/// the call ends, are the caller's code, and they may call the controller
/// again. A job the call has taken is its own: a cancellation asked of it
/// meanwhile waits in the job's queue for the call to let go of it, and a
/// [Policy.droppable] call or a lookup of the controller looks past it --
/// what a call made right after the outer one would find. A call that is
/// nested in it takes nothing the outer call has: that is not its to end.
///
/// The call lets go of a job just before asking it to end, in [end], so
/// that its own request is heard first, and of whatever is left in
/// [release], from the `finally` of the call, with what was asked of each
/// meanwhile.
///
/// A call that cancels the running jobs it takes -- `cancelAll` and a
/// cancelling `close` -- says with what [reason], and from what
/// [stackTrace]: a child started meanwhile under a job the cancellation is
/// going to end at once is turned away with it, as after the call. See
/// [_refusalFor].
final class _SoloClaim<S extends Object> {
  _SoloClaim({this.reason, this.stackTrace}) {
    _live++;
  }

  /// The reason of the cancellation the call asks of the running jobs it
  /// takes; null for a call that asks none of its own.
  final CancelReason? reason;

  /// Where the call was made: the stack trace of the cancellations it asks.
  final StackTrace? stackTrace;

  /// The cancellations children of a descendant were turned away with, by
  /// the descendant: a second child gets the same one. See [_refusalOf].
  final _refusals = Map<_SoloJob<S, S, Object?>, Cancelled>.identity();

  /// How many claims of the isolate have not begun their [release]: with
  /// none, a cancellation has no claim to reach, and [_reach] is not asked.
  /// Shared by every controller, which costs a walk up and no more: a claim
  /// answers only for the jobs it has.
  static int _live = 0;

  /// The jobs taken, in the order they were taken: a root before its
  /// descendants.
  final _jobs = Map<_SoloJob<S, S, Object?>, _ClaimEntry<S>>.identity();

  /// The running job a [Policy.restart] holds for its new job, or waits
  /// for: see [_SoloJob._heldFor].
  _SoloJob<S, S, Object?>? _root;

  /// Whether the restart let go of [_root] because the end of its new job
  /// was decided: it has nothing to cancel it for. See [_letGoOfRoot].
  bool rootLetGo = false;

  /// The first error of the call, made here or reported by [_fail]: what
  /// [release] rethrows.
  (Object, StackTrace)? _failure;

  /// Whether [release] has begun: from then on no job is handed over to
  /// this call, which has nothing left to ask of it. See [_hand].
  bool releasing = false;

  /// Takes [job] for this call as a job of [kind]; whether it did.
  ///
  /// Not a job whose end is decided already, one that is over or cancelled,
  /// one whose cancellation is held back already, nor one another call has.
  /// Unless [force]d, not one that the cancellation the call is going to ask
  /// of it does not end at once: one that is not cancellable turns it down,
  /// one in an uncancellable section holds it back. A job not taken stays,
  /// and goes on, as it does after that call.
  ///
  /// A job another call has, which this one would take were it free, gets
  /// this call in its queue instead, as a [_ClaimRequest]: if that call
  /// lets go of it unended, it is handed over to this one before anything
  /// asked of it after this call. See [_hand].
  bool take(
    _SoloJob<S, S, Object?> job,
    _ClaimKind kind, {
    bool force = false,
    _SoloJob<S, S, Object?>? root,
  }) {
    if (_jobs.containsKey(job)) return false;
    final taken = _kindOf(job, kind, force: force);
    if (taken == null) return false;
    final entry = _jobs[job] = _ClaimEntry(
      taken,
      root,
      force: force,
      recorded: job._owner != null,
      group: job._accumulation,
    )..held = job._heldCancellation;
    if (entry.recorded) {
      (job._waiting ??= []).add(_ClaimRequest(this));
      return false;
    }
    job._owner = this;
    return true;
  }

  /// The kind the rules of [take] let a call take [job] as, whoever has
  /// it, for a call that means [kind]; null if they do not let it.
  ///
  /// A running root the call is going to cancel that is in an uncancellable
  /// section is taken as [_ClaimKind.order]: the cancellation it holds back
  /// keeps its place ahead of the ones asked of it meanwhile. So is one
  /// whose section holds back its own deadline: the core keeps the first
  /// cancellation that comes after a deadline, and puts it in its place if
  /// the deadline is lifted. Behind any other cancellation held back, the
  /// order of the ones that come next decides nothing: the core drops them,
  /// or lays one that cannot be turned down over it at once.
  static _ClaimKind? _kindOf<S extends Object>(
    _SoloJob<S, S, Object?> job,
    _ClaimKind kind, {
    required bool force,
  }) {
    if (job.isFinished || job._ending || job.isCancelled) return null;
    if (job._heldCancellation != null) {
      return kind == _ClaimKind.cancel && job._holdsOwnTimeout
          ? _ClaimKind.order
          : null;
    }
    if (force) return kind;
    if (!job._isCancellable) return null;
    if (!job._inSection) return kind;
    return kind == _ClaimKind.cancel ? _ClaimKind.order : null;
  }

  /// Takes [job], which another call let go of unended, if this call is
  /// still waiting for it and the rules of [take] let it; whether it did.
  /// What was asked of the job after this call waits for this call then.
  bool _hand(_SoloJob<S, S, Object?> job) {
    final entry = _jobs[job];
    if (releasing ||
        entry == null ||
        !entry.recorded ||
        !entry.active ||
        job._owner != null) {
      return false;
    }
    final kind = _kindOf(
      job,
      entry.kind == _ClaimKind.order ? _ClaimKind.cancel : entry.kind,
      force: entry.force,
    );
    if (kind == null) return false;
    entry
      ..kind = kind
      ..recorded = false
      ..held = job._heldCancellation;
    job._owner = this;
    return true;
  }

  /// Takes the running [root] as [take] does, for a call that is going to
  /// cancel it, and with it the descendants that cancellation ends at once;
  /// whether it took [root].
  ///
  /// The descendants hear of the cancellation from their parents, and one
  /// made of them meanwhile would end them for another reason. Under a
  /// descendant not taken the walk does not go: the cascade does not reach
  /// below it at once. A loop and not a recursion: a deep tree must not run
  /// the stack out before the call has asked anything.
  ///
  /// A root in an uncancellable section is taken as [_ClaimKind.order],
  /// with no descendant: the cancellation it holds back reaches none.
  bool takeTree(_SoloJob<S, S, Object?> root) {
    if (!take(root, _ClaimKind.cancel)) return false;
    if (_jobs[root]?.kind == _ClaimKind.order) return true;
    final parents = <_SoloJob<S, S, Object?>>[root];
    while (parents.isNotEmpty) {
      for (final child in parents.removeLast()._children) {
        if (child case final _SoloJob<S, S, Object?> job
            when take(job, _ClaimKind.below, root: root)) {
          parents.add(job);
        }
      }
    }
    return true;
  }

  /// The claim whose cancellation of a root reaches [job] at once, by its
  /// cascade, and that root; null if none does.
  ///
  /// A walk up from [job]: every link has to pass the rules [take] takes a
  /// descendant by, the first one a call has as a root of kind
  /// [_ClaimKind.cancel] or [_ClaimKind.order] is the answer, and any other
  /// link a call has ends the walk with none. A link a call has as
  /// [_ClaimKind.below] is only a link: once a restart lets go of its root,
  /// the descendants stay its own while the root goes to another call,
  /// whose cascade reaches them still. A loop and not a recursion: a deep
  /// tree must not run the stack out before the cancellation is asked.
  static ({_SoloClaim<S> claim, _SoloJob<S, S, Object?> root})?
  _reach<S extends Object>(_SoloJob<S, S, Object?>? job) {
    for (var link = job; link != null; link = link._parentJob) {
      if (_kindOf(link, _ClaimKind.below, force: false) == null) return null;
      final owner = link._owner;
      if (owner == null) continue;
      switch (owner._jobs[link]?.kind) {
        case _ClaimKind.cancel || _ClaimKind.order:
          return (claim: owner, root: link);
        case _ClaimKind.below:
          continue;
        case _ClaimKind.drop || null:
          return null;
      }
    }
    return null;
  }

  /// The cancellation a child started now under [job] is turned away with,
  /// because a call is about to cancel a job whose cascade reaches [job] at
  /// once; null if none is. See [_reach].
  static Cancelled? _refusalFor<S extends Object>(_SoloJob<S, S, Object?> job) {
    if (_reach<S>(job) case (:final claim, :final root)) {
      return claim._refusalOf(job, root);
    }
    return null;
  }

  /// The cancellation [job], which the cascade of the cancellation this
  /// call asks of [root] reaches at once, is going to end with; null if the
  /// call asks none of its own.
  ///
  /// For [root], the very one the call asks of it: made here once, and kept
  /// in its entry for the call. For a descendant, a chain of
  /// [ParentCancelReason] down from it, made once for every link and kept
  /// by the link: the cascade makes a new one, with the same chain.
  Cancelled? _refusalOf(
    _SoloJob<S, S, Object?> job,
    _SoloJob<S, S, Object?> root,
  ) {
    final reason = this.reason;
    final entry = _jobs[root];
    if (reason == null || entry == null) return null;
    final cancelled = entry.cancelled ??= Cancelled.by(
      reason: reason,
      stackTrace: stackTrace,
    );
    final path = <_SoloJob<S, S, Object?>>[];
    for (var link = job; !identical(link, root); link = link._parentJob!) {
      path.add(link);
    }
    var cause = cancelled;
    for (final link in path.reversed) {
      cause = _refusals[link] ??= Cancelled.by(
        reason: ParentCancelReason(cause: cause),
        stackTrace: cancelled.stackTrace,
      );
    }
    return cause;
  }

  /// Whether [job] is this call's now.
  bool owns(_SoloJob<S, S, Object?> job) => identical(job._owner, this);

  /// Whether [job] is another call's now.
  bool isForeign(_SoloJob<S, S, Object?> job) =>
      job._owner != null && !owns(job);

  /// Whether [job] was taken as a descendant of a root the call cancels:
  /// the cascade of that cancellation is the end the call took it for.
  bool _isBelow(_SoloJob<S, S, Object?> job) =>
      _jobs[job]?.kind == _ClaimKind.below;

  /// Whether this call hides [job] from the lookups of the controller,
  /// asked now: a job it is going to end and that the end it is going to
  /// ask ends at once.
  ///
  /// Not a root of kind [_ClaimKind.cancel] or [_ClaimKind.order] while it
  /// is in an uncancellable section: the cancellation holds back, and a call
  /// made after this one finds it running. A root the call took in a section
  /// is hidden once it leaves it. A descendant is hidden only while its root
  /// is.
  bool hides(_SoloJob<S, S, Object?> job) {
    final entry = _jobs[job];
    if (entry == null || !owns(job)) return false;
    return switch (entry.kind) {
      _ClaimKind.drop => true,
      _ClaimKind.cancel || _ClaimKind.order => !job._inSection,
      _ClaimKind.below => entry.root != null && hides(entry.root!),
    };
  }

  /// Lets go of [job], if it is this call's, and asks it to end with [ask]:
  /// what was asked of it meanwhile is made right after, so that the call's
  /// own request is heard first.
  ///
  /// Another call's job that this call waits for is asked in the place of
  /// that wait in its queue, ahead of what was asked of it after this call:
  /// see [_SoloJob._askingFor]. Any other job is asked as it is.
  ///
  /// An error of [ask] comes out of here; one of what was asked meanwhile
  /// is kept for [release], and the call goes on to its next job.
  R end<R>(_SoloJob<S, S, Object?> job, R Function() ask) {
    final entry = _jobs[job];
    entry?.active = false;
    if (!owns(job)) {
      if (entry == null || !entry.recorded || job._owner == null) {
        return ask();
      }
      final asking = job._askingFor;
      job._askingFor = this;
      try {
        return ask();
      } finally {
        job._askingFor = asking;
      }
    }
    job._owner = null;
    try {
      return ask();
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
      rethrow;
    } finally {
      _drainAndShow(job, entry);
    }
  }

  /// Makes what was asked of [job] while this call had it, and tells the
  /// accumulator of a group the call hid that it is hidden no more. An error
  /// of either -- a timer the zone does not start included -- is kept for
  /// [release], and keeps neither the other nor the next job from the call.
  void _drainAndShow(_SoloJob<S, S, Object?> job, _ClaimEntry? entry) {
    try {
      job._drainWaiting();
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
    try {
      _shown(job, entry);
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  /// Tells the accumulator of [job], a queued group this call hid, that it
  /// is hidden no more, once what was asked of it is made: see
  /// [_SoloAccumulator._hiddenGroupLeft]. Not if another call has it now:
  /// that call tells it when it lets go.
  void _shown(_SoloJob<S, S, Object?> job, _ClaimEntry? entry) {
    final group = entry?.group;
    if (group == null || entry!.kind != _ClaimKind.drop || job._owner != null) {
      return;
    }
    group._owner._hiddenGroupLeft(
      removed: job.isFinished || job._ending || job._queueEntry == null,
    );
  }

  /// Lets go of [_root], the running job a [Policy.restart] holds for its
  /// new job, with what was asked of it meanwhile, or gives up the wait for
  /// it in its queue: the end of the new job is decided, and the restart
  /// has nothing to cancel it for any more. The descendants taken with it
  /// stay this call's until [release]: the cascade of a cancellation made
  /// of [_root] meanwhile reaches them still.
  ///
  /// Once only. An error is kept for [release], not thrown here: this runs
  /// from the end of the new job, which is not the call's to fail.
  void _letGoOfRoot() {
    final root = _root;
    if (root == null) return;
    _root = null;
    rootLetGo = true;
    _jobs[root]?.active = false;
    if (!owns(root)) return;
    root._owner = null;
    try {
      root._drainWaiting();
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  /// Runs [call], the body of the call this claim is for, and lets go of
  /// every job it still has after it, whichever way it ends. The first
  /// error of the call comes out, not a later one.
  R run<R>(R Function() call) {
    try {
      return call();
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
      rethrow;
    } finally {
      release();
    }
  }

  /// Lets go of every job this call still has, in the order they were taken,
  /// each with what was asked of it meanwhile.
  ///
  /// A job stays the call's until its turn comes: a descendant that the
  /// cascade of a request made of its parent reaches is still one the call
  /// took for that cascade, and a hidden group of an accumulator is still
  /// hidden when the group before it is let go of. One that throws does not
  /// keep the rest: the first error of the call is rethrown once every one
  /// is let go of. Holds nothing afterwards.
  void release() {
    if (!releasing) _live--;
    releasing = true;
    _root = null;
    // Rounds over a snapshot of the keys: taking the head of the map one
    // job at a time walks again the slots each removal leaves, and a call
    // that took n jobs paid n² for it. A job taken while they are let go of
    // is in the map but not in the round, and the next round reaches it.
    while (_jobs.isNotEmpty) {
      for (final job in _jobs.keys.toList()) {
        final entry = _jobs.remove(job);
        if (entry == null) continue;
        if (_letGo(job)) _drainAndShow(job, entry);
      }
    }
    final failure = _failure;
    _failure = null;
    if (failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// Lets go of [job], taken by this call; whether what was asked of it
  /// meanwhile is this call's to make now.
  ///
  /// It is for a job the call still has, and for one the cascade of the
  /// call's own cancellation took off it: a request asked before the
  /// cascade waits still, and the cascade may have been held back. Not for
  /// one another call has taken since: that call makes it.
  bool _letGo(_SoloJob<S, S, Object?> job) {
    if (owns(job)) {
      job._owner = null;
      return true;
    }
    return job._owner == null;
  }

  /// Keeps [error] as the error of the call, unless it has one already.
  void _fail(Object error, StackTrace stackTrace) {
    _failure ??= (error, stackTrace);
  }
}

/// What was asked of a job while a call had it, in the order asked.
sealed class _Request {
  const _Request();
}

/// A cancellation asked of a job while a call had it: made when the call
/// lets go of it without ending it, as if asked right after that call.
final class _CancelRequest extends _Request {
  const _CancelRequest(this.cancelled, {required this.rejectable});

  final Cancelled cancelled;
  final bool rejectable;
}

/// A call that would have taken a job another call had: the job is handed
/// over to it, if that call lets go of it unended, in the order it came.
/// See [_SoloClaim.take].
final class _ClaimRequest<S extends Object> extends _Request {
  const _ClaimRequest(this.claim);

  final _SoloClaim<S> claim;
}
