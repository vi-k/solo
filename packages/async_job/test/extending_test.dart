// The protected surface an engine stands on.
//
// Five of its members are held by `solo` alone and by nothing in here, so
// a change to their contract would leave this package green and redden the
// neighbour: `createEachJob`, `untilFinished`, `inUncancellableSection`,
// `heldCancel` and `creationZone`. Each of them is exercised below by a
// small engine of its own, the way `solo` does it. So is the way an engine
// answers for an error nobody answered for: through an observer of its own
// on every job, which is how `solo` reaches `Solo.onUnanswered`.
@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:async_job/engine.dart';
import 'package:fake_async/fake_async.dart';
import 'package:meta/meta.dart';
import 'package:test/test.dart';

import 'support/delay.dart';
import 'support/probe_job.dart';
import 'support/reachability.dart';

/// An engine that has its own answer for an error nobody answered for: it
/// puts an observer of its own on every job, the way `solo` does, and
/// answers there.
final class AnsweringJob<T> extends JobBase<T> implements ChildJob<T> {
  final Future<T> Function(JobContext ctx) _body;
  final EngineAnswer _answer;

  factory AnsweringJob(
    Future<T> Function(JobContext ctx) body, {
    Object? key,
    bool cancellable = true,
  }) {
    final answer = EngineAnswer();
    return AnsweringJob._(
      body,
      answer,
      key: key,
      cancellable: cancellable,
      observer: answer,
    );
  }

  AnsweringJob._(
    this._body,
    this._answer, {
    super.key,
    super.cancellable,
    super.observer,
  });

  /// What reached the engine's answer instead of the zone.
  List<Object> get answered => _answer.answered;

  @override
  JobContextBase createContext() => DomainContext(this);

  @override
  Future<T> execute(covariant DomainContext ctx) => _body(ctx);
}

final class DomainContext extends JobContextBase {
  DomainContext(super.owner);

  /// A rule of the domain: a cancellation the job cannot refuse.
  void breakRule() => cancelOwnJob(const Cancelled.by(reason: RuleReason()));
}

final class RuleReason extends CancelReason {
  const RuleReason();

  @override
  String get name => 'rule';
}

/// The observer of [AnsweringJob]: it hears nothing and answers for
/// everything nobody else answered for.
final class EngineAnswer extends JobObserver with JobAnswerer {
  final answered = <Object>[];

  @override
  void onUnanswered(Job<Object?> job, Object error, StackTrace stackTrace) =>
      answered.add(error);
}

/// An engine that waits for a job the way it waits for a child: without
/// observing, so a failure nobody looked at still goes to the zone.
final class WaitingJob<T> extends JobBase<T> implements ChildJob<T> {
  WaitingJob(this._body, {super.key});

  final Future<T> Function(JobContext ctx) _body;

  Future<void> get waited => untilFinished;

  void launch() => start();

  @override
  JobContextBase createContext() => DomainContext(this);

  @override
  Future<T> execute(covariant DomainContext ctx) => _body(ctx);
}

/// An engine that starts a job later, from a queue, in the zone the job
/// was created in.
final class QueuedJob<T> extends JobBase<T> implements ChildJob<T> {
  QueuedJob(this._body);

  final Future<T> Function(JobContext ctx) _body;

  Zone get zone => creationZone;

  void launch() => creationZone.run(start);

  @override
  JobContextBase createContext() => DomainContext(this);

  @override
  Future<T> execute(covariant DomainContext ctx) => _body(ctx);
}

/// An engine whose context, while it is built, cancels the job it is for:
/// a rule of its domain asked at creation and found wanting.
final class RefusingContextJob<T> extends JobBase<T> implements ChildJob<T> {
  RefusingContextJob(this._body);

  final Future<T> Function(JobContext ctx) _body;

  bool ran = false;

  void launch() => start();

  @override
  JobContextBase createContext() {
    cancel().ignore();
    return DomainContext(this);
  }

  @override
  Future<T> execute(covariant DomainContext ctx) {
    ran = true;
    return _body(ctx);
  }
}

/// An engine whose bookkeeping at the start fails.
final class FailingStartJob<T> extends JobBase<T> implements ChildJob<T> {
  FailingStartJob(this._body, {super.observer});

  final Future<T> Function(JobContext ctx) _body;

  void launch() => start();

  @override
  void started() => throw StateError('bookkeeping');

  @override
  JobContextBase createContext() => DomainContext(this);

  @override
  Future<T> execute(covariant DomainContext ctx) => _body(ctx);
}

/// An engine that wants to say why it is still waiting.
final class SectionJob<T> extends JobBase<T> implements ChildJob<T> {
  SectionJob(this._body, {super.key});

  final Future<T> Function(JobContext ctx) _body;

  bool get inSection => inUncancellableSection;

  Cancelled? get held => heldCancel;

  late final DomainContext context;

  void launch() => start();

  void end(Outcome<T> outcome) => finish(outcome);

  @override
  JobContextBase createContext() => context = DomainContext(this);

  @override
  Future<T> execute(covariant DomainContext ctx) => _body(ctx);
}

/// An engine that restricts child ownership: the children of `each` are
/// jobs of its own making.
final class EachJob<T> extends JobBase<T> implements ChildJob<T> {
  EachJob(this._body, {super.key});

  final Future<T> Function(JobContext ctx) _body;

  void launch() => start();

  @override
  JobContextBase createContext() => EachContext(this);

  @override
  Future<T> execute(covariant EachContext ctx) => _body(ctx);
}

final class EachContext extends JobContextBase {
  EachContext(super.owner);

  static final made = <ChildJob<void>>[];

  @override
  Job<void> createEachJob(
    Future<void> Function(JobContext ctx) body, {
    Object? key,
    String Function()? describe,
  }) {
    final child = Job.deferred<void>(
      body,
      key: key,
      describe: () => 'a child of mine, ${describe?.call()}',
    );
    made.add(child);
    return child;
  }
}

/// An engine that makes the children of its jobs itself: it overrides
/// `child`, and `each` takes its children from there as well.
final class ChildMakingJob<T> extends JobBase<T> implements ChildJob<T> {
  ChildMakingJob(this._body);

  final Future<T> Function(JobContext ctx) _body;

  void launch() => start();

  @override
  JobContextBase createContext() => ChildMakingContext(this);

  @override
  Future<T> execute(covariant ChildMakingContext ctx) => _body(ctx);
}

final class ChildMakingContext extends JobContextBase {
  ChildMakingContext(super.owner);

  static final made = <ChildJob<Object?>>[];

  @override
  @useResult
  ChildJob<T> child<T>(
    Future<T> Function(JobContext ctx) body, {
    Object? key,
    String Function()? describe,
    Duration? timeout,
  }) {
    final child = Job.deferred<T>(
      body,
      key: key,
      describe: () => 'a child of mine',
      timeout: timeout,
    );
    made.add(child);
    return child;
  }
}

/// What the rule of a domain throws when it no longer holds.
final class RuleBroken implements Exception {
  const RuleBroken();
}

/// An engine whose domain knows the job is about to accept a cancellation
/// and turns children away with it before it does.
final class DoomedJob<T> extends JobBase<T> implements ChildJob<T> {
  DoomedJob(this._body);

  final Future<T> Function(DoomingContext ctx) _body;

  void launch() => start();

  @override
  JobContextBase createContext() => DoomingContext(this);

  @override
  Future<T> execute(covariant DoomingContext ctx) => _body(ctx);
}

final class DoomingContext extends JobContextBase {
  DoomingContext(super.owner);

  /// The cancellation the job is about to accept.
  Cancelled? doom;

  /// Thrown by the next read of [childRefusal], once.
  Exception? breakNextRead;

  /// Run by the rule of the domain before it lets a child in.
  void Function()? onRule;

  @override
  Cancelled? get childRefusal {
    if (breakNextRead case final error?) {
      breakNextRead = null;
      throw error;
    }
    return super.childRefusal ?? doom;
  }

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) {
    onRule?.call();
    return super.beforeChildStart(child);
  }

  /// Accepts [doom], as the domain promised.
  void fall() => cancelOwnJob(doom!);
}

/// An engine of a domain written before [JobContextBase.childRefusal]: its
/// context answers [JobContextBase.pendingCancel] with a cancellation of its
/// own, which the core never asked when a child started.
final class OldDomainJob<T> extends JobBase<T> {
  OldDomainJob(this._body);

  final Future<T> Function(OldDomainContext ctx) _body;

  void launch() => start();

  @override
  JobContextBase createContext() => OldDomainContext(this);

  @override
  Future<T> execute(covariant OldDomainContext ctx) => _body(ctx);
}

final class OldDomainContext extends JobContextBase {
  OldDomainContext(super.owner);

  @override
  Cancelled? get pendingCancel =>
      super.pendingCancel ?? const Cancelled('of the domain');
}

/// An engine whose domain is made of hooks a test sets: the answer to
/// [JobContextBase.childRefusal], a rule run before a child starts, and the
/// cancellation of a domain written before that member.
final class HookedJob<T> extends JobBase<T> implements ChildJob<T> {
  HookedJob(
    this._body, {
    super.observer,
    this.ownPending,
    this.onReadCancelled,
    this.adoptOnce = false,
    this.finishError,
  });

  final Future<T> Function(HookedContext ctx) _body;

  /// The answer to [pendingCancel], in place of the default: a domain that
  /// overrides it on the job.
  final Cancelled? Function()? ownPending;

  /// Run first by every read of [isCancelled]: an engine whose answer
  /// throws.
  final void Function()? onReadCancelled;

  /// Refuses a second adoption, as `solo` does.
  final bool adoptOnce;

  /// Thrown from [finish] once the outcome is in.
  final Object? finishError;

  /// Thrown from [notifyError].
  Object? reportError;

  /// Run first by every read of [isFinished]: an engine whose answer throws.
  void Function()? readFinished;

  /// Run first by every read of [isRunning]: an engine whose answer throws.
  void Function()? readRunning;

  var _adoptions = 0;

  void launch() => start();

  /// Ends the job by hand.
  void end(Outcome<T> outcome) => finish(outcome);

  @override
  void adoptedBy(JobContextBase parent) {
    if (adoptOnce && ++_adoptions > 1) {
      throw StateError('$this adopted twice');
    }
  }

  @override
  void finish(Outcome<T> outcome) {
    super.finish(outcome);
    if (finishError case final error?) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }

  @override
  void notifyError(Object error, StackTrace stackTrace) {
    if (reportError case final error?) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
    super.notifyError(error, stackTrace);
  }

  @override
  bool get isCancelled {
    onReadCancelled?.call();
    return super.isCancelled;
  }

  @override
  bool get isFinished {
    readFinished?.call();
    return super.isFinished;
  }

  @override
  bool get isRunning {
    readRunning?.call();
    return super.isRunning;
  }

  @override
  Cancelled? get pendingCancel {
    final hook = ownPending;
    return hook == null ? super.pendingCancel : hook();
  }

  @override
  JobContextBase createContext() => HookedContext(this);

  @override
  Future<T> execute(covariant HookedContext ctx) => _body(ctx);
}

final class HookedContext extends JobContextBase {
  HookedContext(super.owner);

  /// The answer to [childRefusal], in place of the default. It reads the
  /// default through `readSuper`, if at all: the default reads
  /// [JobBase.pendingCancel], and a test may need it left alone.
  Cancelled? Function(Cancelled? Function() readSuper)? refusal;

  /// Run first by the rule of the domain, before it lets [child] in.
  void Function(JobBase<Object?> child)? rule;

  /// The cancellation [pendingCancel] adds, the way a domain written before
  /// [childRefusal] would.
  Cancelled? Function()? legacyPending;

  /// Run first by [startChild]: `true` takes the start over.
  bool Function(Job<Object?> child)? startHook;

  /// Run first by [throwIfUnattended], with its action.
  void Function(String action)? unattendedHook;

  @override
  void throwIfUnattended(String action) {
    unattendedHook?.call(action);
    super.throwIfUnattended(action);
  }

  @override
  void startChild<T>(Job<T> child) {
    if (startHook?.call(child) ?? false) {
      return;
    }
    super.startChild(child);
  }

  @override
  Cancelled? get childRefusal {
    final hook = refusal;
    return hook == null ? super.childRefusal : hook(() => super.childRefusal);
  }

  @override
  Cancelled? get pendingCancel => super.pendingCancel ?? legacyPending?.call();

  @override
  Cancelled? beforeChildStart(JobBase<Object?> child) {
    rule?.call(child);
    return super.beforeChildStart(child);
  }

  /// Accepts [cancelled].
  void fall(Cancelled cancelled) => cancelOwnJob(cancelled);
}

/// Starts itself through the context from [adoptedBy], once: an engine whose
/// adoption runs code that starts the very handle being adopted.
final class SelfStartingJob extends HookedJob<void> {
  SelfStartingJob() : super((_) async {});

  HookedContext? ctx;

  /// What came out of the start made from [adoptedBy].
  Object? nested;

  var _inside = false;

  @override
  void adoptedBy(JobContextBase parent) {
    super.adoptedBy(parent);
    if (ctx case final c? when !_inside && nested == null) {
      _inside = true;
      try {
        c.start(this);
      } on Object catch (e) {
        nested = e;
      } finally {
        _inside = false;
      }
    }
  }
}

Cancelled freshDoom() => Cancelled.by(
  reason: const RuleReason(),
  // A fresh instance: the refusal is told by identity.
  stackTrace: StackTrace.current,
);

/// [child] was turned away with [doom] before its body ran.
void expectTurnedAway(Job<Object?> child, Cancelled doom) {
  expect(child.outcome, isA<Cancelled>());
  final outcome = child.outcome! as Cancelled;
  expect(outcome.started, isFalse);
  expect((outcome.reason as ParentCancelReason).cause, same(doom));
}

/// An engine whose `finished` hook runs code of the test: a hook that ends
/// the wait of the body on the spot.
final class FinishHookJob<T> extends JobBase<T> implements ChildJob<T> {
  FinishHookJob(this._body);

  final Future<T> Function(JobContext ctx, FinishHookJob<T> self) _body;

  /// Run by [finished].
  void Function()? onFinished;

  /// Ends the job by hand.
  void end(Outcome<T> outcome) => finish(outcome);

  @override
  void finished() => onFinished?.call();

  @override
  JobContextBase createContext() => ProbeContext(this);

  @override
  Future<T> execute(covariant JobContextBase ctx) => _body(ctx, this);
}

void main() {
  test(
    "the engine's observer answers for the failure a group did not throw",
    () {
      fakeAsync((async) {
        final first = AnsweringJob<int>(key: 'a', (ctx) async {
          await ctx.abandonable(() => delay(10));
          throw StateError('first');
        });
        // Refuses the stop the group asks for, runs on and fails on its own:
        // a diagnosis of its own, which the caller never sees, because the
        // group throws the first failure and only that one.
        final second = AnsweringJob<int>(key: 'b', cancellable: false, (
          ctx,
        ) async {
          await ctx.abandonable(() => delay(20));
          throw StateError('second');
        });
        Object? thrown;
        Job<void>((ctx) async {
          try {
            await ctx.runAll([first, second]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.flushTimers();
        expect('$thrown', 'Bad state: first');
        expect(first.answered, isEmpty, reason: 'this one reached the caller');
        expect(
          second.answered.map((error) => '$error').toList(),
          ['Bad state: second'],
          reason:
              'and this one reached the answer of the engine, which is '
              'the whole reason the engine puts an observer of its own on '
              'every job',
        );
      });
    },
  );

  test('without an answer of its own it goes to the zone', () {
    final caught = <Object>[];
    Object? thrown;
    runZonedGuarded(() {
      fakeAsync((async) {
        final second = Job.deferred<int>(key: 'b', cancellable: false, (
          ctx,
        ) async {
          await ctx.abandonable(() => delay(20));
          throw StateError('second');
        });
        Job<void>((ctx) async {
          try {
            await ctx.runAll([
              Job.deferred<int>(key: 'a', (ctx) async {
                await ctx.abandonable(() => delay(10));
                throw StateError('first');
              }),
              second,
            ]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.flushTimers();
      });
    }, (error, stackTrace) => caught.add(error));
    expect('$thrown', 'Bad state: first');
    expect(caught.map((error) => '$error').toList(), ['Bad state: second']);
  });

  test('createEachJob is where the children of each come from', () {
    fakeAsync((async) {
      EachContext.made.clear();
      final seen = <int>[];
      final controller = StreamController<int>();
      late Job<void> subscription;
      final job =
          EachJob<void>((ctx) async {
              subscription = ctx.each(controller.stream, key: 'events', (
                ctx,
                event,
              ) {
                seen.add(event);
              });
              await ctx.abandonable(() => delay(50));
            })
            ..ignoreFailure()
            ..launch();
      async.flushMicrotasks();
      controller.add(1);
      async.flushMicrotasks();
      // Closed, or the subscription child never ends and the job waits for
      // it for ever -- which is the point of `each` and not of this test.
      unawaited(controller.close());
      async.elapse(const Duration(milliseconds: 60));
      expect(
        EachContext.made.map((child) => '$child').toList(),
        ['Job(events: a child of mine, each)'],
        reason:
            'the engine restricts child ownership, and the factory is '
            'the only way it can; the name each was given, and the default '
            'description, reach the factory',
      );
      expect(identical(subscription, EachContext.made.single), isTrue);
      expect(seen, [1]);
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('an engine that overrides child gives each its children too', () {
    fakeAsync((async) {
      ChildMakingContext.made.clear();
      final controller = StreamController<int>();
      late Job<void> subscription;
      final job =
          ChildMakingJob<void>((ctx) async {
              await ctx.run(ctx.child(key: 'step', (ctx) async {}));
              subscription = ctx.each(
                controller.stream,
                key: 'events',
                (ctx, _) {},
              );
            })
            ..ignoreFailure()
            ..launch();
      async.flushMicrotasks();
      unawaited(controller.close());
      async.flushTimers();
      expect(ChildMakingContext.made.map((child) => '$child').toList(), [
        'Job(step: a child of mine)',
        'Job(events: a child of mine)',
      ]);
      expect(identical(subscription, ChildMakingContext.made.last), isTrue);
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('an engine with rules that keeps child gets a child of the core', () {
    fakeAsync((async) {
      JobContext? childContext;
      var ranThrough = false;
      Object? thrown;
      final job = CheckingJob<void>((ctx) async {
        final child = ctx.child<void>((ctx) async {
          childContext = ctx;
          await ctx.abandonable(() => delay(10));
          ranThrough = true;
        });
        ctx.rules = () => throw const RuleBroken();
        try {
          await ctx.run(child);
        } on RuleBroken catch (error) {
          thrown = error;
        }
      })..launch();
      async.flushTimers();
      expect(childContext, isNot(isA<CheckingContext>()));
      expect(
        ranThrough,
        isTrue,
        reason: 'the context of the core asks no rules of the engine',
      );
      expect(
        thrown,
        isA<RuleBroken>(),
        reason: 'the parent still asks its own when the child is over',
      );
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('untilFinished waits without observing the failure', () {
    final caught = <Object>[];
    var waited = false;
    runZonedGuarded(() {
      fakeAsync((async) {
        final job = WaitingJob<int>((ctx) async => throw StateError('boom'))
          ..launch();
        job.waited.then((_) => waited = true).ignore();
        async.flushMicrotasks();
      });
    }, (error, stackTrace) => caught.add(error));
    expect(waited, isTrue);
    expect(
      caught.map((error) => '$error').toList(),
      ['Bad state: boom'],
      reason:
          'the waiting of an engine is not observation, so a failure '
          'nobody looked at still goes to the zone',
    );
  });

  test('done, unlike untilFinished, is observation', () {
    final caught = <Object>[];
    runZonedGuarded(() {
      fakeAsync((async) {
        final job = WaitingJob<int>((ctx) async => throw StateError('boom'))
          ..launch();
        job.done.ignore();
        async.flushMicrotasks();
      });
    }, (error, stackTrace) => caught.add(error));
    expect(caught, isEmpty);
  });

  // `doc/engine.md`: `abandonable`, `join` and `uncancellable` begin by
  // calling `check()`. A rule already broken stops the action before it starts;
  // asked only after, it would let the action run for a job whose rules no
  // longer hold.
  final members =
      <
        String,
        Future<void> Function(JobContext ctx, Future<void> Function() action)
      >{
        'abandonable': (ctx, action) => ctx.abandonable(action),
        'join': (ctx, action) => ctx.join(action),
        'uncancellable': (ctx, action) => ctx.uncancellable(action),
      };
  for (final MapEntry(key: name, value: call) in members.entries) {
    test('$name asks check() before the action runs', () {
      fakeAsync((async) {
        var ran = false;
        Object? thrown;
        final job = CheckingJob<void>((ctx) async {
          ctx.rules = () => throw const RuleBroken();
          try {
            await call(ctx, () async => ran = true);
          } on RuleBroken catch (error) {
            thrown = error;
          }
        })..launch();
        async.flushMicrotasks();
        expect(thrown, isA<RuleBroken>());
        expect(ran, isFalse, reason: 'the rule was broken before the call');
        expect(job.outcome, isA<Done<void>>());
      });
    });
  }

  // `doc/engine.md` puts `pause` with them: its action is the wait.
  test('pause asks check() before the wait begins', () {
    fakeAsync((async) {
      Object? thrown;
      final job = CheckingJob<void>((ctx) async {
        ctx.rules = () => throw const RuleBroken();
        try {
          await ctx.pause(const Duration(milliseconds: 10));
        } on RuleBroken catch (error) {
          thrown = error;
        }
      })..launch();
      async.flushMicrotasks();
      expect(thrown, isA<RuleBroken>(), reason: 'no time has passed');
      expect(async.pendingTimers, isEmpty, reason: 'the wait never began');
      expect(job.outcome, isA<Done<void>>());
    });
  });

  // `doc/engine.md`: `join` asks `check()` again after its action, and
  // the other three do not. A rule broken while the action runs is noticed
  // there by `join` alone.
  final during =
      <
        String,
        Future<void> Function(CheckingContext ctx, void Function() breakRule)
      >{
        'abandonable': (ctx, breakRule) =>
            ctx.abandonable(() async => breakRule()),
        'join': (ctx, breakRule) => ctx.join(() async => breakRule()),
        'pause': (ctx, breakRule) {
          Timer(const Duration(milliseconds: 5), breakRule);
          return ctx.pause(const Duration(milliseconds: 10));
        },
        'uncancellable': (ctx, breakRule) =>
            ctx.uncancellable(() async => breakRule()),
      };
  for (final MapEntry(key: name, value: call) in during.entries) {
    final asksAfter = name == 'join';
    test(
      '$name ${asksAfter ? 'asks' : 'does not ask'} check() after the action',
      () {
        fakeAsync((async) {
          Object? thrown;
          late CheckingContext context;
          final job = CheckingJob<void>((ctx) async {
            context = ctx;
            try {
              await call(ctx, () => ctx.rules = () => throw const RuleBroken());
            } on RuleBroken catch (error) {
              thrown = error;
            }
          })..launch();
          async.flushTimers();
          if (asksAfter) {
            expect(thrown, isA<RuleBroken>());
          } else {
            expect(thrown, isNull);
            expect(context.rules, isNotNull, reason: 'nobody asked the rule');
          }
          expect(job.outcome, isA<Done<void>>());
        });
      },
    );
  }

  test('an empty runAll asks check(), as a group of children does', () {
    fakeAsync((async) {
      Object? thrown;
      final job = CheckingJob<void>((ctx) async {
        ctx.rules = () => throw const RuleBroken();
        // The call itself comes back: the rule's error is in its future.
        final group = ctx.runAll(<ChildJob<void>>[]);
        try {
          await group;
        } on RuleBroken catch (error) {
          thrown = error;
        }
      })..launch();
      async.flushMicrotasks();
      expect(thrown, isA<RuleBroken>());
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('inUncancellableSection is open while the section is', () {
    fakeAsync((async) {
      final inside = <bool>[];
      late SectionJob<void> job;
      job = SectionJob<void>((ctx) async {
        inside.add(job.inSection);
        await ctx.uncancellable(() async {
          inside.add(job.inSection);
          await delay(10);
        });
        inside.add(job.inSection);
      });
      job.launch();
      async.flushTimers();
      expect(
        inside,
        [false, true, false],
        reason:
            'an engine waiting for this job says why, and an open '
            'section is one of the answers',
      );
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('heldCancel names the cancellation a section holds, and no other', () {
    fakeAsync((async) {
      final seen = <String>[];
      late SectionJob<void> job;
      job = SectionJob<void>((ctx) async {
        await ctx.uncancellable(() async {
          await delay(10);
          seen.add('asked nothing: ${job.held}');
          await delay(10);
          seen.add('asked: ${job.held}');
          await delay(10);
        });
      });
      job.launch();
      async.elapse(const Duration(milliseconds: 15));
      unawaited(job.cancel());
      async.elapse(const Duration(milliseconds: 10));
      seen.add('let through: ${job.held}');
      async.flushTimers();

      expect(seen, [
        'asked nothing: null',
        'asked: Cancelled(manual)',
        'let through: Cancelled(manual)',
      ]);
      expect(job.held, isNull, reason: 'the section closed and let it go');
      expect(job.outcome, isA<Cancelled>());
    });
  });

  test(
    'a cancellation the job cannot refuse drops the one a section holds',
    () {
      fakeAsync((async) {
        final seen = <String>[];
        late SectionJob<void> job;
        job =
            SectionJob<void>((ctx) async {
              ctx.onCancel(() => seen.add('onCancel: ${job.held}'));
              await ctx.uncancellable(() async {
                await delay(10);
                seen.add('held: ${job.held}');
                await delay(10);
                seen.add('after the rule: ${job.held}');
                await delay(10);
              });
            })..whenCancelled(
              (cancelled) =>
                  seen.add('accepted: $cancelled, held: ${job.held}'),
            );
        job.launch();
        async.elapse(const Duration(milliseconds: 5));
        var asked = false;
        unawaited(job.cancel().then((_) => asked = true));
        async.elapse(const Duration(milliseconds: 10));
        job.context.breakRule();
        async.flushMicrotasks();
        expect(asked, isFalse, reason: 'the job still runs its section');
        async.flushTimers();

        expect(seen, [
          'held: Cancelled(manual)',
          'onCancel: null',
          'accepted: Cancelled(rule), held: null',
          'after the rule: null',
        ]);
        expect(
          (job.outcome! as Cancelled).reason,
          isA<RuleReason>(),
          reason: 'the rule wins, and the held cancellation never lands',
        );
        expect(asked, isTrue, reason: 'whoever asked still hears the end');
      });
    },
  );

  test('a job the engine finishes drops what a section holds', () {
    fakeAsync((async) {
      final job =
          SectionJob<int>((ctx) async {
              await ctx.uncancellable(() => delay(100));
              return 7;
            })
            ..ignoreFailure()
            ..launch();
      async.elapse(const Duration(milliseconds: 5));
      unawaited(job.cancel());
      expect(job.held, isA<Cancelled>());
      job.end(const Done(9));

      expect(job.held, isNull, reason: 'it would land on a job that is over');
      async.flushTimers();
      expect(job.outcome, isA<Done<int>>());
    });
  });

  test(
    'a body that cancels itself drops what a section it left open holds',
    () {
      fakeAsync((async) {
        final job = SectionJob<void>((ctx) async {
          unawaited(ctx.uncancellable(() => delay(100)));
          unawaited(
            ctx.run(Job.deferred<void>(cancellable: false, (_) => delay(80))),
          );
          await delay(20);
          throw const Cancelled('self');
        })..launch();
        async.elapse(const Duration(milliseconds: 5));
        unawaited(job.cancel());
        async.elapse(const Duration(milliseconds: 20));

        expect(job.isFinished, isFalse, reason: 'its child still runs');
        expect(job.held, isNull, reason: 'the job already accepted its own');
        async.flushTimers();
        expect((job.outcome! as Cancelled).reason, isA<BodyCancelReason>());
      });
    },
  );

  test('a body that returns before its child keeps what a section holds', () {
    fakeAsync((async) {
      final job =
          SectionJob<int>((ctx) async {
              unawaited(ctx.uncancellable(() => delay(50)));
              unawaited(
                ctx.run(
                  Job.deferred<void>(cancellable: false, (_) => delay(100)),
                ),
              );
              await delay(20);
              return 7;
            })
            ..ignoreFailure()
            ..launch();
      async.elapse(const Duration(milliseconds: 5));
      unawaited(job.cancel());
      async.elapse(const Duration(milliseconds: 20));

      expect(
        job.held,
        isA<Cancelled>(),
        reason: 'the job is not over, and the section may still land it',
      );
      async.flushTimers();
      expect((job.outcome! as Cancelled).reason, isA<ManualCancelReason>());
    });
  });

  test('creationZone is where a queue that took a job later starts it', () {
    fakeAsync((async) {
      final ranIn = <Object?>[];
      final job = runZoned(
        () => QueuedJob<void>((ctx) async => ranIn.add(Zone.current[#where])),
        zoneValues: {#where: 'made'},
      );
      runZoned(job.launch, zoneValues: {#where: 'woke'});
      async.flushTimers();
      expect(
        ranIn,
        ['made'],
        reason:
            'the queue runs in the zone of whatever woke it, and the '
            'body belongs to the zone the job was made in',
      );
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('inside unattended work creationZone is where the work came from', () {
    fakeAsync((async) {
      late final Zone body;
      late final Zone work;
      late final Zone seen;
      late final QueuedJob<void> made;
      Job<void>((ctx) async {
        body = Zone.current;
        ctx.unattended(() {
          work = Zone.current;
          made = QueuedJob<void>((c) async {});
          seen = made.zone;
        });
      });
      async.flushTimers();
      expect(identical(work, body), isFalse);
      expect(
        identical(seen, body),
        isTrue,
        reason:
            'the fork carries the job that started the work, and a job '
            'waiting in a queue would hold that job through it',
      );
      made.launch();
      async.flushTimers();
      expect(made.outcome, isA<Done<void>>());
    });
  });

  test('a job the engine ends while building its context stays ended', () {
    final zone = <Object>[];
    Outcome<int>? outcome;
    var ran = true;
    runZonedGuarded(() {
      fakeAsync((async) {
        final job = RefusingContextJob<int>((ctx) async => 42)..launch();
        async.flushTimers();
        outcome = job.outcome;
        ran = job.ran;
      });
    }, (error, stackTrace) => zone.add(error));
    expect(outcome, isA<Cancelled>());
    expect((outcome! as Cancelled).started, isFalse);
    expect(ran, isFalse, reason: 'a finished job does not run');
    expect(zone, isEmpty);
  });

  test('a started hook that throws does not leave the job running', () {
    fakeAsync((async) {
      final answer = EngineAnswer();
      final job = FailingStartJob<int>(observer: answer, (ctx) async => 42)
        ..launch();
      async.flushTimers();
      expect(job.outcome, isA<Done<int>>(), reason: 'the body ran and ended');
      expect(answer.answered.map((error) => '$error'), [
        'Bad state: bookkeeping',
      ]);
    });
  });

  for (final (by, how, ends, says) in [
    ('rule', 'start', 'body', 'has ended its body'),
    ('rule', 'runAll', 'body', 'has ended its body'),
    ('rule', 'start', 'job', 'has already finished'),
    ('refusal', 'start', 'body', 'has ended its body'),
  ]) {
    test('a $by that ends the $ends of the parent turns away the child it '
        'lets in through $how', () {
      final zone = <Object>[];
      fakeAsync((async) {
        // Sync: the rule, or the read of the refusal after it, ends the body
        // while it answers, and the parent is over before the core reads
        // anything again.
        final resume = Completer<void>.sync();
        var asked = false;
        final hold = Completer<void>();
        late HookedContext rootCtx;
        late ChildJob<void> child;
        var ran = false;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            rootCtx = ctx
              ..rule = (c) {
                if (!identical(c, child)) return;
                if (by == 'refusal') {
                  asked = true;
                } else if (ends == 'body') {
                  resume.complete();
                } else {
                  root.end(const Done(null));
                }
              }
              ..refusal = (readSuper) {
                if (asked) {
                  asked = false;
                  resume.complete();
                }
                return readSuper();
              };
            child = ctx.child((_) async {
              ran = true;
              await hold.future;
            });
            await resume.future;
          })..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        Object? error;
        try {
          if (how == 'start') {
            rootCtx.start(child);
          } else {
            rootCtx.runAll([child]).ignore();
          }
        } on Object catch (e) {
          error = e;
        }
        async.elapse(const Duration(days: 1));
        expect(
          error,
          isA<StateError>().having((e) => e.message, 'message', contains(says)),
        );
        expect(ran, isFalse, reason: 'no child runs past its parent');
        expect(
          (child.outcome! as Failed).error,
          same(error),
          reason: 'ended, as a child a rule throws at is',
        );
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });
  }

  test('a rule that ends the body of the parent turns away a later branch '
      'of a group and ends the group with its error', () {
    final zone = <Object>[];
    fakeAsync((async) {
      // Sync: the rule of the second branch ends the body while it answers.
      final resume = Completer<void>.sync();
      late HookedContext rootCtx;
      late ChildJob<void> first;
      late ChildJob<void> second;
      var secondRan = false;
      late HookedJob<void> root;
      runZonedGuarded(() {
        root = HookedJob<void>((ctx) async {
          rootCtx = ctx
            ..rule = (c) {
              if (identical(c, second)) resume.complete();
            };
          // Hears no cancellation: the group gives its error once the
          // branch it stops is over.
          first = ctx.child((_) => delay(60 * 60 * 1000));
          second = ctx.child((_) async {
            secondRan = true;
          });
          await resume.future;
        })..launch();
      }, (e, _) => zone.add(e));
      async.flushMicrotasks();
      Object? thrownAtOnce;
      Object? groupError;
      try {
        rootCtx
            .runAll([first, second])
            .then<void>(
              (_) {},
              onError: (Object e) {
                groupError = e;
              },
            );
      } on Object catch (e) {
        thrownAtOnce = e;
      }
      async.elapse(const Duration(days: 1));
      expect(thrownAtOnce, isNull, reason: 'a branch is already in');
      expect(
        groupError,
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('has ended its body'),
        ),
      );
      expect(secondRan, isFalse, reason: 'no child runs past its parent');
      expect((second.outcome! as Failed).error, same(groupError));
      expect(first.outcome, isA<Cancelled>(), reason: 'the group stops it');
      expect(root.outcome, isA<Done<void>>());
      expect(zone, isEmpty);
    });
  });

  group('heldCancellation', () {
    test(
      'goes back to null when a cancellation the job cannot refuse lands',
      () {
        fakeAsync((async) {
          final seen = <String>[];
          final job = SectionJob<void>((ctx) async {
            await ctx.uncancellable(() async {
              await delay(10);
              seen.add('held: ${ctx.heldCancellation}');
              await delay(10);
              seen.add(
                'after the rule: ${ctx.heldCancellation}, '
                '${ctx.job.isCancelled}',
              );
            });
          })..launch();
          async.elapse(const Duration(milliseconds: 5));
          unawaited(job.cancel());
          async.elapse(const Duration(milliseconds: 10));
          job.context.breakRule();
          async.flushTimers();
          expect(seen, [
            'held: Cancelled(manual)',
            'after the rule: null, true',
          ]);
        });
      },
    );

    test('the step sees a rule of the engine through isCancelled', () {
      for (final asked in [true, false]) {
        fakeAsync((async) {
          final saved = <int>[];
          final job = SectionJob<int>((ctx) async {
            final receipt = await ctx.uncancellable(() async {
              final receipt = await delay(20).then((_) => 42);
              if (ctx.heldCancellation != null || ctx.job.isCancelled) {
                saved.add(receipt);
              }
              return receipt;
            });
            return receipt;
          })..launch();
          async.elapse(const Duration(milliseconds: 5));
          if (asked) unawaited(job.cancel());
          async.elapse(const Duration(milliseconds: 5));
          job.context.breakRule();
          async.flushTimers();
          expect(saved, [42], reason: 'cancel() asked first: $asked');
          expect(
            (job.outcome! as Cancelled).reason,
            isA<RuleReason>(),
            reason: 'cancel() asked first: $asked',
          );
        });
      }
    });
  });

  group('childRefusal', () {
    test('turns run away at once with the cancellation of the domain', () {
      fakeAsync((async) {
        final doom = freshDoom();
        var bodyRan = false;
        late ChildJob<int> child;
        Object? thrown;
        DoomedJob<void>((ctx) async {
          child = ctx.child((_) async {
            bodyRan = true;
            return 1;
          });
          ctx.doom = doom;
          try {
            ctx.run(child).ignore();
          } on Object catch (error) {
            thrown = error;
          }
          ctx.fall();
        }).launch();
        async.flushMicrotasks();
        expect(thrown, same(doom));
        expectTurnedAway(child, doom);
        expect(bodyRan, isFalse);
      });
    });

    test('turns start away at once with the cancellation of the domain', () {
      fakeAsync((async) {
        final doom = freshDoom();
        late ChildJob<int> child;
        Object? thrown;
        DoomedJob<void>((ctx) async {
          child = ctx.child((_) async => 1);
          ctx.doom = doom;
          try {
            ctx.start(child);
          } on Object catch (error) {
            thrown = error;
          }
          ctx.fall();
        }).launch();
        async.flushMicrotasks();
        expect(thrown, same(doom));
        expectTurnedAway(child, doom);
      });
    });

    test('turns every branch of runAll away, from the call itself', () {
      fakeAsync((async) {
        final doom = freshDoom();
        late List<ChildJob<int>> branches;
        Object? thrown;
        DoomedJob<void>((ctx) async {
          branches = [ctx.child((_) async => 1), ctx.child((_) async => 2)];
          ctx.doom = doom;
          try {
            ctx.runAll(branches).ignore();
          } on Object catch (error) {
            thrown = error;
          }
          ctx.fall();
        }).launch();
        async.flushMicrotasks();
        expect(thrown, same(doom), reason: 'thrown, not handed to the future');
        for (final branch in branches) {
          expectTurnedAway(branch, doom);
        }
      });
    });

    test('turns an empty group away as well', () {
      fakeAsync((async) {
        final doom = freshDoom();
        Object? thrown;
        DoomedJob<void>((ctx) async {
          ctx.doom = doom;
          try {
            ctx.runAll(<ChildJob<int>>[]).ignore();
          } on Object catch (error) {
            thrown = error;
          }
          ctx.fall();
        }).launch();
        async.flushMicrotasks();
        expect(thrown, same(doom));
      });
    });

    test('turns the rest of a group away once a branch dooms the job', () {
      fakeAsync((async) {
        final doom = freshDoom();
        late List<ChildJob<int>> branches;
        Object? error;
        DoomedJob<void>((ctx) async {
          branches = [
            ctx.child((_) async {
              ctx.doom = doom;
              await delay(10);
              return 1;
            }),
            ctx.child((_) async => 2),
            ctx.child((_) async => 3),
          ];
          try {
            await ctx.runAll(branches);
          } on Object catch (e) {
            error = e;
          }
        }).launch();
        async.elapse(const Duration(milliseconds: 50));
        expect(error, same(doom));
        expectTurnedAway(branches[1], doom);
        expectTurnedAway(branches[2], doom);
      });
    });

    test('lets an engine refusing the adoption answer for the rest', () {
      fakeAsync((async) {
        final doom = freshDoom();
        late List<ChildJob<int>> branches;
        Object? error;
        DoomedJob<void>((ctx) async {
          branches = [
            ctx.child((_) async {
              ctx.doom = doom;
              await delay(10);
              return 1;
            }),
            ctx.child((_) async => 2),
            UnadoptableJob((_) async => 3),
          ];
          try {
            await ctx.runAll(branches);
          } on Object catch (e) {
            error = e;
          }
        }).launch();
        async.elapse(const Duration(milliseconds: 50));
        expect(error, isA<ArgumentError>(), reason: 'the answer run gives');
        expectTurnedAway(branches[1], doom);
      });
    });

    test('a group turned away at once starts no branch when a turned-away '
        'branch takes the refusal back', () {
      fakeAsync((async) {
        final doom = freshDoom();
        late List<ChildJob<int>> branches;
        var lastRan = false;
        Object? thrown;
        DoomedJob<void>((ctx) async {
          branches = [
            ctx.child((_) async => 1),
            ctx.child((_) async {
              lastRan = true;
              return 2;
            }),
          ];
          // Foreign code run by the turning away: the domain no longer
          // knows of the cancellation by the time the second branch comes.
          branches[0].whenFinished((_) => ctx.doom = null);
          ctx.doom = doom;
          try {
            ctx.runAll(branches).ignore();
          } on Object catch (error) {
            thrown = error;
          }
          ctx
            ..doom = doom
            ..fall();
        }).launch();
        async.flushMicrotasks();
        expect(thrown, same(doom));
        expect(lastRan, isFalse);
        for (final branch in branches) {
          expectTurnedAway(branch, doom);
        }
      });
    });

    test('a group refused midway turns the rest away when a refused branch '
        'takes the refusal back', () {
      fakeAsync((async) {
        final doom = freshDoom();
        late List<ChildJob<int>> branches;
        Object? error;
        DoomedJob<void>((ctx) async {
          branches = [
            ctx.child((_) async {
              ctx.doom = doom;
              await delay(10);
              return 1;
            }),
            ctx.child((_) async => 2),
            ctx.child((_) async => 3),
          ];
          branches[1].whenFinished((_) => ctx.doom = null);
          try {
            await ctx.runAll(branches);
          } on Object catch (e) {
            error = e;
          }
        }).launch();
        async.elapse(const Duration(milliseconds: 50));
        expect(error, same(doom));
        expectTurnedAway(branches[1], doom);
        expectTurnedAway(branches[2], doom);
      });
    });

    test('is asked again once the rule of the domain has said yes', () {
      fakeAsync((async) {
        final doom = freshDoom();
        var bodyRan = false;
        late ChildJob<int> child;
        Object? thrown;
        DoomedJob<void>((ctx) async {
          child = ctx.child((_) async {
            bodyRan = true;
            return 1;
          });
          // The rule dooms the job and still lets the child in.
          ctx.onRule = () => ctx.doom = doom;
          try {
            ctx.start(child);
          } on Object catch (error) {
            thrown = error;
          }
          ctx.fall();
        }).launch();
        async.flushMicrotasks();
        expect(thrown, same(doom));
        expectTurnedAway(child, doom);
        expect(bodyRan, isFalse);
      });
    });

    test('a body that lets the refusal out ends with that very refusal', () {
      fakeAsync((async) {
        final doom = freshDoom();
        final job = DoomedJob<void>((ctx) async {
          ctx.doom = doom;
          ctx.start(ctx.child((_) async => 1));
        })..launch();
        async.flushMicrotasks();
        expect(job.outcome, same(doom));
      });
    });

    test('a refusal that throws ends the child it was asked for', () {
      fakeAsync((async) {
        late ChildJob<int> child;
        Object? thrown;
        DoomedJob<void>((ctx) async {
          child = ctx.child((_) async => 1);
          ctx.breakNextRead = const RuleBroken();
          try {
            ctx.start(child);
          } on Object catch (error) {
            thrown = error;
          }
        }).launch();
        async.flushMicrotasks();
        expect(thrown, isA<RuleBroken>());
        expect(child.isFinished, isTrue);
        expect(child.outcome, isA<Failed>());
      });
    });

    test('a domain that overrides pendingCancel and not it starts children '
        'as before', () {
      fakeAsync((async) {
        var bodyRan = false;
        var groupReturned = false;
        OldDomainJob<void>((ctx) async {
          ctx.start(ctx.child((_) async => bodyRan = true));
          await ctx.runAll(<ChildJob<int>>[]);
          groupReturned = true;
        }).launch();
        async.flushMicrotasks();
        expect(bodyRan, isTrue);
        expect(groupReturned, isTrue);
      });
    });

    test('a domain that does not override it refuses as before', () {
      fakeAsync((async) {
        final cancelled = freshDoom();
        late ChildJob<int> child;
        Object? thrown;
        late final ProbeJob<void> job;
        job = ProbeJob<void>((ctx) async {
          child = ctx.child((_) async => 1);
          job.cancelBy(cancelled, rejectable: false);
          try {
            ctx.run(child).ignore();
          } on Object catch (error) {
            thrown = error;
          }
        });
        job.launch();
        async.flushMicrotasks();
        expect(thrown, same(cancelled));
        expectTurnedAway(child, cancelled);
      });
    });

    test('a rule that throws a refusal from an earlier start fails its '
        'branch and leaves the rest', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        Cancelled? answer = a;
        Cancelled? saved;
        late ChildJob<void> first;
        late ChildJob<void> tail;
        Object? error;
        bool? tailFinishedAtReturn;
        var retryThrew = false;
        runZonedGuarded(() {
          HookedJob<void>((ctx) async {
            ctx
              ..rule = (child) {
                if (identical(child, first)) throw saved!;
              }
              ..refusal = (readSuper) => readSuper() ?? answer;
            try {
              ctx.start(ctx.child<void>((_) async {}));
            } on Cancelled catch (refusal) {
              saved = refusal;
            }
            answer = null;
            first = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, tail]);
            } on Object catch (e) {
              error = e;
            }
            tailFinishedAtReturn = tail.isFinished;
            try {
              ctx.start(tail);
            } on Object {
              retryThrew = true;
            }
          }).launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(saved, same(a));
        expect(error, same(a));
        expect((first.outcome! as Failed).error, same(a));
        expect(tailFinishedAtReturn, isFalse);
        expect(retryThrew, isFalse);
        expect(zone, isEmpty);
      });
    });

    test('a child the code of a refused branch starts does not hide the '
        'refusal of the branch', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        Cancelled? answer;
        late HookedContext context;
        late ChildJob<void> first;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        late ChildJob<void> extra;
        Object? error;
        Object? nested;
        runZonedGuarded(() {
          final hook = FinishHook((job) {
            if (!identical(job, second) || nested != null) {
              return;
            }
            answer = b;
            try {
              context.start(extra);
            } on Object catch (e) {
              nested = e;
            }
          });
          HookedJob<void>((ctx) async {
            context = ctx
              ..rule = (child) {
                if (identical(child, second)) answer = a;
              }
              ..refusal = (readSuper) => readSuper() ?? answer;
            first = ctx.child((_) async {});
            second = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            extra = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          }, observer: hook).launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, same(a));
        expect(nested, same(b));
        expectTurnedAway(second, a);
        expect(tail.isFinished, isTrue);
        expectTurnedAway(tail, a);
        expect(zone, isEmpty);
      });
    });

    test('a refusal that throws on the read after the rule ends the group '
        'and its branches', () {
      final zone = <Object>[];
      fakeAsync((async) {
        var reads = 0;
        var armed = false;
        late ChildJob<void> first;
        late ChildJob<void> second;
        Object? thrownAtOnce;
        Object? groupError;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx
              ..refusal = (readSuper) {
                if (armed) {
                  throw StateError('read ${++reads}');
                }
                return readSuper();
              }
              ..rule = (child) {
                if (identical(child, second)) armed = true;
              };
            first = ctx.child((_) async {});
            second = ctx.child((_) async {});
            Future<List<void>>? group;
            try {
              group = ctx.runAll([first, second]);
            } on Object catch (e) {
              thrownAtOnce = e;
            }
            armed = false;
            if (group != null) {
              try {
                await group;
              } on Object catch (e) {
                groupError = e;
              }
            }
            await first.done;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(thrownAtOnce, isNull);
        expect(
          groupError,
          isA<StateError>().having((e) => e.message, 'message', 'read 1'),
        );
        expect(
          (second.outcome! as Failed).error,
          isA<StateError>().having((e) => e.message, 'message', 'read 1'),
        );
        expect(first.outcome, isA<Cancelled>());
        expect(root.outcome, isA<Done<void>>());
        expect(reads, 1);
        expect(zone, isEmpty);
      });
    });

    test('an old domain gets the outcome of every branch back as before the '
        'hook', () {
      final zone = <Object>[];
      fakeAsync((async) {
        const legacy = Cancelled('legacy');
        var stopped = false;
        late ChildJob<void> first;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx
              ..legacyPending = (() => stopped ? legacy : null)
              ..rule = (_) {
                if (stopped) throw legacy;
              };
            first = ctx.child((_) async {
              stopped = true;
            });
            second = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(first.outcome, isA<Cancelled>());
        expect(
          (first.outcome! as Cancelled).reason,
          isA<SiblingCancelReason>(),
        );
        expect((second.outcome! as Failed).error, same(legacy));
        expect(tail.outcome, isA<Failed>());
        expect((tail.outcome! as Failed).error, same(legacy));
        expect(error, same(legacy));
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('an old domain whose pendingCancel throws as the group asks leaves '
        'the group with its own error', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final answer = EngineAnswer();
        var armed = false;
        late ChildJob<void> first;
        late ChildJob<void> second;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx
              ..legacyPending = () {
                if (armed) throw StateError('legacy getter');
                return null;
              }
              ..rule = (child) {
                if (identical(child, second)) {
                  armed = true;
                  throw const RuleBroken();
                }
              };
            first = ctx.child((_) async {});
            second = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second]);
            } on Object catch (e) {
              error = e;
            }
            armed = false;
            await first.done;
          }, observer: answer)..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, isA<RuleBroken>());
        expect(first.isFinished, isTrue);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
        expect(answer.answered, [
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'legacy getter',
          ),
        ]);
      });
    });

    test('a handle whose earlier start failed to end is not taken for '
        'refused', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        Cancelled? answer = a;
        final hard = HardToEndJob();
        late ChildJob<void> tail;
        Object? earlyError;
        bool? earlyLeftHardRunning;
        Object? error;
        bool? tailFinishedAtReturn;
        var retryThrew = false;
        runZonedGuarded(() {
          HookedJob<void>((ctx) async {
            ctx.refusal = (readSuper) => readSuper() ?? answer;
            try {
              ctx.start(hard);
            } on Object catch (e) {
              earlyError = e;
            }
            earlyLeftHardRunning = !hard.isFinished;
            answer = null;
            ctx.rule = (child) {
              if (identical(child, hard)) throw a;
            };
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([hard, tail]);
            } on Object catch (e) {
              error = e;
            }
            tailFinishedAtReturn = tail.isFinished;
            try {
              ctx.start(tail);
            } on Object {
              retryThrew = true;
            }
          }).launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(
          earlyError,
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'engine failed to finish',
          ),
        );
        expect(earlyLeftHardRunning, isTrue);
        expect(error, same(a));
        expect((hard.outcome! as Failed).error, same(a));
        expect(tailFinishedAtReturn, isFalse);
        expect(retryThrew, isFalse);
        expect(zone, isEmpty);
      });
    });

    test('a branch refused while its engine fails to end it leaves the '
        'group with the error of the engine and the rest turned away', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        Cancelled? answer;
        final hard = HardToEndJob();
        late ChildJob<void> tail;
        Object? error;
        runZonedGuarded(() {
          HookedJob<void>((ctx) async {
            ctx
              ..rule = (child) {
                if (identical(child, hard)) answer = a;
              }
              ..refusal = (readSuper) => readSuper() ?? answer;
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([hard, tail]);
            } on Object catch (e) {
              error = e;
            }
            answer = null;
          }).launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(
          error,
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'engine failed to finish',
          ),
        );
        expectTurnedAway(tail, a);
        expect(zone, isEmpty);
      });
    });

    test('a cancellation the body throws on its own ends the job with its '
        'own trace even when the domain answers it', () {
      final zone = <Object>[];
      fakeAsync((async) {
        // ignore: prefer_const_constructors
        final a = Cancelled('A');
        var refusalReads = 0;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx.refusal = (_) {
              refusalReads++;
              return a;
            };
            throw a;
          })..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(root.outcome, isA<Cancelled>());
        expect(root.outcome, isNot(same(a)));
        expect((root.outcome! as Cancelled).stackTrace, isNotNull);
        expect(refusalReads, 0);
        expect(zone, isEmpty);
      });
    });

    test('the end of the body does not ask the domain, and whenCancelled '
        'hears the outcome', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        final heard = <Cancelled>[];
        late HookedJob<void> root;
        runZonedGuarded(() {
          root =
              HookedJob<void>((ctx) async {
                  ctx.refusal = (readSuper) => readSuper() ?? a;
                  Cancelled? refused;
                  try {
                    ctx.start(ctx.child<void>((_) async {}));
                  } on Cancelled catch (refusal) {
                    refused = refusal;
                  }
                  // Accepts b on the way and still answers a.
                  ctx.refusal = (_) {
                    ctx.fall(b);
                    return a;
                  };
                  throw refused!;
                })
                ..launch()
                ..whenCancelled(heard.add);
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(heard, [same(a)]);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a job whose pendingCancel throws is not asked when its body '
        'throws', () {
      final zone = <Object>[];
      fakeAsync((async) {
        var reads = 0;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>(
            (ctx) async => throw const Cancelled('own'),
            ownPending: () {
              reads++;
              throw StateError('legacy getter');
            },
          )..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(root.outcome, isA<Cancelled>());
        expect(reads, 0);
        expect(zone, isEmpty);
      });
    });

    test('an empty group turned away gives the job its refusal', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final doom = freshDoom();
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx.refusal = (_) => doom;
            await ctx.runAll(<ChildJob<int>>[]);
          })..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(root.outcome, same(doom));
        expect(zone, isEmpty);
      });
    });

    test('a body that lets out the first of two refusals ends with the '
        'first', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        Cancelled? first;
        Cancelled? second;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            var answer = a;
            ctx.refusal = (_) => answer;
            try {
              ctx.start(ctx.child<void>((_) async {}));
            } on Cancelled catch (refusal) {
              first = refusal;
            }
            answer = b;
            try {
              ctx.start(ctx.child<void>((_) async {}));
            } on Cancelled catch (refusal) {
              second = refusal;
            }
            throw first!;
          })..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(first, same(a));
        expect(second, same(b));
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a cancellation the domain accepts while it answers after the rule '
        'turns the child away', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final b = freshDoom();
        var armed = false;
        var childRan = false;
        late ChildJob<void> child;
        Object? thrown;
        runZonedGuarded(() {
          HookedJob<void>((ctx) async {
            ctx
              ..refusal = (readSuper) {
                if (!armed) {
                  return readSuper();
                }
                armed = false;
                ctx.fall(b);
                return null;
              }
              ..rule = (_) => armed = true;
            child = ctx.child((_) async {
              childRan = true;
            });
            try {
              ctx.start(child);
            } on Object catch (e) {
              thrown = e;
            }
          }).launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(thrown, same(b));
        expect(childRan, isFalse);
        expectTurnedAway(child, b);
        expect(zone, isEmpty);
      });
    });

    test('the second read does not ask a pendingCancel the job '
        'overrides', () {
      final zone = <Object>[];
      fakeAsync((async) {
        var reads = 0;
        late ChildJob<void> child;
        Object? thrown;
        runZonedGuarded(() {
          HookedJob<void>(
            (ctx) async {
              ctx.refusal = (_) => null;
              child = ctx.child((_) async {});
              try {
                ctx.start(child);
              } on Object catch (e) {
                thrown = e;
              }
            },
            ownPending: () {
              reads++;
              throw StateError('legacy getter');
            },
          ).launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(thrown, isNull);
        expect(child.outcome, isA<Done<void>>());
        expect(reads, 0);
        expect(zone, isEmpty);
      });
    });

    test('a refusal the body lets out after the job accepted another '
        'cancellation ends the job with that one', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        final heard = <Cancelled>[];
        Cancelled? caught;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root =
              HookedJob<void>((ctx) async {
                  ctx.refusal = (readSuper) => readSuper() ?? a;
                  try {
                    ctx.start(ctx.child<void>((_) async {}));
                  } on Cancelled catch (refusal) {
                    caught = refusal;
                    ctx.fall(b);
                    rethrow;
                  }
                })
                ..launch()
                ..whenCancelled(heard.add);
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(caught, same(a));
        expect(heard, [same(b)]);
        expect(root.outcome, same(b));
        expect(zone, isEmpty);
      });
    });

    test('a refusal the domain answers after the rule while it accepts '
        'another cancellation turns the child away with the refusal', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        final heard = <Cancelled>[];
        var armed = false;
        late ChildJob<void> child;
        Object? thrown;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root =
              HookedJob<void>((ctx) async {
                  ctx
                    ..refusal = (readSuper) {
                      if (!armed) {
                        return readSuper();
                      }
                      armed = false;
                      ctx.fall(b);
                      return a;
                    }
                    ..rule = (_) => armed = true;
                  child = ctx.child((_) async {});
                  try {
                    ctx.start(child);
                  } on Object catch (e) {
                    thrown = e;
                  }
                })
                ..launch()
                ..whenCancelled(heard.add);
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(thrown, same(a));
        expectTurnedAway(child, a);
        expect(heard, [same(b)]);
        expect(root.outcome, same(b));
        expect(zone, isEmpty);
      });
    });

    test('an old domain whose rules throw two errors for the rest fails the '
        'group with the first', () {
      final zone = <Object>[];
      fakeAsync((async) {
        const legacy = Cancelled('legacy');
        final first = StateError('first');
        final last = StateError('last');
        var stopped = false;
        late ChildJob<void> opener;
        late ChildJob<void> refused;
        late ChildJob<void> failsFirst;
        late ChildJob<void> failsLast;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx
              ..legacyPending = (() => stopped ? legacy : null)
              ..rule = (child) {
                if (!stopped) {
                  return;
                }
                if (identical(child, failsFirst)) {
                  throw first;
                }
                if (identical(child, failsLast)) {
                  throw last;
                }
                throw legacy;
              };
            opener = ctx.child((_) async {
              stopped = true;
            });
            refused = ctx.child((_) async {});
            failsFirst = ctx.child((_) async {});
            failsLast = ctx.child((_) async {});
            try {
              await ctx.runAll([opener, refused, failsFirst, failsLast]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect((refused.outcome! as Failed).error, same(legacy));
        expect((failsFirst.outcome! as Failed).error, same(first));
        expect((failsLast.outcome! as Failed).error, same(last));
        expect(error, same(first));
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('the second pass of a start cut short does not take what cut it for '
        'a refusal the body was given', () {
      final zone = <Object>[];
      fakeAsync((async) {
        // ignore: prefer_const_constructors
        final a = Cancelled('A');
        var armed = false;
        Object? startError;
        late HookedJob<void> victim;
        late HookedJob<void> root;
        runZonedGuarded(() {
          victim = HookedJob<void>(
            (ctx) {
              ctx.refusal = (_) => a;
              try {
                ctx.start(ctx.child<void>((_) async {}));
              } on Cancelled {
                // Given, and the body goes on.
              }
              armed = true;
              throw StateError('after the refusal');
            },
            onReadCancelled: () {
              if (armed) {
                armed = false;
                throw a;
              }
            },
          );
          root = HookedJob<void>((ctx) async {
            try {
              ctx.start(victim);
            } on Object catch (e) {
              startError = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(startError, same(a));
        expect(victim.outcome, isA<Cancelled>());
        expect(victim.outcome, isNot(same(a)));
        expect((victim.outcome! as Cancelled).stackTrace, isNotNull);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a refusal given once the body has ended is not kept', () async {
      final zone = <Object>[];
      late WeakReference<Object> given;
      late HookedJob<void> root;
      fakeAsync((async) {
        final gate = Completer<void>();
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx.refusal = (_) {
              // The body ends on this very stack, before the answer.
              gate.complete();
              async.flushMicrotasks();
              // ignore: prefer_const_constructors
              final refusal = Cancelled('late');
              given = WeakReference(refusal);
              return refusal;
            };
            Timer.run(() {
              try {
                ctx.runAll(<ChildJob<int>>[]).ignore();
              } on Cancelled {
                // Thrown to nobody who keeps it.
              }
            });
            await gate.future;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(seconds: 1));
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
      expect(await collected(given), isTrue);
      expect(root.outcome, isA<Done<void>>());
    });

    test('a start of the refused branch from the code its refusal runs does '
        'not hide the refusal from the group', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var armed = true;
        late HookedContext rootCtx;
        late ChildJob<void> first;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        Object? error;
        Object? nested;
        late HookedJob<void> root;
        Job.debug = (line) {
          if (armed &&
              line.startsWith('cancel') &&
              line.contains('before start')) {
            armed = false;
            try {
              rootCtx.start(second);
            } on Object catch (e) {
              nested = e;
            }
          }
        };
        addTearDown(() => Job.debug = null);
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            rootCtx = ctx
              ..refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            first = ctx.child((_) async {
              refuse = true;
            });
            second = HookedJob<void>((_) async {}, adoptOnce: true);
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, isA<StateError>());
        expect(error, same(a));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a start of the refused branch from the code its refusal runs '
        'gives the body that refusal as a start does', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var armed = true;
        late HookedContext rootCtx;
        late ChildJob<void> first;
        late HookedJob<void> second;
        late ChildJob<void> foreign;
        Object? error;
        Object? nested;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            first = ctx.child((_) async {
              refuse = true;
            });
            // The refusal reads `isRunning` of the branch it turns away while
            // the branch still stands where it was made: code of the domain
            // that the refusal runs.
            second = HookedJob<void>((_) async {})
              ..readRunning = () {
                if (armed && refuse) {
                  armed = false;
                  try {
                    rootCtx.start(second);
                  } on Object catch (e) {
                    nested = e;
                  }
                }
              };
            foreign = ctx.child((_) async {});
            rootCtx = ctx
              ..startHook = (child) {
                if (identical(child, foreign)) {
                  throw ArgumentError('foreign');
                }
                return false;
              }
              ..refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            try {
              await ctx.runAll([first, second, foreign]);
            } on Object catch (e) {
              error = e;
            }
            throw nested! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, same(a));
        expect(error, isA<ArgumentError>());
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a refusal another context gives a branch is not the refusal of '
        'the group', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final hold = Completer<void>();
        late HookedContext inner;
        late ChildJob<void> first;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          HookedJob<void>((ctx) async {
            inner = ctx..refusal = (_) => a;
            await hold.future;
          }).launch();
          root = HookedJob<void>((ctx) async {
            first = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            ctx.startHook = (child) {
              if (!identical(child, first)) {
                return false;
              }
              inner.runAll([first]).ignore();
              return true;
            };
            try {
              await ctx.runAll([first, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, same(a));
        expectTurnedAway(first, a);
        expect(tail.isRunning || tail.isFinished, isFalse);
        expect(root.outcome, isA<Done<void>>());
        hold.complete();
        async.flushMicrotasks();
        expect(zone, isEmpty);
      });
    });

    test('a refusal whose child fails to end is not given to the body', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        late HookedJob<void> child;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx.refusal = (readSuper) => readSuper() ?? a;
            child = HookedJob<void>(
              (_) async {},
              finishError: StateError('finish'),
            );
            try {
              ctx.start(child);
            } on Object catch (e) {
              error = e;
            }
            throw ((child.outcome! as Cancelled).reason as ParentCancelReason)
                .cause!;
          })..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(error, isA<StateError>());
        expectTurnedAway(child, a);
        expect(root.outcome, isA<Cancelled>());
        expect(root.outcome, isNot(same(a)));
        expect(zone, isEmpty);
      });
    });

    test('a group turned away at once that throws another error does not '
        'give the body its refusal', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        late ChildJob<void> own;
        late ChildJob<void> foreign;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            own = ctx.child((_) async {});
            foreign = ctx.child((_) async {});
            ctx
              ..startHook = (child) {
                if (identical(child, foreign)) {
                  throw ArgumentError('foreign');
                }
                return false;
              }
              ..refusal = (readSuper) => readSuper() ?? a;
            try {
              await ctx.runAll([own, foreign]);
            } on Object catch (e) {
              error = e;
            }
            throw ((own.outcome! as Cancelled).reason as ParentCancelReason)
                .cause!;
          })..launch();
        }, (e, _) => zone.add(e));
        async.flushMicrotasks();
        expect(error, isA<ArgumentError>());
        expectTurnedAway(own, a);
        expect(root.outcome, isA<Cancelled>());
        expect(root.outcome, isNot(same(a)));
        expect(zone, isEmpty);
      });
    });

    test('a group refused midway that throws another error does not give '
        'the body its refusal', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        late ChildJob<void> first;
        late ChildJob<void> refused;
        late ChildJob<void> foreign;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            first = ctx.child((_) async {
              refuse = true;
            });
            refused = ctx.child((_) async {});
            foreign = ctx.child((_) async {});
            ctx
              ..startHook = (child) {
                if (identical(child, foreign)) {
                  throw ArgumentError('foreign');
                }
                return false;
              }
              ..refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            try {
              await ctx.runAll([first, refused, foreign]);
            } on Object catch (e) {
              error = e;
            }
            throw ((refused.outcome! as Cancelled).reason as ParentCancelReason)
                .cause!;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, isA<ArgumentError>());
        expectTurnedAway(refused, a);
        expect(root.outcome, isA<Cancelled>());
        expect(root.outcome, isNot(same(a)));
        expect(zone, isEmpty);
      });
    });

    test('an engine whose notifyError throws does not leave a branch at the '
        'barrier', () {
      final zone = <Object>[];
      fakeAsync((async) {
        var stopped = false;
        var returned = false;
        late ChildJob<void> first;
        late ChildJob<void> second;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx
              ..legacyPending = () {
                if (stopped) {
                  throw StateError('legacy getter');
                }
                return null;
              }
              ..rule = (child) {
                if (identical(child, second)) {
                  stopped = true;
                  root.reportError = StateError('report failed');
                  throw StateError('admission');
                }
              };
            first = ctx.child((_) async {});
            second = ctx.child((_) async {});
            try {
              ctx.runAll([first, second]).ignore();
              returned = true;
            } on Object catch (e) {
              error = e;
            }
            await first.done;
          });
          root.launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(returned, isTrue);
        expect(error, isNull);
        expect(
          (first.outcome! as Cancelled).reason,
          isA<SiblingCancelReason>(),
        );
        expect((second.outcome! as Failed).error, isA<StateError>());
        expect(root.outcome, isA<Done<void>>());
        expect(zone, [
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'report failed',
          ),
        ]);
      });
    });

    test('a stack that runs out in the report of the engine throws the group '
        'out of its start', () {
      final zone = <Object>[];
      fakeAsync((async) {
        var stopped = false;
        late ChildJob<void> first;
        late ChildJob<void> second;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx
              ..legacyPending = () {
                if (stopped) {
                  throw StateError('legacy getter');
                }
                return null;
              }
              ..rule = (child) {
                if (identical(child, second)) {
                  stopped = true;
                  root.reportError = const StackOverflowError();
                  throw StateError('admission');
                }
              };
            first = ctx.child((_) async {});
            second = ctx.child((_) async {});
            try {
              ctx.runAll([first, second]).ignore();
            } on Object catch (e) {
              error = e;
            }
          });
          root.launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, isA<StackOverflowError>());
        expect(first.outcome, isA<Cancelled>());
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a refusal the domain gives another child while it answers for a '
        'branch is not the refusal of the branch', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        var refuse = false;
        var nesting = false;
        late HookedContext rootCtx;
        late ChildJob<void> first;
        late ChildJob<void> second;
        late ChildJob<void> other;
        late ChildJob<void> tail;
        Object? error;
        Object? nested;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            other = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            rootCtx = ctx
              ..refusal = (readSuper) {
                if (nesting) {
                  return b;
                }
                if (!refuse) {
                  return readSuper();
                }
                if (nested == null) {
                  nesting = true;
                  try {
                    rootCtx.start(other);
                  } on Object catch (e) {
                    nested = e;
                  } finally {
                    nesting = false;
                  }
                }
                return a;
              };
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
            throw nested! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, same(b));
        expect(error, same(a));
        expectTurnedAway(other, b);
        expectTurnedAway(tail, a);
        expect(root.outcome, same(b));
        expect(zone, isEmpty);
      });
    });

    test('a body that lets out the refusal of a group refused midway ends the '
        'job with it', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        late ChildJob<void> second;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx.refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            await ctx.runAll([first, second]);
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expectTurnedAway(second, a);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a body that lets out a refusal of the rest an old domain started '
        'ends the job with it', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final legacy = freshDoom();
        final a = freshDoom();
        var stopped = false;
        late ChildJob<void> second;
        late ChildJob<void> third;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {});
            second = ctx.child((_) async {});
            third = ctx.child((_) async {});
            ctx
              ..legacyPending = () {
                if (stopped) {
                  return legacy;
                }
                return null;
              }
              ..rule = (child) {
                if (identical(child, second)) {
                  stopped = true;
                  throw legacy;
                }
              }
              ..refusal = (readSuper) => readSuper() ?? (stopped ? a : null);
            await ctx.runAll([first, second, third]);
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expectTurnedAway(third, a);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('another cancellation out of a refused start is not the refusal of '
        'the group, and the rest is turned away by the refusal', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final c = freshDoom();
        var refuse = false;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            ctx.refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = HookedJob<void>((_) async {}, finishError: c);
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, same(c));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a start of another handle the context makes before the start of '
        'a group is a start of its own', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var hooking = false;
        late HookedContext rootCtx;
        late ChildJob<void> second;
        late ChildJob<void> other;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            other = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            rootCtx = ctx
              ..startHook = (child) {
                if (identical(child, second)) {
                  hooking = true;
                  try {
                    rootCtx.start(other);
                  } finally {
                    hooking = false;
                  }
                }
                return false;
              }
              ..refusal = (readSuper) =>
                  hooking ? null : readSuper() ?? (refuse ? a : null);
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
            throw error! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(other.outcome, isA<Done<void>>());
        expect(error, same(a));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a group the code of a refused branch runs that turns its rest away '
        'by another refusal puts back the attempt of the outer group', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        var refuse = false;
        var armed = true;
        var skipOnce = false;
        var nesting = false;
        late HookedContext rootCtx;
        late ChildJob<void> second;
        late ChildJob<void> other;
        late ChildJob<void> more;
        late ChildJob<void> tail;
        Object? error;
        Object? nested;
        late HookedJob<void> root;
        Job.debug = (line) {
          if (armed &&
              line.startsWith('cancel') &&
              line.contains('before start')) {
            armed = false;
            skipOnce = true;
            nesting = true;
            try {
              rootCtx.runAll([other, more]).onError((e, _) {
                nested = e;
                return const <void>[];
              }).ignore();
            } on Object catch (e) {
              nested = e;
            } finally {
              nesting = false;
            }
          }
        };
        addTearDown(() => Job.debug = null);
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            rootCtx = ctx
              ..refusal = (readSuper) {
                if (skipOnce) {
                  skipOnce = false;
                  return null;
                }
                if (nesting) {
                  return b;
                }
                return readSuper() ?? (refuse ? a : null);
              };
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            other = ctx.child((_) async {});
            more = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
            throw error! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, same(b));
        expectTurnedAway(other, b);
        expectTurnedAway(more, b);
        expect(error, same(a));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a handle an old domain lets in after its rule refused a branch is '
        'a branch the group stops and waits for', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final d = freshDoom();
        Cancelled? stopped;
        var ran = false;
        late ChildJob<void> first;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            first = ctx.child((c) async {
              stopped = d;
              await c.abandonable(() => Completer<void>().future);
            });
            second = ctx.child((_) async {});
            tail = ctx.child((c) async {
              ran = true;
              await c.abandonable(() => Completer<void>().future);
            });
            ctx
              ..rule = (child) {
                if (stopped case final s?) {
                  throw s;
                }
              }
              // Confirms the cancellation and, on the way, lifts the
              // condition the rule refuses by.
              ..legacyPending = () {
                final s = stopped;
                stopped = null;
                return s;
              };
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, same(d));
        expect(first.outcome, isA<Cancelled>());
        expect(ran, isTrue);
        expect(tail.outcome, isA<Cancelled>());
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a group the code of a refused branch runs puts back the attempt of '
        'the outer group', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var armed = true;
        var skipOnce = false;
        late HookedContext rootCtx;
        late ChildJob<void> second;
        late ChildJob<void> other;
        late ChildJob<void> tail;
        Object? error;
        Object? nested;
        late HookedJob<void> root;
        Job.debug = (line) {
          if (armed &&
              line.startsWith('cancel') &&
              line.contains('before start')) {
            armed = false;
            skipOnce = true;
            try {
              rootCtx.runAll([other]).ignore();
            } on Object catch (e) {
              nested = e;
            }
          }
        };
        addTearDown(() => Job.debug = null);
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            rootCtx = ctx
              ..refusal = (readSuper) {
                if (skipOnce) {
                  skipOnce = false;
                  return null;
                }
                return readSuper() ?? (refuse ? a : null);
              };
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            other = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, same(a));
        expectTurnedAway(other, a);
        expect(error, same(a));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a group an override of startChild runs while a group turns a branch '
        'away keeps both refusals apart, and a child it starts is its own', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        Cancelled? answer = a;
        var nested = false;
        late ChildJob<void> turned;
        late ChildJob<void> foreign;
        late ChildJob<void> after;
        late ChildJob<void> innerFirst;
        late ChildJob<void> innerSecond;
        late ChildJob<void> independent;
        Object? outerError;
        Object? innerError;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            turned = ctx.child((_) async {});
            foreign = ctx.child((_) async {});
            after = ctx.child((_) async {});
            innerFirst = ctx.child((_) async {});
            innerSecond = ctx.child((_) async {});
            independent = ctx.child((_) async {});
            ctx
              ..refusal = ((_) => answer)
              ..startHook = (child) {
                if (identical(child, foreign)) {
                  throw ArgumentError('foreign');
                }
                if (identical(child, turned) && !nested) {
                  nested = true;
                  answer = b;
                  try {
                    ctx.runAll([innerFirst, innerSecond]).ignore();
                  } on Object catch (e) {
                    innerError = e;
                  }
                  answer = null;
                  ctx.start(independent);
                }
                return false;
              };
            try {
              await ctx.runAll([turned, foreign, after]);
            } on Object catch (e) {
              outerError = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(innerError, same(b));
        expectTurnedAway(innerFirst, b);
        expectTurnedAway(innerSecond, b);
        expect(independent.outcome, isA<Done<void>>());
        expectTurnedAway(turned, a);
        expectTurnedAway(after, a);
        expect(outerError, isA<ArgumentError>());
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    for (final atOnce in [false, true]) {
      test('a start of a handle the group turns away, from the code its '
          'refusal runs, gives the body that refusal as a start does '
          '(${atOnce ? 'at once' : 'midway'})', () {
        final zone = <Object>[];
        fakeAsync((async) {
          final a = freshDoom();
          var refuse = atOnce;
          var armed = true;
          late HookedContext rootCtx;
          late HookedJob<void> turned;
          late ChildJob<void> foreign;
          Object? error;
          Object? nested;
          late HookedJob<void> root;
          runZonedGuarded(() {
            root = HookedJob<void>((ctx) async {
              final first = ctx.child((_) async {
                refuse = true;
              });
              final refused = ctx.child((_) async {});
              // Read by the refusal that turns it away, as in the test above.
              turned = HookedJob<void>((_) async {})
                ..readRunning = () {
                  if (armed && refuse) {
                    armed = false;
                    try {
                      rootCtx.start(turned);
                    } on Object catch (e) {
                      nested = e;
                    }
                  }
                };
              foreign = ctx.child((_) async {});
              rootCtx = ctx
                ..startHook = (child) {
                  if (identical(child, foreign)) {
                    throw ArgumentError('foreign');
                  }
                  return false;
                }
                ..refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
              try {
                await ctx.runAll(
                  atOnce
                      ? <ChildJob<void>>[turned, foreign]
                      : <ChildJob<void>>[first, refused, turned, foreign],
                );
              } on Object catch (e) {
                error = e;
              }
              throw nested! as Cancelled;
            })..launch();
          }, (e, _) => zone.add(e));
          async.elapse(const Duration(days: 1));
          expect(nested, same(a));
          expect(error, isA<ArgumentError>());
          expectTurnedAway(turned, a);
          expect(root.outcome, same(a));
          expect(zone, isEmpty);
        });
      });
    }

    test('a start of the handle of the attempt from the answer of the domain '
        'is a start of its own', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        final b = freshDoom();
        var refuse = false;
        var nesting = false;
        late HookedContext rootCtx;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        Object? error;
        Object? nested;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            rootCtx = ctx
              ..refusal = (readSuper) {
                if (nesting) {
                  return b;
                }
                if (!refuse) {
                  return readSuper();
                }
                if (nested == null) {
                  nesting = true;
                  try {
                    rootCtx.start(second);
                  } on Object catch (e) {
                    nested = e;
                  } finally {
                    nesting = false;
                  }
                }
                return a;
              };
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
            throw nested! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, same(b));
        expect(error, same(a));
        expectTurnedAway(tail, a);
        expect(root.outcome, same(b));
        expect(zone, isEmpty);
      });
    });

    test('a group the code of a refused branch runs and that starts its '
        'branch puts back the refusal of the outer attempt', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var armed = true;
        var nesting = false;
        late HookedContext rootCtx;
        late ChildJob<void> other;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        Job.debug = (line) {
          if (armed &&
              line.startsWith('cancel') &&
              line.contains('before start')) {
            armed = false;
            nesting = true;
            try {
              rootCtx.runAll([other]).ignore();
            } finally {
              nesting = false;
            }
          }
        };
        addTearDown(() => Job.debug = null);
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            rootCtx = ctx
              ..refusal = (readSuper) =>
                  nesting ? null : readSuper() ?? (refuse ? a : null);
            final first = ctx.child((_) async {
              refuse = true;
            });
            final second = ctx.child((_) async {});
            other = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(other.outcome, isA<Done<void>>());
        expect(error, same(a));
        expectTurnedAway(tail, a);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a body that lets out the refusal of a group refused at its only '
        'branch after the rule ends the job with it', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        late ChildJob<void> only;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            only = ctx.child((_) async {});
            ctx
              ..rule = ((_) => refuse = true)
              ..refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            await ctx.runAll([only]);
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expectTurnedAway(only, a);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a refusal of the rest an old domain started that is the very '
        'cancellation of the context is given', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final d = freshDoom();
        var stopped = false;
        late ChildJob<void> third;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {});
            final second = ctx.child((_) async {});
            third = ctx.child((_) async {});
            ctx
              ..legacyPending = (() => stopped ? d : null)
              ..rule = (child) {
                if (identical(child, second)) {
                  stopped = true;
                  throw d;
                }
              }
              ..refusal = (readSuper) => readSuper() ?? (stopped ? d : null);
            await ctx.runAll([first, second, third]);
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expectTurnedAway(third, d);
        expect(root.outcome, same(d));
        expect(zone, isEmpty);
      });
    });

    test('a group the code of a refused branch runs whose first start throws '
        'another error does not take the refusal of the outer attempt', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var armed = true;
        var skipOnce = false;
        late HookedContext rootCtx;
        late ChildJob<void> second;
        late ChildJob<void> tail;
        late ChildJob<void> other;
        late ChildJob<void> more;
        Object? nested;
        Object? error;
        late HookedJob<void> root;
        Job.debug = (line) {
          if (armed &&
              line.startsWith('cancel') &&
              line.contains('before start')) {
            armed = false;
            skipOnce = true;
            try {
              rootCtx.runAll([other, more]).ignore();
            } on Object catch (e) {
              nested = e;
            }
          }
        };
        addTearDown(() => Job.debug = null);
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            other = ctx.child((_) async {});
            more = ctx.child((_) async {});
            rootCtx = ctx
              ..startHook = (child) {
                if (identical(child, other)) {
                  throw ArgumentError('foreign');
                }
                return false;
              }
              // Lets the inner group in: its start, not its call, meets the
              // error.
              ..refusal = (readSuper) {
                if (skipOnce) {
                  skipOnce = false;
                  return null;
                }
                return readSuper() ?? (refuse ? a : null);
              };
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(nested, isA<ArgumentError>());
        expect(more.isRunning || more.isFinished, isFalse);
        expect(error, same(a));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a body that lets out the first of two refusals the rest of an old '
        'domain gets ends the job with the first', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final legacy = freshDoom();
        final refusals = <Cancelled>[];
        var stopped = false;
        late ChildJob<void> third;
        late ChildJob<void> fourth;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {});
            final second = ctx.child((_) async {});
            third = ctx.child((_) async {});
            fourth = ctx.child((_) async {});
            ctx
              ..legacyPending = (() => stopped ? legacy : null)
              ..rule = (child) {
                if (identical(child, second)) {
                  stopped = true;
                  throw legacy;
                }
              }
              // A fresh instance on every read.
              ..refusal = (readSuper) {
                if (readSuper() case final own?) {
                  return own;
                }
                if (!stopped) {
                  return null;
                }
                return (refusals..add(freshDoom())).last;
              };
            await ctx.runAll([first, second, third, fourth]);
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(refusals, hasLength(2));
        expectTurnedAway(third, refusals.first);
        expectTurnedAway(fourth, refusals.last);
        expect(root.outcome, same(refusals.first));
        expect(zone, isEmpty);
      });
    });

    test('a start of the handle of the attempt from the adoption by its engine '
        'is a start of its own', () {
      final zone = <Object>[];
      fakeAsync((async) {
        var refuse = false;
        late SelfStartingJob self;
        late ChildJob<void> tail;
        final refusals = <Cancelled>[];
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {
              refuse = true;
            });
            self = SelfStartingJob()..ctx = ctx;
            tail = ctx.child((_) async {});
            ctx.refusal = (readSuper) {
              if (readSuper() case final own?) {
                return own;
              }
              if (!refuse) {
                return null;
              }
              return (refusals..add(freshDoom())).last;
            };
            try {
              await ctx.runAll(<ChildJob<void>>[first, self, tail]);
            } on Object catch (e) {
              error = e;
            }
            throw self.nested! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(refusals, hasLength(2));
        expect(self.nested, same(refusals.first));
        expect(error, same(refusals.last));
        expectTurnedAway(tail, refusals.last);
        expect(root.outcome, same(refusals.first));
        expect(zone, isEmpty);
      });
    });
    for (final where in ['startChild', 'throwIfUnattended']) {
      test('a start of the handle of the attempt the context makes from its '
          '$where before the start of the group is a start of its own', () {
        final zone = <Object>[];
        fakeAsync((async) {
          final a = freshDoom();
          var refuse = false;
          var armed = true;
          late HookedContext rootCtx;
          late ChildJob<void> second;
          late ChildJob<void> tail;
          Object? nested;
          Object? error;
          late HookedJob<void> root;
          void startAgain() {
            if (!armed) {
              return;
            }
            armed = false;
            refuse = true;
            try {
              rootCtx.start(second);
            } on Object catch (e) {
              nested = e;
            } finally {
              refuse = false;
            }
          }

          runZonedGuarded(() {
            root = HookedJob<void>((ctx) async {
              final first = ctx.child((_) async {});
              second = ctx.child((_) async {});
              tail = ctx.child((_) async {});
              rootCtx = ctx
                ..refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
              if (where == 'startChild') {
                ctx.startHook = (child) {
                  if (identical(child, second)) {
                    startAgain();
                  }
                  return false;
                };
              } else {
                var starts = 0;
                ctx.unattendedHook = (action) {
                  if (action == 'run a child' && ++starts == 2) {
                    startAgain();
                  }
                };
              }
              try {
                await ctx.runAll([first, second, tail]);
              } on Object catch (e) {
                error = e;
              }
              throw nested! as Cancelled;
            })..launch();
          }, (e, _) => zone.add(e));
          async.elapse(const Duration(days: 1));
          expect(nested, same(a));
          expect(error, isA<StateError>());
          expect(tail.outcome, isNull, reason: 'not turned away with $a');
          expect(root.outcome, same(a));
          expect(zone, isEmpty);
        });
      });
    }

    test('a branch the rest of an old domain starts whose engine fails to say '
        'it is over does not leave the first branch at the barrier', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final d = freshDoom();
        var inside = true;
        // Armed by the body of the tail, and only while the group is
        // starting it: the read that throws is one the group makes.
        var armed = false;
        late ChildJob<void> first;
        late ChildJob<void> rejected;
        late HookedJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            first = ctx.child((_) async {});
            rejected = ctx.child((_) async {});
            tail =
                HookedJob<void>((_) async {
                    armed = inside;
                  })
                  ..readFinished = () {
                    if (armed) {
                      armed = false;
                      throw StateError('status unavailable');
                    }
                  };
            ctx
              ..rule = (child) {
                if (identical(child, rejected)) {
                  throw d;
                }
              }
              ..legacyPending = () => d;
            try {
              final Future<void> group;
              try {
                group = ctx.runAll([first, rejected, tail]);
              } finally {
                inside = false;
                armed = false;
              }
              await group;
            } on Object catch (e) {
              error = e;
            }
            await first.done;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, same(d));
        expect(
          (first.outcome! as Cancelled).reason,
          isA<SiblingCancelReason>(),
        );
        expect((tail.outcome! as Cancelled).reason, isA<SiblingCancelReason>());
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a branch whose engine fails to say it runs does not keep the group '
        'from giving the refusal it throws or from stopping the branch', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        late HookedJob<void> first;
        late ChildJob<void> second;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            first = HookedJob<void>((c) async {
              refuse = true;
              await c.abandonable(() => Completer<void>().future);
            });
            second = ctx.child((_) async {})
              ..whenFinished((_) {
                var armed = true;
                first.readRunning = () {
                  if (armed) {
                    armed = false;
                    throw StateError('reading running');
                  }
                };
              });
            ctx.refusal = (readSuper) => readSuper() ?? (refuse ? a : null);
            try {
              await ctx.runAll([first, second]);
            } on Object catch (e) {
              error = e;
            }
            await first.done;
            throw error! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(error, same(a));
        expect(
          (first.outcome! as Cancelled).reason,
          isA<SiblingCancelReason>(),
        );
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a group that the start of a refused branch runs before its own puts '
        'back the attempt of the outer group', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final a = freshDoom();
        var refuse = false;
        var hooking = false;
        late HookedContext rootCtx;
        late ChildJob<void> second;
        late ChildJob<void> other;
        late ChildJob<void> tail;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            final first = ctx.child((_) async {
              refuse = true;
            });
            second = ctx.child((_) async {});
            other = ctx.child((_) async {});
            tail = ctx.child((_) async {});
            rootCtx = ctx
              ..startHook = (child) {
                if (identical(child, second)) {
                  hooking = true;
                  try {
                    rootCtx.runAll([other]).ignore();
                  } finally {
                    hooking = false;
                  }
                }
                return false;
              }
              ..refusal = (readSuper) =>
                  hooking ? null : readSuper() ?? (refuse ? a : null);
            try {
              await ctx.runAll([first, second, tail]);
            } on Object catch (e) {
              error = e;
            }
            throw error! as Cancelled;
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(other.outcome, isA<Done<void>>());
        expect(error, same(a));
        expectTurnedAway(second, a);
        expectTurnedAway(tail, a);
        expect(root.outcome, same(a));
        expect(zone, isEmpty);
      });
    });

    test('a group whose rest an old domain started holds its error until the '
        'branch of the rest has cleaned up', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final d = freshDoom();
        final cleanup = Completer<void>();
        var cleaning = false;
        var returned = false;
        Object? caught;
        late ChildJob<void> rejected;
        late ChildJob<void> tail;
        late HookedJob<void> root;
        runZonedGuarded(() {
          root = HookedJob<void>((ctx) async {
            rejected = ctx.child((_) async {});
            tail = ctx.child((c) async {
              c.onDispose(() {
                cleaning = true;
                return cleanup.future;
              });
              await c.abandonable(() => Completer<void>().future);
            });
            ctx
              ..rule = (child) {
                if (identical(child, rejected)) {
                  throw d;
                }
              }
              ..legacyPending = () => d;
            final Future<void> group;
            try {
              group = ctx.runAll([rejected, tail]);
              returned = true;
            } on Object catch (e) {
              caught = e;
              return;
            }
            try {
              await group;
            } on Object catch (e) {
              caught = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(returned, isTrue);
        expect(cleaning, isTrue);
        expect(caught, isNull, reason: 'held until the cleanup is over');
        expect(tail.outcome, isNull);
        cleanup.complete();
        async.elapse(const Duration(days: 1));
        expect(caught, same(d));
        expect((tail.outcome! as Cancelled).reason, isA<SiblingCancelReason>());
        expect(root.outcome, isA<Done<void>>());
        expect(zone, isEmpty);
      });
    });

    test('a branch of the rest an old domain starts that fails while the rest '
        'is starting stops its siblings at once, as any branch does', () {
      final zone = <Object>[];
      fakeAsync((async) {
        final d = freshDoom();
        final late = StateError('late tail');
        // Made in the zone of the job: an error crosses no boundary of the
        // zones of errors on its way to the branch that waits for it.
        late Completer<void> gate;
        var stoppedDuringLast = false;
        late ChildJob<void> first;
        late ChildJob<void> rejected;
        late HookedJob<void> pending;
        Object? error;
        late HookedJob<void> root;
        runZonedGuarded(() {
          gate = Completer<void>.sync();
          root = HookedJob<void>((ctx) async {
            first = ctx.child((c) async {
              await c.abandonable(() => Completer<void>().future);
            });
            rejected = ctx.child((_) async {});
            pending = HookedJob<void>((_) => gate.future);
            final last = ctx.child((_) async {
              gate.completeError(late);
              stoppedDuringLast = first.isCancelled;
            });
            ctx
              ..rule = (child) {
                if (identical(child, rejected)) {
                  throw d;
                }
              }
              ..legacyPending = () => d;
            try {
              await ctx.runAll([first, rejected, pending, last]);
            } on Object catch (e) {
              error = e;
            }
          })..launch();
        }, (e, _) => zone.add(e));
        async.elapse(const Duration(days: 1));
        expect(stoppedDuringLast, isTrue);
        final reason = (first.outcome! as Cancelled).reason;
        expect((reason as SiblingCancelReason).cause, same(late));
        expect(error, same(d));
        expect(root.outcome, isA<Done<void>>());
        expect(zone, [same(late)]);
      });
    });
  });

  // An engine ends a branch of `runAll` by hand, and its `finished` hook
  // hands the body a late error on the spot, through a `Completer.sync` the
  // body waits on: the body plays out inside `finish`, while the branch still
  // holds its place in the group. The group already has the outcome of the
  // branch; what the body lets out after it changes nothing.
  group('a branch whose body ends inside its finish by hand', () {
    for (final (name, late) in <(String, Object)>[
      ('with a cancellation', const Cancelled('late')),
      ('with a failure', StateError('late')),
    ]) {
      test('leaves the group its values, $name', () {
        final zone = <Object>[];
        late FinishHookJob<String> branch;
        late ProbeJob<String> sibling;
        late Job<List<String>> root;
        runZonedGuarded(() {
          fakeAsync((async) {
            final gate = Completer<void>();
            branch = FinishHookJob<String>((ctx, self) async {
              final wait = Completer<void>.sync();
              self.onFinished = () => wait.completeError(late);
              await wait.future;
              return 'body';
            });
            sibling = ProbeJob<String>((ctx) async {
              await ctx.join(() => gate.future);
              return 'sibling';
            });
            root = Job<List<String>>((ctx) => ctx.runAll([branch, sibling]));
            async.flushMicrotasks();
            branch.end(const Done('hand'));
            gate.complete();
            async.flushMicrotasks();
          });
        }, (error, stackTrace) => zone.add(error));
        expect(branch.outcome, isA<Done<String>>());
        expect(branch.isCancelled, isFalse);
        expect(sibling.outcome, isA<Done<String>>());
        expect(
          root.outcome,
          isA<Done<List<String>>>().having((done) => done.value, 'value', [
            'hand',
            'sibling',
          ]),
        );
        // A failure of the body of a job finished by hand is answered for
        // the usual way: it reaches the zone.
        expect(zone, late is StateError ? [same(late)] : isEmpty);
      });
    }
  });
}
