// The domain of the explorer: a job and a context the way an engine makes
// them.

import 'dart:async';

import 'package:async_job/engine.dart';

/// A job of the core the way an engine makes one, with a deadline if asked.
final class XJob extends JobBase<Object?> implements ChildJob<Object?> {
  XJob(
    this._body,
    this._onStarted,
    this._rule, {
    this.refusal,
    super.observer,
    super.timeout,
  });
  final Future<Object?> Function(JobContext ctx) _body;
  final void Function() _onStarted;
  final void Function() _rule;

  /// The answer of the domain to [JobContextBase.childRefusal], given the
  /// core's; null leaves it to the core.
  final Cancelled? Function(XContext ctx, Cancelled? core)? refusal;

  @override
  void started() => _onStarted();

  void launch() => start();

  void drop(Outcome<Object?> outcome) => finish(outcome);

  /// Cancels the job with a cancellation of the scenario's making.
  void cancelBy(Cancelled cancelled) => cancelWith(cancelled);

  /// Whether the job has accepted a cancellation: marked, and not only
  /// finished `Cancelled` by hand.
  bool get marked => pendingCancel != null;

  /// What an uncancellable section holds, and whether the core says it is
  /// the request of the job's own deadline.
  Cancelled? get held => heldCancel;
  bool get ownTimeoutHeld => holdsOwnTimeout;

  @override
  JobContextBase createContext() => XContext(this, _rule, refusal);

  @override
  Future<Object?> execute(covariant XContext ctx) => _body(ctx);
}

/// A `join` with `onCancel` the explorer watches: the remover the core got
/// for the callback, and what the callback heard.
final class CbWatch {
  CbWatch(this.onRemove);

  /// Called at every call of the remover, after it is counted.
  final void Function(CbWatch watch) onRemove;
  bool registered = false;
  int removes = 0;
  int heard = 0;
  bool heardAfterRemove = false;
  // Whether the job had accepted a cancellation when the core first called
  // the remover: the call was live then.
  bool markedAtRemove = false;
}

/// The context of a domain with one rule: once the scenario closes it, every
/// checkpoint refuses. It may also answer [childRefusal] with a refusal of
/// its own, which the job accepts at the next checkpoint.
final class XContext extends JobContextBase {
  XContext(XJob super.owner, this._rule, this._refusal) : xjob = owner;
  final XJob xjob;
  final void Function() _rule;
  final Cancelled? Function(XContext ctx, Cancelled? core)? _refusal;

  /// The refusal of the domain's own, once it has answered one: the same
  /// instance until the job accepts it.
  Cancelled? own;

  /// The watch of the `join` whose `onCancel` the core registers next.
  CbWatch? arm;

  @override
  Cancelled? get childRefusal {
    final answer = _refusal;
    return answer == null
        ? super.childRefusal
        : answer(this, super.childRefusal);
  }

  @override
  void check() {
    if (own case final o?) cancelOwnJob(o);
    super.check();
    _rule();
  }

  @override
  void Function() addCancelCallback(void Function() callback) {
    final remove = super.addCancelCallback(callback);
    final w = arm;
    if (w == null) return remove;
    arm = null;
    w.registered = true;
    return () {
      w.removes++;
      if (w.removes == 1) w.markedAtRemove = xjob.marked;
      w.onRemove(w);
      remove();
    };
  }
}
