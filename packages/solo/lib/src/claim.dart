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
}

/// What a claim knows of one job it has taken.
final class _ClaimEntry<S extends Object> {
  _ClaimEntry(this.kind, this.root);

  final _ClaimKind kind;

  /// For a job of kind [_ClaimKind.below], the root it was taken with.
  final _SoloJob<S, S, Object?>? root;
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
final class _SoloClaim<S extends Object> {
  /// The jobs taken, in the order they were taken: a root before its
  /// descendants.
  final _jobs = Map<_SoloJob<S, S, Object?>, _ClaimEntry<S>>.identity();

  /// The running job a [Policy.restart] holds for its new job: see
  /// [_SoloJob._heldFor].
  _SoloJob<S, S, Object?>? _root;

  /// The first error of the call, made here or reported by [_fail]: what
  /// [release] rethrows.
  (Object, StackTrace)? _failure;

  /// Takes [job] for this call as a job of [kind]; whether it did.
  ///
  /// Not a job whose end is decided already, one that is over or cancelled,
  /// one whose cancellation is held back already, nor one another call has.
  /// Unless [force]d, not one that the cancellation the call is going to ask
  /// of it does not end at once: one that is not cancellable turns it down,
  /// one in an uncancellable section holds it back. A job not taken stays,
  /// and goes on, as it does after that call.
  bool take(
    _SoloJob<S, S, Object?> job,
    _ClaimKind kind, {
    bool force = false,
    _SoloJob<S, S, Object?>? root,
  }) {
    if (job.isFinished ||
        job._ending ||
        job.isCancelled ||
        job._heldCancellation != null) {
      return false;
    }
    if (!force && (!job._isCancellable || job._inSection)) return false;
    if (job._owner != null) return false;
    job._owner = this;
    _jobs[job] = _ClaimEntry(kind, root);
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
  bool takeTree(_SoloJob<S, S, Object?> root) {
    if (!take(root, _ClaimKind.cancel)) return false;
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

  /// Whether [job] is this call's now.
  bool owns(_SoloJob<S, S, Object?> job) => identical(job._owner, this);

  /// Whether [job] was taken as a descendant of a root the call cancels:
  /// the cascade of that cancellation is the end the call took it for.
  bool _isBelow(_SoloJob<S, S, Object?> job) =>
      _jobs[job]?.kind == _ClaimKind.below;

  /// Whether this call hides [job] from the lookups of the controller.
  bool hides(_SoloJob<S, S, Object?> job) => owns(job);

  /// Lets go of [job], if it is this call's, and asks it to end with [ask]:
  /// what was asked of it meanwhile is made right after, so that the call's
  /// own request is heard first.
  ///
  /// An error of [ask] comes out of here; one of what was asked meanwhile
  /// is kept for [release], and the call goes on to its next job.
  R end<R>(_SoloJob<S, S, Object?> job, R Function() ask) {
    if (!owns(job)) return ask();
    job._owner = null;
    try {
      return ask();
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
      rethrow;
    } finally {
      try {
        job._drainWaiting();
      } on Object catch (error, stackTrace) {
        _fail(error, stackTrace);
      }
    }
  }

  /// Lets go of [_root], the running job a [Policy.restart] holds for its
  /// new job, and of the descendants taken with it, each with what was asked
  /// of it meanwhile: the new job is over, and the restart has nothing to
  /// cancel that job for any more. The first error comes out once every one
  /// is let go of.
  void _letGoOfRootTree() {
    final root = _root;
    if (root == null) return;
    _root = null;
    (Object, StackTrace)? failure;
    for (final job in [..._jobs.keys]) {
      if (!identical(job, root) && !identical(_jobs[job]?.root, root)) {
        continue;
      }
      _jobs.remove(job);
      if (!_letGo(job)) continue;
      try {
        job._drainWaiting();
      } on Object catch (error, stackTrace) {
        failure ??= (error, stackTrace);
      }
    }
    if (failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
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
  /// One that throws does not keep the rest: the first error of the call
  /// is rethrown once every one is let go of. Holds nothing afterwards.
  void release() {
    final jobs = [..._jobs.keys];
    _jobs.clear();
    _root = null;
    for (final job in jobs) {
      if (!_letGo(job)) continue;
      try {
        job._drainWaiting();
      } on Object catch (error, stackTrace) {
        _fail(error, stackTrace);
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
