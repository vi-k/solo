part of 'solo.dart';

/// Chooses which waiting group receives an event and where it runs.
enum AccumulationPolicy {
  /// Adjoins the event only to a group at the queue's tail, preserving
  /// intervening jobs as boundaries.
  adjacent,

  /// Joins the last matching group, as [join] does, and moves that group's
  /// job to the queue's tail, keeping its handle.
  ///
  /// Nothing is cancelled, so `cancellable: false` has nothing to refuse.
  replace,

  /// Joins the last matching group at its existing position in the queue.
  join,
}

/// A controller-bound factory of queued groups with fixed rules and handler.
///
/// Keep one instance to combine events. Different instances never combine,
/// even with the same job key. Running groups no longer accept events.
// A stable object identifies compatible groups across additions.
// ignore: one_member_abstracts
abstract interface class SoloAccumulator<E, T> {
  /// Adds [event] synchronously and returns the job containing it.
  ///
  /// Every event of one group shares its handle and outcome, whatever the
  /// policy: replacement moves that group's job to the tail and gives back
  /// the same job. After controller closure, returns a new
  /// `Cancelled(closed)` job without retaining the event or calling the
  /// merge function. That holds during a [SoloCloseMode.drain] as well, even
  /// for a group still waiting to run: unlike a [Policy.droppable] call,
  /// which gets back the draining job that holds its key.
  ///
  /// The caller of every event may hold the same job, so each one continues
  /// it through its own handle of `shared()`: a plain `then` on the job
  /// throws a [StateError], on the first call as well.
  ///
  /// A merge error escapes synchronously without accepting the event.
  /// Throws [StateError] on recursive addition from this accumulator's
  /// merge, or if the merge invalidates its candidate or closes the
  /// controller. Merge functions must be synchronous and pure.
  SoloJob<T> add(E event);
}

final class _SoloAccumulator<S extends Object, W extends S, E, V, T>
    implements SoloAccumulator<E, T>, _AccumulationOwner {
  /// The core every group of this accumulator goes into: its queue and its
  /// current job are the ones the accumulator reads.
  final _SoloLaneCore<S> _core;
  final Future<T> Function(SoloContext<S, W>, V) _handler;
  final V Function(E) _seed;
  final V Function(V, E) _merge;
  final V Function(V) _snapshot;
  final Object? _key;
  final AccumulationPolicy _policy;
  @override
  final AccumulationTiming? _timing;
  final bool Function(W)? _canStart;
  final bool Function(W)? _keepWhile;
  final bool _cancellable;
  final Duration? _timeout;
  final String Function()? _describe;
  final S Function(S, Object, StackTrace)? _ifFailed;
  final bool Function(Object error)? _isExpectedError;
  final S Function(S, Cancelled)? _ifCancelled;
  var _merging = false;
  Timer? _throttleTimer;

  /// The queued group that appeared while every queued group of this
  /// accumulator was one a call hid: it starts the interval of a throttle
  /// that does not start at once only if the call removes them all. See
  /// [_hiddenGroupLeft].
  _AccumulationGroup<Object?>? _conditional;

  _SoloAccumulator(
    this._core,
    this._handler, {
    required V Function(E) seed,
    required V Function(V, E) merge,
    required V Function(V) snapshot,
    required Object? key,
    required AccumulationPolicy policy,
    required AccumulationTiming? timing,
    required bool Function(W)? canStart,
    required bool Function(W)? keepWhile,
    required bool cancellable,
    required Duration? timeout,
    required String Function()? describe,
    required S Function(S, Object, StackTrace)? ifFailed,
    required bool Function(Object error)? isExpectedError,
    required S Function(S, Cancelled)? ifCancelled,
  }) : _timeout = _checkTimeout(timeout, cancellable: cancellable),
       _seed = seed,
       _merge = merge,
       _snapshot = snapshot,
       _key = key,
       _policy = policy,
       _timing = timing,
       _canStart = canStart,
       _keepWhile = keepWhile,
       _cancellable = cancellable,
       _describe = describe,
       _ifFailed = ifFailed,
       _isExpectedError = isExpectedError,
       _ifCancelled = ifCancelled;

  /// The check `JobBase` makes of every job, made once here, when the
  /// accumulator is created: its jobs are built on [add], and a mistake of
  /// the configuration would otherwise surface on the first event. The
  /// texts are those of the core.
  static Duration? _checkTimeout(
    Duration? timeout, {
    required bool cancellable,
  }) {
    if (timeout == null) {
      return null;
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError('must be positive, not $timeout', 'timeout');
    }
    if (!cancellable) {
      throw ArgumentError(
        'needs a cancellable job, and cancellable: false refuses the '
            'cancellation the deadline makes',
        'timeout',
      );
    }
    return timeout;
  }

  SoloController<S> get _solo => _core.controller;

  /// Queues a job of a group. A [Solo] is asked through its own
  /// [Solo.enqueueJob], which a subclass may override, and a lane or a pool
  /// of a [SoloLanes] through its [SoloLane.enqueueJob].
  SoloJob<T> _enqueue(_SoloJob<S, W, T> job) {
    final controller = _solo;
    if (controller is Solo<S>) {
      return controller.enqueueJob(job);
    }
    // Only a Solo, a lane and a pool make accumulators, and the core of a
    // lane or a pool has its face.
    return _core.lane!.enqueueJob(job);
  }

  _SoloJob<S, W, T>? _candidate() {
    final queue = _core.queue;
    final candidates = _policy == AccumulationPolicy.adjacent
        ? <_SoloJob<S, S, Object?>>[if (queue.isNotEmpty) queue._jobs.last]
        : queue._ownedReversed(this);
    for (final job in candidates) {
      // A group a call has is that call's to end: an event goes to a new
      // one, as it does after that call. See [_SoloClaim].
      if (job._hidden) continue;
      final group = job._accumulation;
      if (group != null && group._open && identical(group._owner, this)) {
        return job as _SoloJob<S, W, T>;
      }
    }
    return null;
  }

  _SoloJob<S, W, T> _job(_AccumulationGroup<V>? group) =>
      _solo._makeJob<W, T>(
          _core,
          (ctx) {
            ctx.check();
            return _handler(ctx, group!._take());
          },
          key: _key,
          canStart: _canStart,
          keepWhile: _keepWhile,
          cancellable: _cancellable,
          timeout: _timeout,
          describe: _describe,
          ifFailed: _ifFailed,
          isExpectedError: _isExpectedError,
          ifCancelled: _ifCancelled,
        )
        .._accumulation = group
        // Every event of the group gets this job back, so a plain `then`
        // by one caller would leave the next one nothing but a throw.
        .._requireShared('is handed back to every event of its group');

  @override
  SoloJob<T> add(E event) {
    if (_merging) {
      throw StateError('Cannot add while this accumulator is merging');
    }
    if (_solo.isClosed) return _enqueue(_job(null));
    final previous = _candidate();
    if (previous == null) {
      // Whether this accumulator is idle has to be read before its new job
      // joins the queue. The interval belongs to the accumulator, not to a
      // group, so a group appearing next to one that is already queued or
      // running must not start a second interval under it.
      // The group's window starts when the controller queues its job,
      // before the line that says so: see [_AccumulationGroup._queued].
      // A job the controller drops, or an `enqueueJob` of a subclass does
      // not queue, has no window.
      final group = _AccumulationGroup(this, _seed(event), _snapshot);
      if (_startsLater) _placeFirst(group);
      return _enqueue(_job(group));
    }
    final group = previous._accumulation! as _AccumulationGroup<V>;
    final V next;
    _merging = true;
    try {
      next = _merge(group._value as V, event);
    } finally {
      _merging = false;
    }
    if (_solo.isClosed || !identical(_candidate(), previous)) {
      throw StateError('The accumulation group changed during merge');
    }
    // The window starts over before the line below, which is foreign code:
    // it may let time pass, and the old window must not end under it. A
    // cancel it makes releases the group and takes this window down with it.
    group
      .._value = next
      .._accepted();
    if (_policy == AccumulationPolicy.replace) {
      // The rule is about position and nothing else: the group keeps its
      // job, its handle and its buffer, and the job moves behind whatever
      // was queued after it. Nothing is cancelled here, so no cancellation
      // hook can re-enter in the middle of the move.
      _core.queue._moveToTail(previous);
      SoloController._debug(() => _core.said('move $previous to the tail'));
    }
    return previous;
  }

  @override
  bool get _throttleReady => _throttleTimer?.isActive != true;

  bool get _hasQueuedGroup => _core.queue._holdsGroupOf(this);

  /// Whether this accumulator is a throttle that does not start at once,
  /// with an interval: the one timing whose first group starts it.
  bool get _startsLater {
    final timing = _timing;
    return timing != null &&
        timing._kind == _AccumulationTimingKind.throttle &&
        !timing._startAtOnce &&
        timing.duration != Duration.zero;
  }

  /// Marks [group], about to appear, as the first one of this accumulator
  /// if it has no group of its own queued or running, and as a conditional
  /// one if every queued group it has is one a call hid.
  ///
  /// A group a call hid is that call's to remove, and a group that appears
  /// now is the first one after it, as it would be if the event came after
  /// that call -- unless the call lets go of it instead, and then the
  /// interval is not this group's to start. See [_hiddenGroupLeft].
  void _placeFirst(_AccumulationGroup<Object?> group) {
    if (_core.runsGroupOf(this)) return;
    var hidden = false;
    for (final job in _core.queue._ownedReversed(this)) {
      if (!job._hidden) return;
      hidden = true;
    }
    if (hidden) {
      group._conditional = true;
    } else {
      group._first = true;
    }
  }

  @override
  void _conditionalQueued(_AccumulationGroup<Object?> group) =>
      _conditional = group;

  @override
  void _groupLeft(_AccumulationGroup<Object?> group) {
    if (identical(_conditional, group)) _conditional = null;
  }

  /// A queued group of this accumulator a call hid is hidden no more:
  /// [removed] if the call removed it, ended it or found it out of the
  /// queue, not if it let go of it there.
  ///
  /// The conditional group starts the interval once every hidden group is
  /// removed: it was the first one after them. One that is let go of stays
  /// queued ahead of it, and the conditional group is not the first.
  @override
  void _hiddenGroupLeft({required bool removed}) {
    if (_conditional == null) return;
    if (!removed) {
      _conditional = null;
      return;
    }
    if (_core.queue._ownedReversed(this).any((job) => job._hidden)) return;
    _conditional = null;
    _armCooldown();
  }

  @override
  Timer _startTimer(Duration duration, void Function(Timer) callback) =>
      _solo._startTimer(duration, callback);

  @override
  void _cancelTimer(Timer timer) => _solo._cancelTimer(timer);

  @override
  void _schedulePump() => _solo._schedulePump();

  /// Starts the interval of a throttle that does not start at once, where
  /// a group appears on an idle accumulator and nowhere else.
  ///
  /// Arming it on every accepted event instead would push back a group that
  /// has already waited out its interval and needs only the execution slot,
  /// which is what `An addition does not extend it` promises against. The
  /// same holds for a group appearing beside one that is queued or running:
  /// the caller is told the interval is counted once, and a running one is
  /// never restarted from under a group that is already waiting on it.
  @override
  void _armCooldown() {
    final timing = _timing;
    if (timing == null ||
        timing._kind != _AccumulationTimingKind.throttle ||
        timing._startAtOnce) {
      return;
    }
    if (_throttleTimer?.isActive ?? false) return;
    _started();
  }

  @override
  void _started() {
    final timing = _timing;
    if (timing == null ||
        timing._kind != _AccumulationTimingKind.throttle ||
        timing.duration == Duration.zero) {
      return;
    }
    _stopThrottle();
    late final Timer timer;
    timer = _startTimer(timing.duration, (elapsed) {
      if (!identical(_throttleTimer, elapsed)) return;
      _throttleTimer = null;
      // A free place of its own core: another core that is busy holds
      // nothing up here.
      if (!_core.isFull && _hasQueuedGroup) _schedulePump();
    });
    _throttleTimer = timer;
  }

  /// Takes the interval timer down, the way `_stopDebounce` takes its own.
  ///
  /// Nothing arms an interval that is already running today: a group is
  /// not ready while one is, and `_armCooldown` turns around at the door.
  /// That is a fact about the callers, though, and the one a replaced
  /// timer would cost is the controller's: an engine timer lives in a list
  /// until it fires or is cancelled, and a replaced one would sit there
  /// holding this accumulator until the controller closed.
  void _stopThrottle() {
    final timer = _throttleTimer;
    if (timer == null) return;
    _throttleTimer = null;
    _cancelTimer(timer);
  }
}

abstract interface class _AccumulationOwner {
  AccumulationTiming? get _timing;

  void _armCooldown();

  /// [group], marked conditional, is queued: see
  /// [_SoloAccumulator._conditional].
  void _conditionalQueued(_AccumulationGroup<Object?> group);

  /// [group] has left the queue, to run or to end.
  void _groupLeft(_AccumulationGroup<Object?> group);

  /// See [_SoloAccumulator._hiddenGroupLeft].
  void _hiddenGroupLeft({required bool removed});

  bool get _throttleReady;

  Timer _startTimer(Duration duration, void Function(Timer) callback);

  void _cancelTimer(Timer timer);

  void _schedulePump();

  void _started();
}

final class _AccumulationGroup<V> {
  final _AccumulationOwner _owner;
  final V Function(V) _snapshot;
  V? _value;
  var _open = true;
  Timer? _debounceTimer;

  /// Whether the group appeared on an idle accumulator: such a group
  /// starts the interval of a throttle that does not start at once.
  var _first = false;

  /// Whether the group appeared while every queued group of its
  /// accumulator was one a call hid: it starts that interval only if the
  /// call removes them all. See [_SoloAccumulator._hiddenGroupLeft].
  var _conditional = false;

  _AccumulationGroup(this._owner, this._value, this._snapshot);

  /// Called by the controller once the job of this group is in the queue,
  /// before the line that says so: the line is foreign code, and it may run
  /// the pump or let time pass, which must find the window running.
  void _queued() {
    _accepted();
    if (_first) {
      _owner._armCooldown();
    } else if (_conditional) {
      _owner._conditionalQueued(this);
    }
  }

  bool get _ready {
    final timing = _owner._timing;
    if (timing == null || timing.duration == Duration.zero) return true;
    return switch (timing._kind) {
      _AccumulationTimingKind.debounce => _debounceTimer == null,
      _AccumulationTimingKind.throttle => _owner._throttleReady,
    };
  }

  void _accepted() {
    final timing = _owner._timing;
    if (timing == null ||
        timing._kind != _AccumulationTimingKind.debounce ||
        timing.duration == Duration.zero) {
      return;
    }
    _stopDebounce();
    late final Timer timer;
    timer = _owner._startTimer(timing.duration, (elapsed) {
      if (!identical(_debounceTimer, elapsed)) return;
      _debounceTimer = null;
      _seal();
      _owner._schedulePump();
    });
    _debounceTimer = timer;
  }

  void _started() => _owner._started();

  void _seal() {
    if (!_open) return;
    _open = false;
    _stopDebounce();
    _value = _snapshot(_value as V);
  }

  V _take() {
    final value = _value as V;
    _release();
    return value;
  }

  void _release() {
    _owner._groupLeft(this);
    if (!_open && _value == null) return;
    _open = false;
    _stopDebounce();
    _value = null;
  }

  void _stopDebounce() {
    final timer = _debounceTimer;
    if (timer == null) return;
    _debounceTimer = null;
    _owner._cancelTimer(timer);
  }
}
