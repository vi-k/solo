import 'dart:async';

import 'package:async_job/engine.dart';

import 'cancel_reason.dart';

/// A job of the core with its protected surface opened for tests.
final class ProbeJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  /// The lifecycle hooks a subclass gets, in the order they were called.
  final hooks = <String>[];

  ProbeJob(this._body, {super.key, super.observer, super.cancellable});

  /// Marks the job as one an engine hands to several callers.
  void handOut(String reason) => requireShared(reason);

  @override
  void started() => hooks.add('started');

  @override
  void finished() => hooks.add('finished');

  /// How many children are still being waited for.
  int get childCount => children.length;

  /// The waiting list itself, as a subclass of the core sees it.
  List<JobBase<Object?>> get childrenList => children;

  /// The phase the job is in; protected on [JobBase].
  bool get isDisposingNow => isDisposing;

  /// Starts the body the way an engine would.
  void launch() => start();

  /// Ends the job from the outside, the way an engine would.
  void drop(Outcome<T> outcome) => finish(outcome);

  /// Cancels the job with a cancellation of its own, the way an engine does.
  void cancelBy(Cancelled cancelled, {bool rejectable = true}) =>
      cancelWith(cancelled, rejectable: rejectable);

  /// Tells the observer about an error the way an engine does, through the
  /// door the core leaves it.
  void announce(Object error, StackTrace stackTrace) =>
      notifyObserver(error, stackTrace);

  /// Sends an error to the zone the way an engine does, when its own route for
  /// one with nowhere to go ends with nobody.
  void report(Object error, StackTrace stackTrace) =>
      reportToZone(error, stackTrace);

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<T> execute(covariant ProbeContext ctx) => _body(ctx);
}

/// The context that goes with [ProbeJob].
final class ProbeContext extends JobContextBase {
  ProbeContext(super.owner);

  /// Starts [child] the way an engine does, through the protected door, with
  /// nobody looking at its outcome.
  void adopt(Job<Object?> child) => startChild(child);

  /// Registers [callback] raw, unguarded, the way the race inside `abandonable`
  /// does.
  void Function() onCancelRaw(void Function() callback) =>
      addCancelCallback(callback);
}

/// A job of the core that refuses whoever tries to adopt it.
final class UnadoptableJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  UnadoptableJob(this._body, {super.key});

  /// Where the job is in its life; protected on [JobBase].
  JobStatus get statusNow => status;

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  void adoptedBy(JobContextBase parent) =>
      throw ArgumentError.value(this, 'child', 'refuses this parent');

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<T> execute(covariant ProbeContext ctx) => _body(ctx);
}

/// A job whose context turns every child away before it starts.
final class RefusingParentJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;
  final Cancelled? _refusal;

  /// With [refusal], every child is turned away with that one instance, the
  /// way a rule of a domain that answers with a constant does.
  RefusingParentJob(this._body, {super.key, super.observer, Cancelled? refusal})
    : _refusal = refusal;

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() => RefusingContext(this, _refusal);

  @override
  Future<T> execute(covariant RefusingContext ctx) => _body(ctx);
}

/// The context of [RefusingParentJob].
final class RefusingContext extends JobContextBase {
  final Cancelled? _refusal;

  RefusingContext(super.owner, [this._refusal]);

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) =>
      _refusal ??
      Cancelled.by(
        reason: const TestCancelReason('rules'),
        started: false,
        description: 'not now',
        // A fresh instance, never a canonicalized constant: the parent
        // keys its Expando by the outcome itself.
        stackTrace: StackTrace.current,
      );
}

/// A job whose context cancels the job itself and still lets the child in.
///
/// Stands in for a rule of a domain that says yes and, on the way, gives
/// up on the job it belongs to: `canStart` in `solo` may call `cancel()`
/// or `close()` and still answer that the child may start.
final class SelfCancellingRulesJob<T> extends JobBase<T>
    implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  SelfCancellingRulesJob(this._body, {super.key});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() => SelfCancellingContext(this);

  @override
  Future<T> execute(covariant SelfCancellingContext ctx) => _body(ctx);
}

/// The context of [SelfCancellingRulesJob].
final class SelfCancellingContext extends JobContextBase {
  SelfCancellingContext(super.owner);

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) {
    job.cancel().ignore();
    return null;
  }
}

/// A job of the core whose context refuses to be built.
///
/// Stands in for an engine whose [JobBase.createContext] throws: the child
/// never starts, and the parent must not wait for it.
final class UnstartableJob<T> extends JobBase<T> implements ChildJob<T> {
  UnstartableJob({super.key});

  @override
  JobContextBase createContext() => throw StateError('no context');

  @override
  Future<T> execute(covariant ProbeContext ctx) async =>
      throw StateError('never runs');
}

/// A job of the core with no stack left for its context.
///
/// Stands in for the bottom of a stack: [JobBase.createContext] is the
/// first thing a start calls, and a start cut short there has done nothing
/// yet.
final class NoStackForContextJob extends JobBase<void>
    implements ChildJob<void> {
  /// Called just before the stack runs out.
  final void Function()? onNoStack;

  NoStackForContextJob({super.key, this.onNoStack});

  @override
  JobContextBase createContext() {
    onNoStack?.call();
    throw const StackOverflowError();
  }

  @override
  Future<void> execute(covariant ProbeContext ctx) async =>
      throw StateError('never runs');
}

/// A job of the core with no stack for its context the first time it is
/// started.
///
/// Stands in for a handle whose start was cut short at the bottom of a
/// stack before it did a thing, and that is started again higher up.
final class NoStackAtFirstJob extends JobBase<void> implements ChildJob<void> {
  final Future<void> Function() _body;
  var _starts = 0;

  NoStackAtFirstJob(this._body, {super.key});

  @override
  JobContextBase createContext() =>
      _starts++ == 0 ? throw const StackOverflowError() : ProbeContext(this);

  @override
  Future<void> execute(covariant ProbeContext ctx) => _body();
}

/// A job with no stack for its context whose engine fails to end it.
///
/// Stands in for an override of [JobBase.finish] in a domain that throws
/// before it gets to `super`, the first time it is asked: the job is not
/// over, and whoever asked hears the error.
final class HardToEndJob extends JobBase<void> implements ChildJob<void> {
  /// How many times the job was asked to end.
  int asked = 0;

  HardToEndJob({super.key});

  @override
  void finish(Outcome<void> outcome) {
    if (asked++ == 0) {
      throw StateError('engine failed to finish');
    }
    super.finish(outcome);
  }

  @override
  JobContextBase createContext() => throw const StackOverflowError();

  @override
  Future<void> execute(covariant ProbeContext ctx) async =>
      throw StateError('never runs');
}

/// A job with a deadline whose engine fails to end it.
///
/// Started in a zone that has no stack for a timer, it is cut short after
/// it began to run, and the routine that comes back for it is thrown out
/// by an override of [JobBase.finish] in a domain.
final class HardToEndTimedJob extends JobBase<void> implements ChildJob<void> {
  /// How many times the job was asked to end.
  int asked = 0;

  HardToEndTimedJob({super.key, super.timeout});

  @override
  void finish(Outcome<void> outcome) {
    if (asked++ == 0) {
      throw StateError('engine failed to finish');
    }
    super.finish(outcome);
  }

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<void> execute(covariant ProbeContext ctx) async {}
}

/// A job whose context has no stack for the question a group asks.
///
/// Stands in for the bottom of a stack under a group that is still
/// forming: a child of the group refused to start, and the first thing the
/// group does about it is ask the context whether the job is cancelled. The
/// child that refused arms [NoStackForGroupContext.outOfStack] as it does,
/// through [NoStackForContextJob.onNoStack]: the group asks the same question
/// before every start as well.
final class NoStackForGroupJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(NoStackForGroupContext ctx) _body;

  NoStackForGroupJob(this._body, {super.key});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() => NoStackForGroupContext(this);

  @override
  Future<T> execute(covariant NoStackForGroupContext ctx) => _body(ctx);
}

/// The context of [NoStackForGroupJob].
final class NoStackForGroupContext extends JobContextBase {
  /// Whether the next read of [pendingCancel] finds no stack.
  bool outOfStack = false;

  NoStackForGroupContext(super.owner);

  @override
  Cancelled? get pendingCancel {
    if (outOfStack) {
      outOfStack = false;
      throw const StackOverflowError();
    }
    return super.pendingCancel;
  }
}

/// A job of the core with a deadline and a cleanup its context registers.
///
/// Started in a zone that has no stack for a timer, it is cut short after
/// it began to run and before its body did: the cleanup is registered, and
/// only the rest of the job's own routine can release it.
final class TimedProbeJob extends JobBase<void> implements ChildJob<void> {
  /// What the job went through, in the order it happened.
  final hooks = <String>[];

  TimedProbeJob({super.key, super.timeout, super.observer});

  @override
  void started() => hooks.add('started');

  @override
  void finished() => hooks.add('finished');

  @override
  JobContextBase createContext() =>
      ProbeContext(this)..onDispose(() => hooks.add('disposed'));

  @override
  Future<void> execute(covariant ProbeContext ctx) async => hooks.add('body');
}

/// A job of a domain that throws when its parent comes to wait for it.
///
/// Stands in for whatever may fail in the part of a routine that runs after
/// the start has returned: the parent of this job asks for it there.
final class UnwaitableJob extends JobBase<void> implements ChildJob<void> {
  UnwaitableJob({super.key});

  @override
  Future<void> get untilFinished => throw StateError('engine failed to wait');

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<void> execute(covariant ProbeContext ctx) =>
      ctx.abandonable(() => Completer<void>().future);
}

/// A job whose context has a rule that runs out of stack by itself.
///
/// Stands in for a rule of a domain with a recursion of its own. The stack
/// the child would have started on is not the one that ran out, and the
/// child has not joined the waiting list of its parent.
final class OverflowingRulesJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  OverflowingRulesJob(this._body, {super.key});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() => OverflowingRulesContext(this);

  @override
  Future<T> execute(covariant OverflowingRulesContext ctx) => _body(ctx);
}

/// The context of [OverflowingRulesJob].
final class OverflowingRulesContext extends JobContextBase {
  OverflowingRulesContext(super.owner);

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) =>
      throw const StackOverflowError();
}

/// A job whose context throws when a child asks to start.
///
/// Stands in for a rule of a domain — `canStart` in `solo` — that throws
/// instead of turning the child away.
final class ThrowingRulesJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  ThrowingRulesJob(this._body, {super.key, super.observer});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() => ThrowingRulesContext(this);

  @override
  Future<T> execute(covariant ThrowingRulesContext ctx) => _body(ctx);
}

/// The context of [ThrowingRulesJob].
final class ThrowingRulesContext extends JobContextBase {
  ThrowingRulesContext(super.owner);

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) =>
      throw StateError('rule failed');
}

/// A job whose context ends the child and then throws.
///
/// Stands in for a rule of a domain that gives up on the child — `canStart`
/// in `solo` calling `cancel()` on it — and throws afterwards: the error
/// arrives at a child that is already over.
final class ChildEndingRulesJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;
  final bool _letsIn;

  /// With [letsIn], the rule says yes instead of throwing, and the child
  /// that is over goes on to its start.
  ChildEndingRulesJob(
    this._body, {
    super.key,
    super.observer,
    bool letsIn = false,
  }) : _letsIn = letsIn;

  /// The waiting list, as a subclass of the core sees it.
  List<JobBase<Object?>> get childrenList => children;

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() =>
      ChildEndingRulesContext(this, letsIn: _letsIn);

  @override
  Future<T> execute(covariant ChildEndingRulesContext ctx) => _body(ctx);
}

/// The context of [ChildEndingRulesJob].
final class ChildEndingRulesContext extends JobContextBase {
  final bool _letsIn;

  ChildEndingRulesContext(super.owner, {bool letsIn = false})
    : _letsIn = letsIn;

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) {
    child.cancel().ignore();
    return _letsIn ? null : throw StateError('rule failed');
  }
}

/// A job whose `finished` hook throws, the way an engine can.
final class FailingHookJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  FailingHookJob(this._body, {super.key, super.observer});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  void finished() => throw StateError('hook failed');

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<T> execute(covariant ProbeContext ctx) => _body(ctx);
}

/// A job whose context cancels it the way the rules of a domain do.
///
/// The rules cancel through a cancellation nobody may refuse: neither a
/// job created with `cancellable: false` nor an uncancellable section.
final class RulesJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(RulesContext ctx) _body;

  RulesJob(this._body, {super.key, super.cancellable});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() => RulesContext(this);

  @override
  Future<T> execute(covariant RulesContext ctx) => _body(ctx);
}

/// The context of [RulesJob].
final class RulesContext extends JobContextBase {
  RulesContext(super.owner);

  /// Cancels the job the way a rule of a domain does.
  void breakRule(String description) => cancelOwnJob(
    Cancelled.by(
      reason: const TestCancelReason('rules'),
      description: description,
      stackTrace: StackTrace.current,
    ),
  );
}

/// A job of a domain that compares itself by its key.
///
/// Two children of one queue are equal to each other and are still two
/// jobs — the core has to take the right one off the waiting list.
class KeyedJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  KeyedJob(this._body, {required Object super.key});

  /// Starts the body the way an engine would.
  void launch() => start();

  // A job is mutable by nature, and the equality here is the point of the
  // helper: it stands in for a domain that compares its jobs by key.
  @override
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  bool operator ==(Object other) => other is KeyedJob && other.key == key;

  @override
  // ignore: avoid_equals_and_hash_code_on_mutable_classes
  int get hashCode => key.hashCode;

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<T> execute(covariant ProbeContext ctx) => _body(ctx);
}

/// The same job of a domain, with a context that refuses to be built.
final class UnstartableKeyedJob<T> extends KeyedJob<T> {
  UnstartableKeyedJob({required super.key})
    : super((_) async => throw StateError('never runs'));

  @override
  JobContextBase createContext() => throw StateError('no context');
}

/// A job whose context lets a test stand in for the rules of a domain.
///
/// The group checks its parent before it commits, and in `solo` that check
/// runs `keepWhile`. Here [CheckingContext.rules] is that predicate: it
/// may throw, and it may cancel something and still answer yes.
final class CheckingJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(CheckingContext ctx) _body;

  CheckingJob(this._body, {super.key, super.observer});

  /// Starts the body the way an engine would.
  void launch() => start();

  /// Cancels the job with a cancellation of its own, the way an engine does.
  void cancelBy(Cancelled cancelled, {bool rejectable = true}) =>
      cancelWith(cancelled, rejectable: rejectable);

  @override
  JobContextBase createContext() => CheckingContext(this);

  @override
  Future<T> execute(covariant CheckingContext ctx) => _body(ctx);
}

/// The context of [CheckingJob].
final class CheckingContext extends JobContextBase {
  CheckingContext(super.owner);

  /// The rules of the domain, asked once and then forgotten.
  void Function()? rules;

  @override
  void check() {
    super.check();
    final asking = rules;
    if (asking == null) {
      return;
    }
    rules = null;
    asking();
  }
}

/// A job of a domain that throws when it is asked to stop.
///
/// Stands in for an engine whose own `cancelWith` fails: whoever asked has
/// to go on, or the rest of a group would stand at its barriers for good.
final class UncancellableByBugJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;

  UncancellableByBugJob(this._body, {super.key});

  @override
  // The point of the helper is an engine that never gets to `super`.
  // ignore: must_call_super
  void cancelWith(Cancelled cancelled, {bool rejectable = true}) =>
      throw StateError('engine failed to cancel');

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<T> execute(covariant ProbeContext ctx) => _body(ctx);
}

/// An observer that runs [onEachFinish] as each job finishes.
///
/// Reaches a branch of a group synchronously, in the window a schedule of
/// microtasks cannot be picked into.
final class FinishHook extends JobObserver {
  final void Function(Job<Object?> job) onEachFinish;

  FinishHook(this.onEachFinish);

  @override
  void onFinish(Job<Object?> job) => onEachFinish(job);
}
