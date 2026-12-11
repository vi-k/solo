// A call of the API made by a `Solo.debug` callback from a line in the
// middle of another call: the outer call has done what the nested one reads
// before it says the line.
@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:meta/meta.dart';
import 'package:solo/solo.dart';
import 'package:test/test.dart';

import 'support/test_solo.dart';

/// A `Solo` with its operations open, over an `int` state from `0`.
final class _Solo extends Solo<int> with OpenSolo<int> {
  _Solo() : super(0);
}

/// A controller with the lane or the pool [q], over an `int` state from `0`.
final class _Lanes extends SoloLanes<int> {
  _Lanes({required bool pool}) : super(0) {
    q = pool ? this.pool('q', concurrency: 2) : lane('q');
  }

  /// The lane `q`, or the pool `q` of two places.
  late final SoloQueueOwner<int> q;

  /// [externalSetState], open to the tests.
  void setState(int state) => externalSetState(state);
}

/// Queues a job of the key `k` named [name], with an empty body unless
/// [body] is given.
typedef _Enqueue =
    SoloJob<void> Function(
      String name, {
      Policy policy,
      bool cancellable,
      Future<void> Function()? body,
    });

/// A controller of [kind] — `Solo`, `lane` or `pool` — and what queues a job
/// in it.
(SoloController<int>, _Enqueue) _target(String kind) {
  switch (kind) {
    case 'Solo':
      final solo = _Solo();
      return (
        solo,
        (name, {policy = Policy.sequential, cancellable = true, body}) =>
            solo.enqueue<int, void>(
              (ctx) => (body ?? () async {})(),
              key: 'k',
              describe: () => name,
              policy: policy,
              cancellable: cancellable,
            ),
      );
    case 'lane' || 'pool':
      final lanes = _Lanes(pool: kind == 'pool');
      return (
        lanes,
        (name, {policy = Policy.sequential, cancellable = true, body}) =>
            lanes.q.enqueue<int, void>(
              (ctx) => (body ?? () async {})(),
              key: 'k',
              describe: () => name,
              policy: policy,
              cancellable: cancellable,
            ),
      );
  }
  throw ArgumentError.value(kind, 'kind');
}

/// A controller of a kind [_target] makes, and its lane, pool or own queue:
/// what makes a job of the key `k` without queueing it, what queues a job
/// made so, and the queue.
typedef _Owner = ({
  SoloController<int> controller,
  SoloJob<void> Function(
    String name, {
    bool Function(int state)? canStart,
    bool cancellable,
    Future<void> Function()? body,
  })
  make,
  SoloJob<void> Function(SoloJob<void> job, {Policy policy, bool first})
  enqueueJob,
  SoloQueue queue,
  SoloPending? Function() pending,
  SoloJob<Object?>? Function(bool Function(SoloJob<Object?> job) test)
  lastJobWhere,
});

/// The [_Owner] of a controller of [kind].
_Owner _owner(String kind) {
  Future<void> Function(SoloContext<int, int>) run(
    Future<void> Function()? body,
  ) =>
      (ctx) => (body ?? () async {})();
  switch (kind) {
    case 'Solo':
      final solo = _Solo();
      return (
        controller: solo,
        make: (name, {canStart, cancellable = true, body}) =>
            solo.job<int, void>(
              run(body),
              key: 'k',
              describe: () => name,
              canStart: canStart,
              cancellable: cancellable,
            ),
        enqueueJob: solo.enqueueJob,
        queue: solo.queue,
        pending: () => solo.pending,
        lastJobWhere: solo.lastJobWhere,
      );
    case 'lane' || 'pool':
      final lanes = _Lanes(pool: kind == 'pool');
      return (
        controller: lanes,
        make: (name, {canStart, cancellable = true, body}) =>
            lanes.q.job<int, void>(
              run(body),
              key: 'k',
              describe: () => name,
              canStart: canStart,
              cancellable: cancellable,
            ),
        enqueueJob: (job, {policy = Policy.sequential, first = false}) =>
            lanes.q.enqueueJob(job, policy: policy, first: first),
        queue: lanes.q.queue,
        pending: () => lanes.q.pending,
        lastJobWhere: lanes.q.lastJobWhere,
      );
  }
  throw ArgumentError.value(kind, 'kind');
}

/// Runs [body] in [fakeAsync] with [Solo.debug] collecting the lines, unless
/// [body] sets a callback of its own, and returns the lines.
List<String> _lines(void Function(FakeAsync async, List<String> lines) body) {
  final lines = <String>[];
  Solo.debug = lines.add;
  try {
    fakeAsync((async) => body(async, lines));
  } finally {
    Solo.debug = null;
  }
  return lines;
}

/// The outcome of a job that a policy replaced.
final _replaced = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<ReplacedCancelReason>(),
);

/// The outcome of a job that closing cancelled.
final _closed = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<ClosedCancelReason>(),
);

/// The outcome of a job a [Policy.droppable] call dropped as a duplicate.
final _duplicate = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<DuplicateCancelReason>(),
);

/// The outcome of a job its start rules turned down.
final _rejected = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<RulesCancelReason>(),
);

/// The outcome of a job a plain `cancel()` or a removal ended.
final _manual = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<ManualCancelReason>(),
);

/// The outcome of a child its parent's cancellation took down.
final _parent = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<ParentCancelReason>(),
);

/// A controller with the lanes [a] and [b], over an `int` state from `0`.
final class _TwoLanes extends SoloLanes<int> {
  _TwoLanes() : super(0) {
    a = lane('a');
    b = lane('b');
  }

  /// The lane `a`.
  late final SoloQueueOwner<int> a;

  /// The lane `b`.
  late final SoloQueueOwner<int> b;

  /// [externalSetState], open to the tests.
  void setState(int state) => externalSetState(state);
}

/// A controller with the lanes [a], [b] and [c], over an `int` state from
/// `0`.
final class _ThreeLanes extends SoloLanes<int> {
  _ThreeLanes() : super(0) {
    a = lane('a');
    b = lane('b');
    c = lane('c');
  }

  /// The lane `a`.
  late final SoloQueueOwner<int> a;

  /// The lane `b`.
  late final SoloQueueOwner<int> b;

  /// The lane `c`.
  late final SoloQueueOwner<int> c;
}

/// An observer that hears each change as `previous->current#revision`.
final class _Transitions extends SoloObserver {
  /// The changes heard, in the order they were heard.
  final heard = <String>[];

  @override
  void onChange(
    SoloController<Object> solo,
    SoloTransition<Object> transition,
  ) => heard.add(
    '${transition.previous}->${transition.current}#${transition.revision}',
  );
}

/// A controller with the lane or the pool [q] of one place and the lane
/// [other], over an `int` state from `0`.
final class _QAndOther extends SoloLanes<int> {
  _QAndOther({required bool pool}) : super(0) {
    q = pool ? this.pool('q', concurrency: 1) : lane('q');
    other = lane('other');
  }

  /// The lane `q`, or the pool `q` of one place.
  late final SoloQueueOwner<int> q;

  /// The lane `other`.
  late final SoloQueueOwner<int> other;
}

/// A controller of [kind] — `Solo`, `lane` or `pool` of one place — what
/// queues a job in it with a start rule `canStart`, and what schedules the
/// pump: a job queued in the same `Solo`, or in another lane.
(
  SoloJob<void> Function(
    String name,
    Future<void> Function() body, {
    bool Function(int state)? canStart,
  }),
  void Function(),
)
_pumpTarget(String kind) {
  switch (kind) {
    case 'Solo':
      final solo = _Solo();
      return (
        (name, body, {canStart}) => solo.enqueue<int, void>(
          (ctx) => body(),
          describe: () => name,
          canStart: canStart,
        ),
        () => solo.enqueue<int, void>((ctx) async {}, describe: () => 'wake'),
      );
    case 'lane' || 'pool':
      final lanes = _QAndOther(pool: kind == 'pool');
      return (
        (name, body, {canStart}) => lanes.q.enqueue<int, void>(
          (ctx) => body(),
          describe: () => name,
          canStart: canStart,
        ),
        () => lanes.other.enqueue<int, void>(
          (ctx) async {},
          describe: () => 'wake',
        ),
      );
  }
  throw ArgumentError.value(kind, 'kind');
}

/// Whether an [_ArmedKey] throws.
final class _Trap {
  /// Whether the `hashCode` of a key over this trap throws.
  bool armed = false;
}

/// A key whose `hashCode` throws while its [trap] is armed.
@immutable
final class _ArmedKey {
  const _ArmedKey(this.trap);

  /// What says whether `hashCode` throws.
  final _Trap trap;

  @override
  int get hashCode {
    if (trap.armed) throw StateError('armed');
    return 1;
  }

  @override
  bool operator ==(Object other) => identical(this, other);
}

/// A controller with the pool [p] of two places and, after it, the lane
/// [other], over an `int` state from `0`.
final class _PoolThenLane extends SoloLanes<int> {
  _PoolThenLane() : super(0) {
    p = pool('p', concurrency: 2);
    other = lane('other');
  }

  /// The pool `p`, stepped first in a pass.
  late final SoloQueueOwner<int> p;

  /// The lane `other`.
  late final SoloQueueOwner<int> other;
}

/// The line of `Job(reload)` writing over a write of the lane `b`.
const _overB =
    'Job(reload) emit over a write of lane b made after Job(reload) last '
    'read the state: read ctx.state after the wait, or this write undoes the '
    'work of b';

/// A chain of [depth] children below [ctx], the last of which waits for
/// [gate]: deep enough that a cascade down it overflows the stack. Each
/// level starts its child on a microtask of its own: a child [JobContext.run]
/// starts at once, and a chain of them built in one go overflows first.
Future<void> _deep(JobContext ctx, int depth, Future<void> gate) async {
  if (depth == 0) return gate;
  await Future<void>.value();
  await ctx.run(ctx.child<void>((ctx) => _deep(ctx, depth - 1, gate)));
}

/// The reason of the cancellation at the top of the cascade that ended
/// [job]: the first one down the causes that is not a parent's.
CancelReason? _topReason(SoloJob<Object?> job) {
  var reason = (job.outcome! as Cancelled).reason;
  while (reason is ParentCancelReason) {
    final cause = reason.cause;
    if (cause == null) return reason;
    reason = cause.reason;
  }
  return reason;
}

/// A future that completes [ms] milliseconds from now.
Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

/// The cancellation of the parent that turned [job] away, or whose cascade
/// ended it.
Cancelled? _causeOf(SoloJob<Object?> job) =>
    ((job.outcome! as Cancelled).reason as ParentCancelReason).cause;

/// Whether [job] was turned away before its body began.
bool _notStarted(SoloJob<Object?> job) => !(job.outcome! as Cancelled).started;

/// The kinds [_target] makes.
const _kinds = ['Solo', 'lane', 'pool'];

/// The reason a test's own `cancelAll` gives.
final class _AllReason extends CancelReason {
  const _AllReason();

  @override
  String get name => 'all';
}

/// A cancellation for [_AllReason].
final _all = isA<Cancelled>().having(
  (cancelled) => cancelled.reason,
  'reason',
  isA<_AllReason>(),
);

/// The jobs a drain or a full pool has still to run, as [pending] lists
/// them.
List<Job<Object?>> _waiting(SoloPending? pending) => switch (pending) {
  SoloPendingQueue(:final jobs) => jobs,
  SoloPendingLanes(:final lanes) => [
    for (final lane in lanes) ..._waiting(lane.pending),
  ],
  _ => const [],
};

/// Every job [pending] names as queued: behind a running job, in a drain or
/// waiting for a place.
List<Job<Object?>> _jobsOf(SoloPending? pending) => switch (pending) {
  SoloPendingJob(:final queued) => queued,
  SoloPendingLanes(:final lanes) => [
    for (final lane in lanes) ..._jobsOf(lane.pending),
  ],
  _ => _waiting(pending),
};

/// A key equal to any other of the same [name], which calls the last of
/// its [hooks] and lets go of it each time its hash is asked.
@immutable
final class _HookKey {
  _HookKey(this.name);

  final String name;

  final hooks = <void Function()>[];

  @override
  int get hashCode {
    if (hooks.isNotEmpty) hooks.removeLast()();
    return name.hashCode;
  }

  @override
  bool operator ==(Object other) => other is _HookKey && other.name == name;
}

/// A controller of a kind [_target] makes, with what queues a job of its
/// own body, key, keep rule and policy in its lane, pool or own queue.
typedef _Raw = ({
  SoloController<int> controller,
  SoloJob<void> Function(
    Future<void> Function(SoloContext<int, int> ctx) body, {
    required Object key,
    bool Function(int state)? keepWhile,
    Policy policy,
    bool cancellable,
    String Function()? describe,
    Duration? timeout,
  })
  enqueue,
  SoloJob<void> Function(
    Future<void> Function(SoloContext<int, int> ctx) body, {
    required Object key,
    bool cancellable,
    bool Function(int state)? canStart,
  })
  job,
  SoloQueue queue,
  SoloJob<Object?>? Function(bool Function(SoloJob<Object?> job) test)
  lastJobWhere,
  SoloPending? Function() pending,
  void Function(int state) setState,
  SoloAccumulator<int, void> Function(
    void Function(List<int> events) handle, {
    required Object key,
    AccumulationTiming? timing,
    AccumulationPolicy policy,
  })
  collect,
});

/// The interval of a throttle that does not start at once, as the tests of
/// an accumulator give it.
final _throttle = AccumulationTiming.throttle(
  const Duration(milliseconds: 100),
  startAtOnce: false,
);

/// The [_Raw] of a controller of [kind].
_Raw _raw(String kind) {
  switch (kind) {
    case 'Solo':
      final solo = _Solo();
      return (
        controller: solo,
        enqueue:
            (
              body, {
              required key,
              keepWhile,
              policy = Policy.sequential,
              cancellable = true,
              describe,
              timeout,
            }) => solo.enqueue<int, void>(
              body,
              key: key,
              keepWhile: keepWhile,
              policy: policy,
              cancellable: cancellable,
              describe: describe,
              timeout: timeout,
            ),
        job: (body, {required key, cancellable = true, canStart}) =>
            solo.job<int, void>(
              body,
              key: key,
              cancellable: cancellable,
              canStart: canStart,
            ),
        queue: solo.queue,
        lastJobWhere: solo.lastJobWhere,
        pending: () => solo.pending,
        setState: solo.externalSetState,
        collect:
            (
              handle, {
              required key,
              timing,
              policy = AccumulationPolicy.join,
            }) => solo.collect<int, int, void>(
              (ctx, events) async => handle(events),
              key: key,
              policy: policy,
              timing: timing,
            ),
      );
    case 'lane' || 'pool':
      final lanes = _Lanes(pool: kind == 'pool');
      return (
        controller: lanes,
        enqueue:
            (
              body, {
              required key,
              keepWhile,
              policy = Policy.sequential,
              cancellable = true,
              describe,
              timeout,
            }) => lanes.q.enqueue<int, void>(
              body,
              key: key,
              keepWhile: keepWhile,
              policy: policy,
              cancellable: cancellable,
              describe: describe,
              timeout: timeout,
            ),
        job: (body, {required key, cancellable = true, canStart}) =>
            lanes.q.job<int, void>(
              body,
              key: key,
              cancellable: cancellable,
              canStart: canStart,
            ),
        queue: lanes.q.queue,
        lastJobWhere: lanes.q.lastJobWhere,
        pending: () => lanes.q.pending,
        setState: lanes.setState,
        collect:
            (
              handle, {
              required key,
              timing,
              policy = AccumulationPolicy.join,
            }) => lanes.q.collect<int, int, void>(
              (ctx, events) async => handle(events),
              key: key,
              policy: policy,
              timing: timing,
            ),
      );
  }
  throw ArgumentError.value(kind, 'kind');
}

/// A [_Solo] whose `enqueueJob` lets [elapsed] pass before it returns.
final class _SlowSolo extends _Solo {
  _SlowSolo(this.async, this.elapsed);

  final FakeAsync async;

  final Duration elapsed;

  @override
  SoloJob<T> enqueueJob<T>(
    Job<T> job, {
    bool first = false,
    Policy policy = Policy.sequential,
  }) {
    final taken = super.enqueueJob(job, first: first, policy: policy);
    async.elapse(elapsed);
    return taken;
  }
}

void main() {
  tearDown(() => Solo.debug = null);

  group('keepLatest from the enqueue line', () {
    for (final kind in _kinds) {
      for (final policy in [Policy.keepLatest, Policy.restart]) {
        test('a $policy queued from the enqueue line of a $policy of its key '
            'stays in a $kind', () {
          fakeAsync((async) {
            final (_, enqueue) = _target(kind);
            var nested = false;
            late SoloJob<void> inner;
            Solo.debug = (line) {
              if (nested ||
                  !line.contains('enqueue') ||
                  !line.contains('outer')) {
                return;
              }
              nested = true;
              inner = enqueue('inner', policy: policy);
            };
            final old = enqueue('old');
            final outer = enqueue('outer', policy: policy);
            Solo.debug = null;
            expect(old.outcome, _replaced);
            expect(outer.outcome, _replaced);
            expect(inner.isFinished, isFalse);
            async.flushMicrotasks();
            expect(inner.outcome, isA<Done<void>>());
          });
        });

        test('a $policy queued from the enqueue line of a $policy of its key '
            'does not take a not cancellable $policy of its key out in a '
            '$kind', () {
          fakeAsync((async) {
            final (_, enqueue) = _target(kind);
            var nested = false;
            late SoloJob<void> inner;
            Solo.debug = (line) {
              if (nested ||
                  !line.contains('enqueue') ||
                  !line.contains('outer')) {
                return;
              }
              nested = true;
              inner = enqueue('inner', policy: policy);
            };
            final old = enqueue('old');
            final outer = enqueue('outer', policy: policy, cancellable: false);
            Solo.debug = null;
            expect(old.outcome, _replaced);
            expect(outer.isFinished, isFalse);
            expect(inner.isFinished, isFalse);
            async.flushMicrotasks();
            expect(outer.outcome, isA<Done<void>>());
            expect(inner.outcome, isA<Done<void>>());
          });
        });

        test('a sequential job queued from the enqueue line of a $policy of '
            'its key stays in a $kind', () {
          fakeAsync((async) {
            final (_, enqueue) = _target(kind);
            var nested = false;
            late SoloJob<void> inner;
            Solo.debug = (line) {
              if (nested ||
                  !line.contains('enqueue') ||
                  !line.contains('outer')) {
                return;
              }
              nested = true;
              inner = enqueue('inner');
            };
            final old = enqueue('old');
            final outer = enqueue('outer', policy: policy);
            Solo.debug = null;
            expect(old.outcome, _replaced);
            expect(outer.isFinished, isFalse);
            expect(inner.isFinished, isFalse);
            async.flushMicrotasks();
            expect(outer.outcome, isA<Done<void>>());
            expect(inner.outcome, isA<Done<void>>());
          });
        });

        test('a $policy its enqueue line cancels still replaces the older '
            'job of its key in a $kind', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final old = owner.enqueueJob(owner.make('old'));
            final outer = owner.make('outer');
            var nested = false;
            Solo.debug = (line) {
              if (nested ||
                  !line.contains('enqueue') ||
                  !line.contains('outer')) {
                return;
              }
              nested = true;
              outer.cancel().ignore();
            };
            owner.enqueueJob(outer, policy: policy);
            Solo.debug = null;
            async.flushMicrotasks();
            expect(outer.outcome, _manual);
            expect(old.outcome, _replaced);
          });
        });
      }
    }
  });

  group('close from the drain lines', () {
    for (final kind in _kinds) {
      test('a cancelling close from the line close: draining cancels the work '
          'of a $kind', () {
        late SoloJob<void> a;
        late SoloJob<void> b;
        final lines = _lines((async, lines) {
          final (controller, enqueue) = _target(kind);
          final gate = Completer<void>();
          a = enqueue('a', body: () => gate.future);
          b = enqueue('b');
          async.flushMicrotasks();
          var nested = false;
          Solo.debug = (line) {
            lines.add(line);
            if (nested || line != 'close: draining') return;
            nested = true;
            controller.close().ignore();
          };
          controller.close(mode: SoloCloseMode.drain).ignore();
          expect(controller.isDraining, isFalse);
          gate.complete();
          async.flushTimers();
        });
        expect(a.outcome, _closed);
        expect(b.outcome, _closed);
        expect(lines.where((l) => l.startsWith('close')), [
          'close: draining',
          'close: the drain gives way',
          'closed',
        ]);
      });

      test('a cancelling close from the line the drain gives way says it once '
          'in a $kind', () {
        late SoloJob<void> a;
        late SoloJob<void> b;
        final lines = _lines((async, lines) {
          final (controller, enqueue) = _target(kind);
          final gate = Completer<void>();
          a = enqueue('a', body: () => gate.future);
          b = enqueue('b');
          async.flushMicrotasks();
          var nested = false;
          Solo.debug = (line) {
            lines.add(line);
            if (nested || line != 'close: the drain gives way') return;
            nested = true;
            controller.close().ignore();
          };
          controller.close(mode: SoloCloseMode.drain).ignore();
          controller.close().ignore();
          gate.complete();
          async.flushTimers();
        });
        expect(a.outcome, _closed);
        expect(b.outcome, _closed);
        expect(lines.where((l) => l.startsWith('close')), [
          'close: draining',
          'close: the drain gives way',
          'closed',
        ]);
      });
    }
  });

  group('state from the state line', () {
    test('a state set from the state line of another change is heard '
        'first', () {
      final controller = _Solo();
      final heard = <String>[];
      _lines((async, lines) {
        controller.addChangeListener((p, c) => heard.add('$p->$c'));
        var nested = false;
        Solo.debug = (line) {
          lines.add(line);
          if (nested || line != 'state: 1') return;
          nested = true;
          controller.externalSetState(2);
        };
        controller.externalSetState(1);
      });
      expect(heard, ['0->2', '2->1']);
      expect(controller.currentState, 1);
    });

    test('a state set from the state line of another change takes the '
        'earlier revision', () {
      final controller = _Solo();
      final transitions = _Transitions();
      Solo.observer = transitions;
      try {
        _lines((async, lines) {
          var nested = false;
          Solo.debug = (line) {
            lines.add(line);
            if (nested || line != 'state: 1') return;
            nested = true;
            controller.externalSetState(2);
          };
          controller.externalSetState(1);
        });
      } finally {
        Solo.observer = null;
      }
      expect(transitions.heard, ['0->2#1', '2->1#2']);
    });

    test('a state set from the line of a state a job emitted is heard '
        'first', () {
      final controller = _Solo();
      final heard = <String>[];
      _lines((async, lines) {
        controller.addChangeListener((p, c) => heard.add('$p->$c'));
        var nested = false;
        Solo.debug = (line) {
          lines.add(line);
          if (nested || line != 'state: 1') return;
          nested = true;
          controller.externalSetState(2);
        };
        controller.enqueue<int, void>((ctx) async => ctx.emit(1));
        async.flushMicrotasks();
      });
      expect(heard, ['0->2', '2->1']);
      expect(controller.currentState, 1);
    });
    for (final kind in ['ifFailed', 'ifCancelled']) {
      test('an $kind correction whose right the state line took does not '
          'write', () {
        final controller = _Solo();
        final heard = <String>[];
        final errors = <Object>[];
        late SoloJob<void> job;
        _lines((async, lines) {
          // A failure no correction answered is reported, as the rules
          // say; collected here and asserted outside the zone.
          runZonedGuarded(() {
            controller.addChangeListener((p, c) => heard.add('$p->$c'));
            var nested = false;
            Solo.debug = (line) {
              lines.add(line);
              if (nested || line != 'state: 1') return;
              nested = true;
              controller.externalSetState(2);
            };
            final gate = Completer<void>();
            job = controller.enqueue<int, void>(
              (ctx) async {
                await gate.future;
                if (kind == 'ifFailed') throw StateError('failed');
              },
              keepWhile: (state) => state != 2,
              ifFailed: (state, error, stackTrace) => 1,
              ifCancelled: (state, cancelled) => 1,
            );
            async.flushMicrotasks();
            if (kind == 'ifCancelled') job.cancel();
            gate.complete();
            async.flushMicrotasks();
          }, (error, stackTrace) => errors.add(error));
        });
        expect(heard, ['0->2']);
        expect(controller.currentState, 2);
        expect(
          job.outcome,
          kind == 'ifFailed' ? isA<Failed>() : isA<Cancelled>(),
        );
        expect(errors, hasLength(kind == 'ifFailed' ? 1 : 0));
      });
    }
    for (final line in ['externalSetState: 1', 'state: 1']) {
      test('a state set after the line "$line" finished closing is '
          'refused', () {
        final controller = _Solo();
        final heard = <String>[];
        Object? error;
        final lines = _lines((async, lines) {
          controller.addChangeListener((p, c) => heard.add('$p->$c'));
          var nested = false;
          Solo.debug = (said) {
            lines.add(said);
            if (nested || said != line) return;
            nested = true;
            // Only a flush inside the callback lets the close finish here.
            unawaited(controller.close());
            async.flushMicrotasks();
          };
          try {
            controller.externalSetState(1);
          } on Object catch (e) {
            error = e;
          }
        });
        expect(error, isA<StateError>());
        expect(controller.isFinished, isTrue);
        expect(controller.currentState, 0);
        expect(heard, isEmpty);
        // A write refused before the state line does not say it.
        if (line != 'state: 1') expect(lines, isNot(contains('state: 1')));
      });
    }
    test('a state set once closing has finished says no line', () {
      final controller = _Solo();
      final lines = _lines((async, lines) {
        unawaited(controller.close());
        async.flushMicrotasks();
        lines.clear();
        expect(() => controller.externalSetState(1), throwsStateError);
      });
      expect(lines, isEmpty);
    });
    test('an emit over a write of another lane made from its state line '
        'says so', () {
      final lines = _lines((async, lines) {
        final controller = _TwoLanes();
        final gate = Completer<void>();
        // Synchronous, so the callback of the line wakes the job of the
        // other lane without a flush.
        final woken = Completer<void>.sync();
        controller.a.enqueue<int, void>(key: 'reload', (ctx) async {
          final saved = ctx.state;
          await ctx.join(() => gate.future);
          ctx.emit(saved + 1);
        });
        controller.b.enqueue<int, void>(key: 'like', (ctx) async {
          await woken.future;
          ctx.emit(ctx.state + 10);
        });
        async.flushMicrotasks();
        Solo.debug = (line) {
          lines.add(line);
          if (line == 'state: 1' && !woken.isCompleted) woken.complete();
        };
        gate.complete();
        async.flushMicrotasks();
        expect(controller.currentState, 1);
      });
      expect(
        [
          for (final line in lines)
            if (line.contains(' emit') || line.startsWith('state:')) line,
        ],
        [
          'Job(reload) emit: 1',
          'state: 1',
          'Job(like) emit: 10',
          'state: 10',
          _overB,
        ],
      );
    });
    test('an emit told of a write before its state line is told once, '
        'whatever the line writes', () {
      late _TwoLanes controller;
      final lines = _lines((async, lines) {
        controller = _TwoLanes();
        final gate = Completer<void>();
        controller.a.enqueue<int, void>(key: 'reload', (ctx) async {
          final saved = ctx.state;
          await ctx.join(() => gate.future);
          ctx.emit(saved + 1);
        });
        async.flushMicrotasks();
        controller.b.enqueue<int, void>(
          key: 'like',
          (ctx) async => ctx.emit(ctx.state + 10),
        );
        async.flushMicrotasks();
        var nested = false;
        Solo.debug = (line) {
          lines.add(line);
          if (nested || line != 'state: 1') return;
          nested = true;
          controller.setState(5);
        };
        gate.complete();
        async.flushMicrotasks();
      });
      expect(controller.currentState, 1);
      expect(
        [
          for (final line in lines)
            if (line.contains('emit over')) line,
        ],
        [_overB],
      );
    });
    test('an emit over writes made from the lines of its own warnings says '
        'each', () {
      final lines = _lines((async, lines) {
        final controller = _ThreeLanes();
        final gate = Completer<void>();
        // Synchronous, so a callback wakes the job it completes at once.
        final first = Completer<void>.sync();
        final second = Completer<void>.sync();
        controller.a.enqueue<int, void>(key: 'reload', (ctx) async {
          final saved = ctx.state;
          await ctx.join(() => gate.future);
          ctx.emit(saved + 1);
        });
        controller.b.enqueue<int, void>(
          key: 'like',
          (ctx) async => ctx.emit(ctx.state + 10),
        );
        async.flushMicrotasks();
        controller.c.enqueue<int, void>(key: 'late', (ctx) async {
          await first.future;
          ctx.emit(ctx.state + 10);
        });
        controller.b.enqueue<int, void>(key: 'later', (ctx) async {
          await second.future;
          ctx.emit(ctx.state + 10);
        });
        async.flushMicrotasks();
        Solo.debug = (line) {
          lines.add(line);
          if (!line.startsWith('Job(reload) emit over')) return;
          if (!first.isCompleted) {
            first.complete();
          } else if (!second.isCompleted) {
            second.complete();
          }
        };
        gate.complete();
        async.flushMicrotasks();
        expect(controller.currentState, 1);
      });
      expect(
        [
          for (final line in lines)
            if (line.startsWith('Job(reload) emit over'))
              line.split(' made')[0],
        ],
        [
          'Job(reload) emit over a write of lane b',
          'Job(reload) emit over a write of lane c',
          'Job(reload) emit over a write of lane b',
        ],
      );
    });
    test('an emit whose state line makes the job read again says nothing '
        'of what it read', () {
      final lines = _lines((async, lines) {
        final controller = _TwoLanes();
        final gate = Completer<void>();
        final woken = Completer<void>.sync();
        late void Function(int) emitAgain;
        controller.a.enqueue<int, void>(key: 'reload', (ctx) async {
          final saved = ctx.state;
          emitAgain = ctx.emit;
          await ctx.join(() => gate.future);
          ctx.emit(saved + 1);
        });
        controller.b.enqueue<int, void>(key: 'like', (ctx) async {
          await woken.future;
          ctx.emit(ctx.state + 10);
        });
        async.flushMicrotasks();
        // A write before the emit, so the revision it starts from is not 0.
        controller.setState(5);
        var nested = false;
        Solo.debug = (line) {
          lines.add(line);
          if (nested || line != 'state: 1') return;
          nested = true;
          woken.complete();
          // The emit written over `b` says so and leaves the job having read
          // the state: the outer one has nothing left to say.
          emitAgain(3);
        };
        gate.complete();
        async.flushMicrotasks();
        expect(controller.currentState, 1);
      });
      expect(
        [
          for (final line in lines)
            if (line.contains('emit over')) line,
        ],
        [_overB],
      );
    });
    test('a correction over a write made from its state line says nothing '
        'of it', () {
      final lines = _lines((async, lines) {
        final controller = _TwoLanes();
        final gate = Completer<void>();
        final woken = Completer<void>.sync();
        final job = controller.a.enqueue<int, void>(key: 'reload', (ctx) async {
          // Read, so the job has a revision to be told about.
          ctx.state;
          await ctx.join(() => gate.future);
        }, ifCancelled: (state, cancelled) => 1);
        controller.b.enqueue<int, void>(key: 'like', (ctx) async {
          await woken.future;
          ctx.emit(ctx.state + 10);
        });
        async.flushMicrotasks();
        Solo.debug = (line) {
          lines.add(line);
          if (line == 'state: 1' && !woken.isCompleted) woken.complete();
        };
        job.cancel();
        gate.complete();
        async.flushMicrotasks();
        expect(controller.currentState, 1);
      });
      expect(lines, contains('state: 10'));
      expect([
        for (final line in lines)
          if (line.contains('emit over')) line,
      ], isEmpty);
    });
    test('an emit over a write of another root of its pool made from its '
        'state line says so', () {
      final lines = _lines((async, lines) {
        final controller = _Lanes(pool: true);
        final gate = Completer<void>();
        final woken = Completer<void>.sync();
        controller.q.enqueue<int, void>(key: 'A', (ctx) async {
          final saved = ctx.state;
          await ctx.join(() => gate.future);
          ctx.emit(saved + 1);
        });
        controller.q.enqueue<int, void>(key: 'B', (ctx) async {
          await woken.future;
          ctx.emit(ctx.state + 10);
        });
        async.flushMicrotasks();
        Solo.debug = (line) {
          lines.add(line);
          if (line == 'state: 1' && !woken.isCompleted) woken.complete();
        };
        gate.complete();
        async.flushMicrotasks();
        expect(controller.currentState, 1);
      });
      expect(
        [
          for (final line in lines)
            if (line.contains('emit over')) line.split(' made')[0],
        ],
        ['Job(A) emit over a write of another job of pool q'],
      );
    });
  });
  group('cancel from the lines that end a job', () {
    for (final kind in _kinds) {
      test('a cancel from the line of a job a closed $kind drops keeps the '
          'closed reason', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          owner.controller.close().ignore();
          final mine = owner.make('mine');
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.contains('k: mine): closed')) return;
            nested = true;
            mine.cancel().ignore();
          };
          owner.enqueueJob(mine);
          Solo.debug = null;
          expect(nested, isTrue);
          expect(mine.outcome, _closed);
        });
      });

      test('a cancel from the duplicate line of a droppable job in a $kind '
          'keeps the duplicate reason', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          final running = owner.enqueueJob(
            owner.make('running', body: () => gate.future),
            policy: Policy.droppable,
          );
          async.flushMicrotasks();
          final mine = owner.make('mine');
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.contains('duplicate of')) return;
            nested = true;
            mine.cancel().ignore();
          };
          final taken = owner.enqueueJob(mine, policy: Policy.droppable);
          Solo.debug = null;
          expect(nested, isTrue);
          expect(taken, same(running));
          expect(mine.outcome, _duplicate);
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a cancel from the remove line of a job keepLatest replaces in a '
          '$kind keeps the replaced reason', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          owner.enqueueJob(owner.make('running', body: () => gate.future));
          async.flushMicrotasks();
          final old = owner.enqueueJob(owner.make('old'));
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.contains('remove Job(k: old)')) return;
            nested = true;
            old.cancel().ignore();
          };
          owner.enqueueJob(owner.make('new'), policy: Policy.keepLatest);
          Solo.debug = null;
          expect(nested, isTrue);
          expect(old.outcome, _replaced);
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a cancel from the drop line of a job its rules turned down in a '
          '$kind keeps the rules reason', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final mine = owner.make('mine', canStart: (state) => false);
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.contains('drop Job(k: mine)')) return;
            nested = true;
            mine.cancel().ignore();
          };
          owner.enqueueJob(mine);
          async.flushMicrotasks();
          Solo.debug = null;
          expect(nested, isTrue);
          expect(mine.outcome, _rejected);
        });
      });

      test('a cancel from the line of a rule that threw in a $kind keeps the '
          'failure', () {
        final errors = <Object>[];
        late SoloJob<void> mine;
        var nested = false;
        fakeAsync((async) {
          // The failure of the rule is reported, as the rules say;
          // collected here and asserted outside the zone.
          runZonedGuarded(() {
            final owner = _owner(kind);
            mine = owner.make(
              'mine',
              canStart: (state) => throw StateError('rule'),
            );
            Solo.debug = (line) {
              if (nested || !line.contains('rule of Job(k: mine) threw')) {
                return;
              }
              nested = true;
              mine.cancel().ignore();
            };
            owner.enqueueJob(mine);
            async.flushMicrotasks();
            Solo.debug = null;
          }, (error, stackTrace) => errors.add(error));
        });
        expect(nested, isTrue);
        expect(mine.outcome, isA<Failed>());
        expect(errors, hasLength(1));
      });
    }
  });

  group('close from the lines that drop a job', () {
    for (final kind in _kinds) {
      for (final rule in ['turned down', 'threw']) {
        test('a cancelling close from the line of a job whose rule $rule '
            'keeps its end in a $kind', () {
          final errors = <Object>[];
          late SoloJob<void> mine;
          late SoloJob<void> behind;
          var nested = false;
          fakeAsync((async) {
            // The failure of the rule is reported, as the rules say;
            // collected here and asserted outside the zone.
            runZonedGuarded(() {
              final owner = _owner(kind);
              mine = owner.enqueueJob(
                owner.make(
                  'mine',
                  canStart: (state) =>
                      rule == 'threw' ? throw StateError('rule') : false,
                ),
              );
              behind = owner.enqueueJob(owner.make('behind'));
              Solo.debug = (line) {
                if (nested ||
                    !(line.contains('drop Job(k: mine)') ||
                        line.contains('rule of Job(k: mine) threw'))) {
                  return;
                }
                nested = true;
                owner.controller.close().ignore();
              };
              async.flushMicrotasks();
              Solo.debug = null;
            }, (error, stackTrace) => errors.add(error));
          });
          expect(nested, isTrue);
          expect(mine.outcome, rule == 'threw' ? isA<Failed>() : _rejected);
          expect(behind.outcome, _closed);
          expect(errors, hasLength(rule == 'threw' ? 1 : 0));
        });
      }

      test('a cancelling close from the drop line of a job completes after '
          'the job ends, with the microtasks run there, in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final mine = owner.enqueueJob(
            owner.make('mine', canStart: (state) => false),
          );
          bool? endedFirst;
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.contains('drop Job(k: mine)')) return;
            nested = true;
            owner.controller.close().then((_) => endedFirst = mine.isFinished);
            async.flushMicrotasks();
          };
          async.flushMicrotasks();
          Solo.debug = null;
          async.flushMicrotasks();
          expect(nested, isTrue);
          expect(mine.outcome, _rejected);
          expect(endedFirst, isTrue);
        });
      });
    }
  });

  group('droppable from the lines that drop a job', () {
    for (final kind in _kinds) {
      for (final rule in ['turned down', 'threw']) {
        test('a droppable call from the line of a job whose rule $rule queues '
            'its own job in a $kind', () {
          final errors = <Object>[];
          late SoloJob<void> first;
          SoloJob<void>? retry;
          var ran = false;
          fakeAsync((async) {
            // The failure of the rule is reported, as the rules say;
            // collected here and asserted outside the zone.
            runZonedGuarded(() {
              final owner = _owner(kind);
              Solo.debug = (line) {
                if (retry != null ||
                    !(line.contains('drop Job(k: first)') ||
                        line.contains('rule of Job(k: first) threw'))) {
                  return;
                }
                retry = owner.enqueueJob(
                  owner.make('retry', body: () async => ran = true),
                  policy: Policy.droppable,
                );
              };
              first = owner.enqueueJob(
                owner.make(
                  'first',
                  canStart: (state) =>
                      rule == 'threw' ? throw StateError('rule') : false,
                ),
                policy: Policy.droppable,
              );
              async.flushMicrotasks();
              Solo.debug = null;
            }, (error, stackTrace) => errors.add(error));
          });
          expect(retry, isNotNull);
          expect(retry, isNot(same(first)));
          expect(first.outcome, rule == 'threw' ? isA<Failed>() : _rejected);
          expect(retry!.outcome, isA<Done<void>>());
          expect(ran, isTrue);
          expect(errors, hasLength(rule == 'threw' ? 1 : 0));
        });
      }

      test('lastJobWhere from the drop line of a job does not ask about the '
          'job in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final mine = owner.enqueueJob(
            owner.make('mine', canStart: (state) => false),
          );
          var nested = false;
          var asked = 0;
          SoloJob<Object?>? found;
          Solo.debug = (line) {
            if (nested || !line.contains('drop Job(k: mine)')) return;
            nested = true;
            found = owner.lastJobWhere((job) {
              asked++;
              return true;
            });
          };
          async.flushMicrotasks();
          Solo.debug = null;
          expect(nested, isTrue);
          expect(found, isNull);
          expect(asked, 0);
          expect(mine.outcome, _rejected);
        });
      });

      test('a forced removal from the drop line of a job neither counts nor '
          'replaces the rules reason in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final mine = owner.enqueueJob(
            owner.make('mine', canStart: (state) => false),
          );
          bool? removed;
          Solo.debug = (line) {
            if (removed != null || !line.contains('drop Job(k: mine)')) return;
            removed = owner.queue.remove(mine, force: true);
          };
          async.flushMicrotasks();
          Solo.debug = null;
          expect(removed, isFalse);
          expect(mine.outcome, _rejected);
        });
      });

      test('the snapshot of a drain taken from the drop line of a job leaves '
          'the job out in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final mine = owner.enqueueJob(
            owner.make('mine', canStart: (state) => false),
          );
          owner.controller.close(mode: SoloCloseMode.drain).ignore();
          List<Job<Object?>>? seen;
          Solo.debug = (line) {
            if (seen != null || !line.contains('drop Job(k: mine)')) return;
            seen = _waiting(owner.pending());
          };
          async.flushMicrotasks();
          Solo.debug = null;
          expect(seen, isNotNull);
          expect(seen, isNot(contains(mine)));
          expect(mine.outcome, _rejected);
        });
      });
    }
  });

  group('clear from the refusal line', () {
    for (final kind in _kinds) {
      test('a clear a job turned down does not count the removal a clear '
          'from its line made in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          owner.enqueueJob(owner.make('running', body: () => gate.future));
          async.flushMicrotasks();
          final stubborn = owner.enqueueJob(
            owner.make('stubborn', cancellable: false),
          );
          int? inner;
          Solo.debug = (line) {
            if (inner != null || !line.contains('not cancellable')) return;
            inner = owner.queue.clear(force: true);
          };
          final outer = owner.queue.clear();
          Solo.debug = null;
          expect(inner, 1);
          expect(outer, 0);
          expect(stubborn.outcome, isA<Cancelled>());
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a clear the rule of a job asks does not count the removal a '
          'clear from its refusal line made in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          int? inner;
          int? outer;
          final stubborn = owner.enqueueJob(
            owner.make(
              'stubborn',
              cancellable: false,
              canStart: (state) {
                outer ??= owner.queue.clear();
                return true;
              },
            ),
          );
          Solo.debug = (line) {
            if (inner != null || !line.contains('not cancellable')) return;
            inner = owner.queue.clear(force: true);
          };
          async.flushMicrotasks();
          Solo.debug = null;
          expect(inner, 1);
          expect(outer, 0);
          expect(stubborn.outcome, isA<Cancelled>());
        });
      });
    }
  });

  group('throttle from the enqueue line', () {
    test('a group queued from the enqueue line of a group that line cancels '
        'waits out the interval', () {
      fakeAsync((async) {
        final solo = _Solo();
        final starts = <String>[];
        final accumulator = solo.collect<int, int, void>(
          (ctx, events) async {
            starts.add('$events@${async.elapsed.inMilliseconds}');
          },
          key: 'acc',
          policy: AccumulationPolicy.adjacent,
          timing: AccumulationTiming.throttle(
            const Duration(milliseconds: 100),
            startAtOnce: false,
          ),
        );
        final gate = Completer<void>();
        solo.enqueue<int, void>((ctx) => gate.future, key: 'running');
        async.flushMicrotasks();
        var nested = false;
        Solo.debug = (line) {
          if (nested || !line.startsWith('enqueue')) return;
          nested = true;
          final group = solo.queue.jobs.last;
          solo.enqueue<int, void>((ctx) async {}, key: 'between');
          accumulator.add(2);
          group.cancel().ignore();
        };
        final first = accumulator.add(1);
        Solo.debug = null;
        expect(nested, isTrue);
        expect(first.outcome, isA<Cancelled>());
        gate.complete();
        async.elapse(const Duration(seconds: 1));
        expect(starts, ['[2]@100']);
      });
    });

    for (final where in ['on its enqueue line', 'after the add']) {
      test(
        'a group cancelled $where leaves its interval to the next group',
        () {
          fakeAsync((async) {
            final solo = _Solo();
            final starts = <String>[];
            final accumulator = solo.collect<int, int, void>(
              (ctx, events) async {
                starts.add('$events@${async.elapsed.inMilliseconds}');
              },
              key: 'acc',
              policy: AccumulationPolicy.adjacent,
              timing: AccumulationTiming.throttle(
                const Duration(milliseconds: 100),
                startAtOnce: false,
              ),
            );
            var nested = false;
            Solo.debug = (line) {
              if (nested || !line.startsWith('enqueue')) return;
              nested = true;
              solo.queue.jobs.last.cancel().ignore();
            };
            if (where == 'after the add') Solo.debug = null;
            final first = accumulator.add(1);
            Solo.debug = null;
            if (where == 'after the add') first.cancel().ignore();
            expect(first.outcome, isA<Cancelled>());
            async.elapse(const Duration(milliseconds: 60));
            accumulator.add(2);
            async.elapse(const Duration(seconds: 1));
            expect(starts, ['[2]@100']);
          });
        },
      );
    }

    for (final timing in ['throttle', 'debounce']) {
      test('a group of a $timing waits out its window when its enqueue line '
          'runs the pump', () {
        fakeAsync((async) {
          final solo = _Solo();
          final starts = <String>[];
          final accumulator = solo.collect<int, int, void>(
            (ctx, events) async {
              starts.add('$events@${async.elapsed.inMilliseconds}');
            },
            key: 'acc',
            policy: AccumulationPolicy.adjacent,
            timing: timing == 'throttle'
                ? AccumulationTiming.throttle(
                    const Duration(milliseconds: 100),
                    startAtOnce: false,
                  )
                : AccumulationTiming.debounce(
                    const Duration(milliseconds: 100),
                  ),
          );
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.startsWith('enqueue')) return;
            nested = true;
            solo.enqueue<int, void>((ctx) async {}, key: 'other');
            async.flushMicrotasks();
          };
          accumulator.add(1);
          Solo.debug = null;
          expect(nested, isTrue);
          async.elapse(const Duration(seconds: 1));
          expect(starts, ['[1]@100']);
        });
      });
    }

    test('a group of a throttle waits out its interval when enqueueJob lets '
        'time pass before it returns', () {
      fakeAsync((async) {
        final solo = _SlowSolo(async, const Duration(milliseconds: 150));
        final starts = <String>[];
        solo
            .collect<int, int, void>(
              (ctx, events) async {
                starts.add('$events@${async.elapsed.inMilliseconds}');
              },
              key: 'acc',
              policy: AccumulationPolicy.adjacent,
              timing: AccumulationTiming.throttle(
                const Duration(milliseconds: 100),
                startAtOnce: false,
              ),
            )
            .add(1);
        async.elapse(const Duration(seconds: 1));
        expect(starts, ['[1]@100']);
      });
    });

    test('a replaced group keeps its new debounce window when the move line '
        'lets time pass', () {
      fakeAsync((async) {
        final solo = _Solo();
        final starts = <String>[];
        final accumulator = solo.collect<int, int, void>(
          (ctx, events) async {
            starts.add('$events@${async.elapsed.inMilliseconds}');
          },
          key: 'acc',
          policy: AccumulationPolicy.replace,
          timing: AccumulationTiming.debounce(
            const Duration(milliseconds: 100),
          ),
        )..add(1);
        async.elapse(const Duration(milliseconds: 90));
        var nested = false;
        Solo.debug = (line) {
          if (nested || !line.startsWith('move')) return;
          nested = true;
          async.elapse(const Duration(milliseconds: 20));
        };
        accumulator.add(2);
        Solo.debug = null;
        expect(nested, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(starts, ['[1, 2]@190']);
      });
    });
  });

  group('calls from the lines of a replacing enqueue', () {
    for (final kind in _kinds) {
      for (final policy in [Policy.keepLatest, Policy.restart]) {
        for (final line in [
          'enqueue Job(k: fresh) first',
          'remove Job(k: a)',
        ]) {
          test('a droppable call from the line "$line" of ${policy.name} in a '
              '$kind does not get a job the call replaces', () {
            fakeAsync((async) {
              final owner = _owner(kind);
              final gate = Completer<void>();
              owner.enqueueJob(owner.make('running', body: () => gate.future));
              async.flushMicrotasks();
              final a = owner.enqueueJob(owner.make('a'));
              final b = owner.enqueueJob(owner.make('b'));
              SoloJob<void>? retry;
              Solo.debug = (said) {
                if (retry != null || !said.contains(line)) return;
                retry = owner.enqueueJob(
                  owner.make('retry'),
                  policy: Policy.droppable,
                );
              };
              final fresh = owner.enqueueJob(
                owner.make('fresh'),
                policy: policy,
                first: true,
              );
              Solo.debug = null;
              expect(retry, same(fresh));
              expect(a.outcome, _replaced);
              expect(b.outcome, _replaced);
              gate.complete();
              async.flushMicrotasks();
              expect(fresh.outcome, isA<Done<void>>());
            });
          });

          test('a droppable call from the line "$line" of ${policy.name} '
              'in a $kind gets a job that turns the replacement down', () {
            fakeAsync((async) {
              final owner = _owner(kind);
              final gate = Completer<void>();
              owner.enqueueJob(owner.make('running', body: () => gate.future));
              async.flushMicrotasks();
              owner.enqueueJob(owner.make('a'));
              final b = owner.enqueueJob(owner.make('b', cancellable: false));
              SoloJob<void>? retry;
              Solo.debug = (said) {
                if (retry != null || !said.contains(line)) return;
                retry = owner.enqueueJob(
                  owner.make('retry'),
                  policy: Policy.droppable,
                );
              };
              owner.enqueueJob(
                owner.make('fresh'),
                policy: policy,
                first: true,
              );
              Solo.debug = null;
              expect(retry, same(b));
              gate.complete();
              async.flushMicrotasks();
              expect(b.outcome, isA<Done<void>>());
            });
          });

          test('a cancel and a removal from the line "$line" of '
              '${policy.name} in a $kind leave a job the call replaces to '
              'it', () {
            fakeAsync((async) {
              final owner = _owner(kind);
              final gate = Completer<void>();
              owner.enqueueJob(owner.make('running', body: () => gate.future));
              async.flushMicrotasks();
              owner.enqueueJob(owner.make('a'));
              final b = owner.enqueueJob(owner.make('b'));
              bool? removed;
              int? cleared;
              Solo.debug = (said) {
                if (removed != null || !said.contains(line)) return;
                b.cancel().ignore();
                removed =
                    owner.queue.remove(b) || owner.queue.remove(b, force: true);
                cleared = owner.queue.clear();
              };
              final fresh = owner.enqueueJob(
                owner.make('fresh'),
                policy: policy,
                first: true,
              );
              Solo.debug = null;
              expect(removed, isFalse);
              expect(b.outcome, _replaced);
              // The fresh job is the caller's to remove: it is not claimed.
              expect(cleared, 1);
              expect(fresh.outcome, isA<Cancelled>());
              gate.complete();
              async.flushMicrotasks();
            });
          });
        }
      }
    }
  });

  group('calls from the lines of a cancelling close', () {
    for (final kind in _kinds) {
      for (final line in ['close', 'close: the drain gives way']) {
        test('a clear and a cancel from the line "$line" in a $kind leave '
            'the jobs to the close', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final gate = Completer<void>();
            final running = owner.enqueueJob(
              owner.make('running', body: () => gate.future),
            );
            async.flushMicrotasks();
            final queued = owner.enqueueJob(owner.make('queued'));
            if (line != 'close') {
              owner.controller.close(mode: SoloCloseMode.drain).ignore();
            }
            int? cleared;
            Solo.debug = (said) {
              if (cleared != null || said != line) return;
              cleared = owner.queue.clear();
              queued.cancel().ignore();
              running.cancel().ignore();
            };
            owner.controller.close().ignore();
            Solo.debug = null;
            expect(cleared, 0);
            expect(queued.outcome, _closed);
            gate.complete();
            async.flushMicrotasks();
            expect(running.outcome, _closed);
          });
        });
      }
    }
  });

  group('the jobs a cancelling close claims', () {
    for (final kind in _kinds) {
      test('a cancel and a removal from the close line of the job whose '
          'rules make the close in a $kind leave it to the close', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          late SoloJob<void> mine;
          bool? removed;
          Solo.debug = (said) {
            if (removed != null || said != 'close') return;
            mine.cancel().ignore();
            removed = owner.queue.remove(mine);
          };
          mine = owner.enqueueJob(
            owner.make(
              'mine',
              canStart: (state) {
                owner.controller.close().ignore();
                return true;
              },
            ),
          );
          async.flushMicrotasks();
          Solo.debug = null;
          expect(removed, isFalse);
          expect(mine.outcome, _closed);
        });
      });

      for (final cancellable in [true, false]) {
        test('lastJobWhere from the close line in a $kind '
            '${cancellable ? 'passes' : 'finds'} a running job that is '
            '${cancellable ? '' : 'not '}cancellable', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final gate = Completer<void>();
            final running = owner.enqueueJob(
              owner.make(
                'running',
                cancellable: cancellable,
                body: () => gate.future,
              ),
            );
            async.flushMicrotasks();
            owner.enqueueJob(owner.make('queued'));
            var asked = false;
            SoloJob<Object?>? found;
            Solo.debug = (said) {
              if (asked || said != 'close') return;
              asked = true;
              found = owner.lastJobWhere((job) => true);
            };
            owner.controller.close().ignore();
            Solo.debug = null;
            expect(asked, isTrue);
            expect(found, cancellable ? isNull : same(running));
            gate.complete();
            async.flushMicrotasks();
          });
        });
      }
    }
  });

  group('the claims of a replacement', () {
    for (final kind in _kinds) {
      test("a removal from the enqueue line of a replacement its job's "
          'rules make leaves the job to it in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          late SoloJob<void> mine;
          bool? removed;
          Solo.debug = (said) {
            if (removed != null || !said.contains('enqueue Job(k: fresh)')) {
              return;
            }
            removed =
                owner.queue.remove(mine) ||
                owner.queue.remove(mine, force: true);
          };
          mine = owner.enqueueJob(
            owner.make(
              'mine',
              canStart: (state) {
                owner.enqueueJob(
                  owner.make('fresh'),
                  policy: Policy.keepLatest,
                );
                return true;
              },
            ),
          );
          async.flushMicrotasks();
          Solo.debug = null;
          expect(removed, isFalse);
          expect(mine.outcome, _replaced);
        });
      });

      test('a removal from the finish handler of a job a replacement ended '
          'leaves the next one to it in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          owner.enqueueJob(owner.make('running', body: () => gate.future));
          async.flushMicrotasks();
          final a = owner.enqueueJob(owner.make('a'));
          final b = owner.enqueueJob(owner.make('b'));
          int? removed;
          a.whenFinished((_) {
            removed = owner.queue.removeWhere(
              (job) => identical(job, b),
              force: true,
            );
          });
          final fresh = owner.enqueueJob(
            owner.make('fresh'),
            policy: Policy.keepLatest,
          );
          expect(removed, 0);
          expect(b.outcome, _replaced);
          expect(fresh.isFinished, isFalse);
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test("a replacement from the enqueue line of another its job's rules "
          'make leaves that job to it in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          var ran = false;
          var nested = false;
          bool? endedInNested;
          Solo.debug = (said) {
            if (ran || !said.contains('enqueue Job(k: fresh)')) return;
            ran = true;
            nested = true;
            owner.enqueueJob(owner.make('again'), policy: Policy.keepLatest);
            nested = false;
          };
          final mine = owner.enqueueJob(
            owner.make(
              'mine',
              canStart: (state) {
                owner.enqueueJob(
                  owner.make('fresh'),
                  policy: Policy.keepLatest,
                );
                return true;
              },
            ),
          )..whenFinished((_) => endedInNested = nested);
          async.flushMicrotasks();
          Solo.debug = null;
          expect(ran, isTrue);
          expect(endedInNested, isFalse);
          expect(mine.outcome, _replaced);
        });
      });

      test('a replacement from the remove line of another leaves the jobs '
          'that one claimed to it in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          owner.enqueueJob(owner.make('running', body: () => gate.future));
          async.flushMicrotasks();
          owner.enqueueJob(owner.make('a'));
          final b = owner.enqueueJob(owner.make('b'));
          var ran = false;
          var nested = false;
          bool? endedInNested;
          b.whenFinished((_) => endedInNested = nested);
          Solo.debug = (said) {
            if (ran || !said.contains('remove Job(k: a)')) {
              return;
            }
            ran = true;
            nested = true;
            owner.enqueueJob(owner.make('again'), policy: Policy.keepLatest);
            nested = false;
          };
          owner.enqueueJob(owner.make('fresh'), policy: Policy.keepLatest);
          Solo.debug = null;
          expect(ran, isTrue);
          expect(endedInNested, isFalse);
          expect(b.outcome, _replaced);
          gate.complete();
          async.flushMicrotasks();
        });
      });
    }

    test('a job a replacement leaves queued when the key throws stays '
        "the queue's in a pool", () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final key = _HookKey('k');
        final gate = Completer<void>();
        // Both places taken by other keys: the jobs of the key wait for a
        // place.
        raw
          ..enqueue((ctx) => gate.future, key: 'x')
          ..enqueue((ctx) => gate.future, key: 'y');
        async.flushMicrotasks();
        final a = raw.enqueue((ctx) async {}, key: key);
        final b = raw.enqueue((ctx) async {}, key: key);
        final c = raw.enqueue((ctx) async {}, key: key);
        a.whenFinished((_) {
          key.hooks.add(() => throw StateError('key'));
        });
        final errors = <Object>[];
        Object? thrown;
        runZonedGuarded(() {
          try {
            raw.enqueue((ctx) async {}, key: key, policy: Policy.keepLatest);
          } on Object catch (error) {
            thrown = error;
          }
        }, (error, stackTrace) => errors.add(error));
        final left = [b, c].where((job) => !job.isFinished).toList();
        // The queue asks the key as it takes a job waiting for a place out.
        expect(thrown, isStateError);
        expect(errors, isEmpty);
        expect(left, isNotEmpty);
        for (final job in left) {
          expect(raw.queue.remove(job, force: true), isTrue);
          expect(job.outcome, isA<Cancelled>());
        }
        gate.complete();
        async.flushMicrotasks();
      });
    });
  });

  group('the claims of a cancelling close', () {
    for (final kind in _kinds) {
      test('a cancel the keep rule of a running job in its uncancellable '
          'section asks from a finish handler the close runs ends it in a '
          '$kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => gate.future),
            key: 'k',
            keepWhile: (state) => state == 0,
          );
          async.flushMicrotasks();
          final waiting = raw.enqueue((ctx) async {}, key: 'k')
            ..whenFinished((_) => raw.setState(1));
          raw.controller.close().ignore();
          expect(waiting.outcome, _closed);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _rejected);
        });
      });

      test('lastJobWhere from the close line finds a running job whose '
          'uncancellable section holds the close back in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => gate.future),
            key: 'k',
          );
          async.flushMicrotasks();
          var asked = false;
          SoloJob<Object?>? found;
          Solo.debug = (said) {
            if (asked || said != 'close') return;
            asked = true;
            found = raw.lastJobWhere((job) => true);
          };
          raw.controller.close().ignore();
          Solo.debug = null;
          expect(asked, isTrue);
          expect(found, same(root));
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _closed);
        });
      });

      test('a forced removal from the close line leaves a queued job that '
          'is not cancellable to the close in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          owner.enqueueJob(owner.make('running', body: () => gate.future));
          async.flushMicrotasks();
          final stubborn = owner.enqueueJob(
            owner.make('stubborn', cancellable: false),
          );
          bool? removed;
          Solo.debug = (said) {
            if (removed != null || said != 'close') return;
            removed = owner.queue.remove(stubborn, force: true);
          };
          owner.controller.close().ignore();
          Solo.debug = null;
          expect(removed, isFalse);
          expect(stubborn.outcome, _closed);
          gate.complete();
          async.flushMicrotasks();
        });
      });
    }

    test('a cancel from the close line of a pool leaves every running job '
        'to the close', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final gate = Completer<void>();
        final first = raw.enqueue((ctx) => gate.future, key: 'a');
        final second = raw.enqueue((ctx) => gate.future, key: 'b');
        async.flushMicrotasks();
        var asked = false;
        Solo.debug = (said) {
          if (asked || said != 'close') return;
          asked = true;
          first.cancel().ignore();
          second.cancel().ignore();
        };
        raw.controller.close().ignore();
        Solo.debug = null;
        expect(asked, isTrue);
        gate.complete();
        async.flushMicrotasks();
        expect(first.outcome, _closed);
        expect(second.outcome, _closed);
      });
    });
  });

  group('the snapshots from the line of a replacement', () {
    for (final kind in _kinds) {
      test(
        'the pending of a drain begun on the enqueue line of a '
        'replacement with nothing running leaves its jobs out in a $kind',
        () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final a = owner.enqueueJob(owner.make('a'));
            final b = owner.enqueueJob(owner.make('b'));
            List<Job<Object?>>? queued;
            Solo.debug = (said) {
              if (queued != null ||
                  !said.contains('enqueue Job(k: fresh) first')) {
                return;
              }
              owner.controller.close(mode: SoloCloseMode.drain).ignore();
              queued = _jobsOf(owner.pending());
            };
            final fresh = owner.enqueueJob(
              owner.make('fresh'),
              policy: Policy.keepLatest,
              first: true,
            );
            Solo.debug = null;
            expect(queued, [fresh]);
            expect(a.outcome, _replaced);
            expect(b.outcome, _replaced);
            async.flushMicrotasks();
          });
        },
      );

      test('the pending of a drain begun on the enqueue line of a '
          'replacement and lastJobWhere leave its jobs out in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          owner.enqueueJob(owner.make('running', body: () => gate.future));
          async.flushMicrotasks();
          final a = owner.enqueueJob(owner.make('a'));
          final b = owner.enqueueJob(owner.make('b'));
          List<Job<Object?>>? queued;
          final asked = <SoloJob<Object?>>[];
          Solo.debug = (said) {
            if (queued != null ||
                !said.contains('enqueue Job(k: fresh) first')) {
              return;
            }
            owner.controller.close(mode: SoloCloseMode.drain).ignore();
            queued = _jobsOf(owner.pending());
            owner.lastJobWhere((job) {
              asked.add(job);
              return false;
            });
          };
          owner.enqueueJob(
            owner.make('fresh'),
            policy: Policy.keepLatest,
            first: true,
          );
          Solo.debug = null;
          expect(queued, isNotNull);
          expect(queued, isNot(contains(a)));
          expect(queued, isNot(contains(b)));
          expect(asked, isNot(contains(a)));
          expect(asked, isNot(contains(b)));
          gate.complete();
          async.flushMicrotasks();
        });
      });
    }
  });

  group('the claims a nested call leaves alone', () {
    for (final kind in _kinds) {
      for (final where in ['line', 'handler']) {
        test('a close from the $where of the removal of a job a replacement '
            'removes leaves the rest to the replacement in a $kind', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final gate = Completer<void>();
            owner.enqueueJob(owner.make('running', body: () => gate.future));
            async.flushMicrotasks();
            final a = owner.enqueueJob(owner.make('a'));
            final b = owner.enqueueJob(owner.make('b'));
            var closed = false;
            var asked = false;
            void closeNow() {
              if (asked) return;
              asked = true;
              owner.controller.close().then((_) => closed = true).ignore();
            }

            if (where == 'line') {
              Solo.debug = (said) {
                if (said.contains('remove Job(k: a)')) closeNow();
              };
            } else {
              a.whenFinished((_) => closeNow());
            }
            final fresh = owner.enqueueJob(
              owner.make('fresh'),
              policy: Policy.keepLatest,
            );
            Solo.debug = null;
            expect(asked, isTrue);
            expect(a.outcome, _replaced);
            expect(b.outcome, _replaced);
            expect(fresh.outcome, _closed);
            gate.complete();
            async.flushMicrotasks();
            expect(closed, isTrue);
          });
        });

        test('a cancel from the $where of the removal of the first job a '
            'clear removes leaves the next to the clear in a $kind', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final gate = Completer<void>();
            owner.enqueueJob(owner.make('running', body: () => gate.future));
            async.flushMicrotasks();
            final a = owner.enqueueJob(owner.make('a'));
            final b = owner.enqueueJob(owner.make('b'));
            var asked = false;
            void cancelNext() {
              if (asked) return;
              asked = true;
              b.cancel().ignore();
            }

            if (where == 'line') {
              Solo.debug = (said) {
                if (said.contains('remove Job(k: a)')) cancelNext();
              };
            } else {
              a.whenFinished((_) => cancelNext());
            }
            final cleared = owner.queue.clear(
              reason: const ReplacedCancelReason(),
            );
            Solo.debug = null;
            expect(asked, isTrue);
            expect(cleared, 2);
            expect(b.outcome, _replaced);
            gate.complete();
            async.flushMicrotasks();
          });
        });

        test('a close from the $where of the removal of the first job a '
            'cancelAll removes leaves the next to it in a $kind', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final gate = Completer<void>();
            owner.enqueueJob(owner.make('running', body: () => gate.future));
            async.flushMicrotasks();
            final a = owner.enqueueJob(owner.make('a'));
            final b = owner.enqueueJob(owner.make('b'));
            var asked = false;
            void closeNow() {
              if (asked) return;
              asked = true;
              owner.controller.close().ignore();
            }

            if (where == 'line') {
              Solo.debug = (said) {
                if (said.contains('remove Job(k: a)')) closeNow();
              };
            } else {
              a.whenFinished((_) => closeNow());
            }
            owner.controller
                .cancelAll(reason: const ReplacedCancelReason())
                .ignore();
            Solo.debug = null;
            expect(asked, isTrue);
            expect(b.outcome, _replaced);
            gate.complete();
            async.flushMicrotasks();
          });
        });
      }

      test('a restart lets a cancel from the finish handler of a job it '
          'removes leave the running job to it in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          final a = raw.enqueue((ctx) async {}, key: 'k')
            ..whenFinished((_) => root.cancel().ignore());
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          gate.complete();
          async.flushMicrotasks();
          expect(a.outcome, _replaced);
          expect(root.outcome, _replaced);
        });
      });

      test('lastJobWhere from the enqueue line of a restart passes the '
          'running job it cancels in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          var asked = false;
          SoloJob<Object?>? found;
          Solo.debug = (said) {
            if (asked || !said.contains('enqueue')) return;
            asked = true;
            found = raw.lastJobWhere((job) => identical(job, root));
          };
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          Solo.debug = null;
          expect(asked, isTrue);
          expect(found, isNull);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _replaced);
        });
      });

      test('a cancel the enqueue line of a restart makes of the running job, '
          'with the new job taken out there too, ends it in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          var asked = false;
          Solo.debug = (said) {
            if (asked || !said.contains('enqueue')) return;
            asked = true;
            // The new job is the one job queued.
            raw.queue.clear();
            root.cancel().ignore();
          };
          final fresh = raw.enqueue(
            (ctx) async {},
            key: 'k',
            policy: Policy.restart,
          );
          Solo.debug = null;
          expect(asked, isTrue);
          expect(fresh.outcome, _manual);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _manual);
        });
      });

      test('a cancel from the close line of a child of a running job leaves '
          'the child to the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child((ctx) => gate.future);
            await ctx.run(child);
          }, key: 'k');
          async.flushMicrotasks();
          var asked = false;
          Solo.debug = (said) {
            if (asked || said != 'close') return;
            asked = true;
            child.cancel().ignore();
          };
          raw.controller.close().ignore();
          Solo.debug = null;
          expect(asked, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(child.outcome, _parent);
          expect(root.outcome, _closed);
        });
      });
      test('a close from the line of the removal of a job a replacement '
          'removes, with nothing running, waits for the rest in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final a = owner.enqueueJob(owner.make('a'));
          final b = owner.enqueueJob(owner.make('b'));
          var closed = false;
          bool? closedOnTheLine;
          Solo.debug = (said) {
            if (closedOnTheLine != null || !said.contains('remove Job(k: a)')) {
              return;
            }
            owner.controller.close().then((_) => closed = true).ignore();
            // Whatever the microtasks bring, the close is not over while
            // the replacement still holds a job.
            async.flushMicrotasks();
            closedOnTheLine = closed;
          };
          final fresh = owner.enqueueJob(
            owner.make('fresh'),
            policy: Policy.keepLatest,
          );
          Solo.debug = null;
          expect(closedOnTheLine, isFalse);
          expect(a.outcome, _replaced);
          expect(b.outcome, _replaced);
          expect(fresh.outcome, _closed);
          async.flushMicrotasks();
          expect(closed, isTrue);
        });
      });

      test('a close from the enqueue line of a restart, which takes the new '
          'job out too, ends the running job it claimed in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          var closed = false;
          var asked = false;
          Solo.debug = (said) {
            if (asked || !said.contains('enqueue')) return;
            asked = true;
            raw.controller.close().then((_) => closed = true).ignore();
          };
          final fresh = raw.enqueue(
            (ctx) async {},
            key: 'k',
            policy: Policy.restart,
          );
          Solo.debug = null;
          expect(asked, isTrue);
          expect(fresh.outcome, _closed);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _closed);
          expect(closed, isTrue);
        });
      });
    }

    for (final call in ['keepLatest', 'clear', 'cancelAll']) {
      test('a cancel from the finish handler of the first job a $call '
          'removes is made when the removal of the next throws in a pool', () {
        fakeAsync((async) {
          final raw = _raw('pool');
          final key = _HookKey('k');
          final gate = Completer<void>();
          // Both places taken by other keys: the jobs of the key wait for a
          // place, and the queue asks the key as it takes one of them out.
          raw
            ..enqueue((ctx) => gate.future, key: 'x')
            ..enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          final c = raw.enqueue((ctx) async {}, key: key);
          raw.enqueue((ctx) async {}, key: key);
          final d = raw.enqueue((ctx) async {}, key: key);
          c.whenFinished((_) {
            d.cancel().ignore();
            key.hooks.add(() => throw StateError('key'));
          });
          Object? thrown;
          try {
            switch (call) {
              case 'keepLatest':
                raw.enqueue(
                  (ctx) async {},
                  key: key,
                  policy: Policy.keepLatest,
                );
              case 'clear':
                raw.queue.clear(reason: const ReplacedCancelReason());
              case _:
                raw.controller
                    .cancelAll(reason: const ReplacedCancelReason())
                    .ignore();
            }
          } on Object catch (error) {
            thrown = error;
          }
          expect(thrown, isStateError);
          expect(d.outcome, _manual);
          gate.complete();
          async.flushMicrotasks();
        });
      });
    }

    for (final policy in AccumulationPolicy.values) {
      test('an event added from the finish handler of a job a replacement '
          'removes does not join a group it replaces, ${policy.name}', () {
        fakeAsync((async) {
          final solo = _Solo();
          final handled = <List<int>>[];
          final accumulator = solo.collect<int, int, void>(
            (ctx, events) async => handled.add(events),
            key: 'k',
            policy: policy,
            timing: AccumulationTiming.debounce(
              const Duration(milliseconds: 10),
            ),
          );
          final gate = Completer<void>();
          solo.enqueue<int, void>((ctx) => gate.future, key: 'running');
          async.flushMicrotasks();
          final x = solo.enqueue<int, void>((ctx) async {}, key: 'k');
          accumulator.add(1);
          SoloJob<void>? second;
          x.whenFinished((_) => second = accumulator.add(2));
          solo.enqueueJob(
            solo.job<int, void>((ctx) async {}, key: 'k'),
            policy: Policy.keepLatest,
            first: true,
          );
          gate.complete();
          async.elapse(const Duration(seconds: 1));
          expect(second!.outcome, isA<Done<void>>());
          expect(handled, [
            [2],
          ]);
        });
      });
    }

    for (final kind in _kinds) {
      test('a close whose running job enters an uncancellable section from '
          'the finish handler of a job it drops still makes the cancel of a '
          'child asked there in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final resume = Completer<void>.sync();
          final gate = Completer<void>();
          late SoloJob<void> leaf;
          final root = raw.enqueue((ctx) async {
            leaf = ctx.child<void>((ctx) async {
              ctx.onCancel(() {
                if (!gate.isCompleted) gate.complete();
              });
              await gate.future;
            });
            ctx.run(leaf).ignore();
            await resume.future;
            await ctx.uncancellable(() => gate.future);
          }, key: 'k');
          async.flushMicrotasks();
          final queued = raw.enqueue((ctx) async {}, key: 'q')
            ..whenFinished((_) {
              resume.complete();
              leaf.cancel().ignore();
            });
          var closed = false;
          raw.controller.close().then((_) => closed = true).ignore();
          async.flushMicrotasks();
          expect(queued.outcome, _closed);
          expect(leaf.outcome, _manual);
          expect(root.outcome, _closed);
          expect(closed, isTrue);
        });
      });

      test('a droppable call from the finish handler of a job a restart '
          'removes, once the new job is taken out there, finds the running '
          'job in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          SoloJob<void>? dropped;
          raw.enqueue((ctx) async {}, key: 'k').whenFinished((_) {
            // The new job of the restart is the one job queued.
            raw.queue.clear();
            dropped = raw.enqueue(
              (ctx) async {},
              key: 'k',
              policy: Policy.droppable,
            );
          });
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          expect(identical(dropped, root), isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, isA<Done<void>>());
        });
      });

      test('a restart claims the children of the running job it cancels: a '
          'cancel of one from the finish handler of a job it removes leaves '
          'it to the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child((ctx) => gate.future);
            await ctx.run(child);
          }, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'k')
              .whenFinished((_) => child.cancel().ignore());
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          gate.complete();
          async.flushMicrotasks();
          expect(child.outcome, _parent);
          expect(root.outcome, _replaced);
        });
      });

      test('a cancel from the onCancel of a child of a running job a close '
          'cancels leaves a grandchild under another child to the cascade '
          'in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> leaf;
          final root = raw.enqueue((ctx) async {
            final branch = ctx.child<void>((ctx) async {
              leaf = ctx.child((ctx) => gate.future);
              await ctx.run(leaf);
            });
            final ran = ctx.run(branch);
            // Started after the branch, so the cascade reaches it first.
            final first = ctx.child<void>((ctx) async {
              ctx.onCancel(() => leaf.cancel().ignore());
              await gate.future;
            });
            await Future.wait([ran, ctx.run(first)]);
          }, key: 'k');
          async.flushMicrotasks();
          raw.controller.close().ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(leaf.outcome, _parent);
          expect(root.outcome, _closed);
        });
      });

      test('a cancel from the close line of a grandchild of a running job '
          'leaves it to the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> leaf;
          final root = raw.enqueue((ctx) async {
            final branch = ctx.child<void>((ctx) async {
              leaf = ctx.child((ctx) => gate.future);
              await ctx.run(leaf);
            });
            await ctx.run(branch);
          }, key: 'k');
          async.flushMicrotasks();
          var asked = false;
          Solo.debug = (said) {
            if (asked || said != 'close') return;
            asked = true;
            leaf.cancel().ignore();
          };
          raw.controller.close().ignore();
          Solo.debug = null;
          expect(asked, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(leaf.outcome, _parent);
          expect(root.outcome, _closed);
        });
      });

      test('a cancel from the onCancel of a child of a running job a close '
          'cancels leaves a sibling the cascade has yet to reach to it in a '
          '$kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> leaf;
          final root = raw.enqueue((ctx) async {
            leaf = ctx.child((ctx) => gate.future);
            final ran = ctx.run(leaf);
            // Started after [leaf], so the cascade reaches it first.
            final other = ctx.child<void>((ctx) async {
              ctx.onCancel(() => leaf.cancel().ignore());
              await gate.future;
            });
            await Future.wait([ran, ctx.run(other)]);
          }, key: 'k');
          async.flushMicrotasks();
          raw.controller.close().ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(leaf.outcome, _parent);
          expect(root.outcome, _closed);
        });
      });

      test('a cancel that names the parent as its reason, made of a child of '
          'a running job from the finish handler of a job a close drops, '
          'waits for the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child((ctx) => gate.future);
            await ctx.run(child);
          }, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'q')
              .whenFinished(
                (_) =>
                    child.cancel(reason: const ParentCancelReason()).ignore(),
              );
          raw.controller.close().ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(
            child.outcome,
            isA<Cancelled>().having(
              (cancelled) => cancelled.reason,
              'reason',
              isA<ParentCancelReason>().having(
                (reason) => reason.cause,
                'cause',
                _closed,
              ),
            ),
          );
          expect(root.outcome, _closed);
        });
      });

      test('a cancel from the finish handler of a job a cancelAll removes '
          'leaves a child of the running job to the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child((ctx) => gate.future);
            await ctx.run(child);
          }, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'q')
              .whenFinished((_) => child.cancel().ignore());
          raw.controller
              .cancelAll(reason: const ReplacedCancelReason())
              .ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(child.outcome, _parent);
          expect(root.outcome, _replaced);
        });
      });

      test('two cancels the enqueue line of a restart makes of the running '
          'job, with the new job taken out there too, end it with the first '
          'in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          var asked = false;
          Solo.debug = (said) {
            if (asked || !said.contains('enqueue')) return;
            asked = true;
            // The first cancel waits for the restart; the clear takes the
            // new job out, which lets go of the running job with it.
            root.cancel(reason: const DuplicateCancelReason()).ignore();
            raw.queue.clear();
            root.cancel().ignore();
          };
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          Solo.debug = null;
          expect(asked, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _duplicate);
        });
      });

      test('a cancel from the finish handler of a job a cancelAll removes '
          'leaves the running job to the cancelAll in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'q')
              .whenFinished((_) => root.cancel().ignore());
          raw.controller
              .cancelAll(reason: const ReplacedCancelReason())
              .ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _replaced);
        });
      });

      test(
        'a restart from the finish handler of a job a cancelAll removes '
        'says that the running job is for the cancelAll to end in a $kind',
        () {
          final lines = _lines((async, lines) {
            final raw = _raw(kind);
            final gate = Completer<void>();
            final root = raw.enqueue((ctx) => gate.future, key: 'k');
            async.flushMicrotasks();
            raw
                .enqueue((ctx) async {}, key: 'q')
                .whenFinished(
                  (_) => raw.enqueue(
                    (ctx) async {},
                    key: 'k',
                    policy: Policy.restart,
                  ),
                );
            raw.controller
                .cancelAll(reason: const ReplacedCancelReason())
                .ignore();
            gate.complete();
            async.flushMicrotasks();
            expect(root.outcome, _replaced);
          });
          expect(
            lines,
            contains(
              endsWith(
                "restart: Job(k) is another call's to end: the cancellation "
                'waits for it',
              ),
            ),
          );
        },
      );

      test('the pending of a drain begun on the enqueue line of a '
          'replacement made from the start rules of a job leaves that job '
          'out in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          var replaced = false;
          List<Job<Object?>>? queued;
          final held = owner.enqueueJob(
            owner.make(
              'held',
              canStart: (_) {
                if (replaced) return true;
                replaced = true;
                Solo.debug = (said) {
                  if (queued != null ||
                      !said.contains('enqueue Job(k: fresh)')) {
                    return;
                  }
                  owner.controller.close(mode: SoloCloseMode.drain).ignore();
                  queued = _jobsOf(owner.pending());
                };
                owner.enqueueJob(
                  owner.make('fresh'),
                  policy: Policy.keepLatest,
                );
                Solo.debug = null;
                return true;
              },
            ),
          );
          async.flushMicrotasks();
          expect(queued, isNotNull);
          expect(queued, isNot(contains(held)));
          expect(held.outcome, _replaced);
          async.flushMicrotasks();
        });
      });

      for (final call in ['clear', 'cancelAll']) {
        test('a forced $call leaves a job that is not cancellable to itself '
            'against a forced remove from the finish handler of the first '
            'job it removes in a $kind', () {
          fakeAsync((async) {
            final owner = _owner(kind);
            final gate = Completer<void>();
            owner.enqueueJob(owner.make('running', body: () => gate.future));
            async.flushMicrotasks();
            final a = owner.enqueueJob(owner.make('a'));
            final b = owner.enqueueJob(owner.make('b', cancellable: false));
            bool? removed;
            a.whenFinished((_) => removed = owner.queue.remove(b, force: true));
            if (call == 'clear') {
              owner.queue.clear(
                force: true,
                reason: const ReplacedCancelReason(),
              );
            } else {
              owner.controller
                  .cancelAll(force: true, reason: const ReplacedCancelReason())
                  .ignore();
            }
            expect(removed, isFalse);
            expect(b.outcome, _replaced);
            gate.complete();
            async.flushMicrotasks();
          });
        });
      }
    }

    test('a cancel from the whenCancelled of the first running job a '
        'cancelAll cancels leaves the second to the cancelAll in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final gate = Completer<void>();
        final first = raw.enqueue((ctx) => gate.future, key: 'x');
        final second = raw.enqueue((ctx) => gate.future, key: 'y');
        async.flushMicrotasks();
        first.whenCancelled((_) => second.cancel().ignore());
        raw.controller.cancelAll(reason: const ReplacedCancelReason()).ignore();
        gate.complete();
        async.flushMicrotasks();
        expect(first.outcome, _replaced);
        expect(second.outcome, _replaced);
      });
    });

    test('a removeWhere in another lane from the finish handler of a job a '
        'cancelAll removes leaves the jobs of that lane to the cancelAll', () {
      fakeAsync((async) {
        final lanes = _TwoLanes();
        final gate = Completer<void>();
        lanes.a.enqueue<int, void>((ctx) => gate.future, key: 'r');
        lanes.b.enqueue<int, void>((ctx) => gate.future, key: 'r');
        async.flushMicrotasks();
        final a = lanes.a.enqueue<int, void>((ctx) async {}, key: 'q');
        final b = lanes.b.enqueue<int, void>((ctx) async {}, key: 'q');
        int? removed;
        a.whenFinished(
          (_) => removed = lanes.b.queue.removeWhere((job) => true),
        );
        lanes.cancelAll(reason: const ReplacedCancelReason()).ignore();
        expect(removed, 0);
        expect(b.outcome, _replaced);
        gate.complete();
        async.flushMicrotasks();
      });
    });

    test('a restart whose key throws as it looks up the running job leaves '
        'the jobs of the key it was going to replace visible in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final key = _HookKey('k');
        final gate = Completer<void>();
        raw.enqueue((ctx) => gate.future, key: key);
        async.flushMicrotasks();
        final old = raw.enqueue((ctx) async {}, key: key);
        // The hash the lookup of the running job asks: the first a restart
        // asks, before the new job is queued.
        key.hooks.add(() => throw StateError('key'));
        Object? thrown;
        try {
          raw.enqueue((ctx) async {}, key: key, policy: Policy.restart);
        } on Object catch (error) {
          thrown = error;
        }
        key.hooks.clear();
        expect(thrown, isStateError);
        expect(raw.lastJobWhere((job) => identical(job, old)), same(old));
        var closed = false;
        raw.controller.close().then((_) => closed = true).ignore();
        gate.complete();
        async.flushMicrotasks();
        expect(closed, isTrue);
        expect(old.outcome, _closed);
      });
    });

    for (final call in ['clear', 'cancelAll']) {
      test('the cancels from the finish handler of the first job a $call '
          'removes are all made when the removal of the next throws twice in '
          'a pool', () {
        fakeAsync((async) {
          final raw = _raw('pool');
          final key = _HookKey('k');
          final gate = Completer<void>();
          raw
            ..enqueue((ctx) => gate.future, key: 'x')
            ..enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          final c = raw.enqueue((ctx) async {}, key: key);
          final b = raw.enqueue((ctx) async {}, key: key);
          // Behind [b], so that a removal of [b] asks who holds the key: a
          // throw there leaves the queue as it was.
          raw.enqueue((ctx) async {}, key: key);
          final e = raw.enqueue((ctx) async {}, key: 'e');
          c.whenFinished((_) {
            b.cancel().ignore();
            e.cancel().ignore();
            // The removal of `b` throws, and so does the cancel asked of it.
            key.hooks.addAll([
              () => throw StateError('key'),
              () => throw StateError('key'),
            ]);
          });
          Object? thrown;
          try {
            if (call == 'clear') {
              raw.queue.clear(reason: const ReplacedCancelReason());
            } else {
              raw.controller
                  .cancelAll(reason: const ReplacedCancelReason())
                  .ignore();
            }
          } on Object catch (error) {
            thrown = error;
          }
          key.hooks.clear();
          expect(thrown, isStateError);
          expect(e.outcome, _manual);
          gate.complete();
          async.flushMicrotasks();
        });
      });
    }

    test('the cancels asked of a job a clear claimed are all made when the '
        'first of them throws in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final key = _HookKey('k');
        final gate = Completer<void>();
        raw
          ..enqueue((ctx) => gate.future, key: 'x')
          ..enqueue((ctx) => gate.future, key: 'y');
        async.flushMicrotasks();
        final c = raw.enqueue((ctx) async {}, key: key);
        final b = raw.enqueue((ctx) async {}, key: key);
        // Behind [b], so that a removal of [b] asks who holds the key: a
        // throw there leaves the queue as it was.
        raw.enqueue((ctx) async {}, key: key);
        c.whenFinished((_) {
          b
            ..cancel().ignore()
            ..cancel(reason: const DuplicateCancelReason()).ignore();
          // The removal of `b` throws, and so does the first cancel asked
          // of it.
          key.hooks.addAll([
            () => throw StateError('key'),
            () => throw StateError('key'),
          ]);
        });
        Object? thrown;
        try {
          raw.queue.clear(reason: const ReplacedCancelReason());
        } on Object catch (error) {
          thrown = error;
        }
        key.hooks.clear();
        expect(thrown, isStateError);
        expect(b.outcome, _duplicate);
        gate.complete();
        async.flushMicrotasks();
      });
    });

    test('a cancel the replay of a cancel asked of a job a clear claimed '
        'makes of another claimed job waits behind the one asked first in a '
        'pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final key = _HookKey('k');
        final gate = Completer<void>();
        raw
          ..enqueue((ctx) => gate.future, key: 'x')
          ..enqueue((ctx) => gate.future, key: 'y');
        async.flushMicrotasks();
        final c = raw.enqueue((ctx) async {}, key: key);
        final b = raw.enqueue((ctx) async {}, key: key);
        // Behind [b], so that a removal of [b] asks who holds the key: a
        // throw there leaves the queue as it was.
        raw.enqueue((ctx) async {}, key: key);
        final e = raw.enqueue((ctx) async {}, key: 'e');
        c.whenFinished((_) {
          e.cancel().ignore();
          b.cancel().ignore();
          key.hooks.add(() => throw StateError('key'));
        });
        b.whenFinished(
          (_) => e.cancel(reason: const DuplicateCancelReason()).ignore(),
        );
        Object? thrown;
        try {
          raw.queue.clear(reason: const ReplacedCancelReason());
        } on Object catch (error) {
          thrown = error;
        }
        key.hooks.clear();
        expect(thrown, isStateError);
        expect(b.outcome, _manual);
        expect(e.outcome, _manual);
        gate.complete();
        async.flushMicrotasks();
      });
    });

    for (final policy in [
      AccumulationPolicy.adjacent,
      AccumulationPolicy.join,
      AccumulationPolicy.replace,
    ]) {
      test('an event added from the finish handler of a job a replacement '
          'removes waits out a first interval of its own, ${policy.name}', () {
        fakeAsync((async) {
          final solo = _Solo();
          final handled = <List<int>>[];
          final at = <Duration>[];
          final accumulator = solo.collect<int, int, void>(
            (ctx, events) async {
              handled.add(events);
              at.add(async.elapsed);
            },
            key: 'k',
            policy: policy,
            timing: AccumulationTiming.throttle(
              const Duration(milliseconds: 100),
              startAtOnce: false,
            ),
          );
          final gate = Completer<void>();
          solo.enqueue<int, void>((ctx) => gate.future, key: 'running');
          async.flushMicrotasks();
          final x = solo.enqueue<int, void>((ctx) async {}, key: 'k');
          // The interval of this group is over by the replacement, which
          // takes [x] out while the group still waits.
          accumulator.add(1);
          async.elapse(const Duration(milliseconds: 150));
          x.whenFinished((_) => accumulator.add(2));
          solo.enqueueJob(
            solo.job<int, void>((ctx) async {}, key: 'k'),
            policy: Policy.keepLatest,
            first: true,
          );
          gate.complete();
          async.elapse(const Duration(seconds: 1));
          expect(handled, [
            [2],
          ]);
          expect(at, [const Duration(milliseconds: 250)]);
        });
      });
    }
  });

  group('a job taken while its enqueue looks up the key', () {
    test('a job its parent starts while a droppable enqueue hashes its key '
        'is refused and stays cancellable', () {
      fakeAsync((async) {
        final solo = _Solo();
        late SoloContext<int, int> parent;
        final parentGate = Completer<void>();
        solo.enqueue<int, void>((ctx) {
          parent = ctx;
          return parentGate.future;
        }, key: 'parent');
        async.flushMicrotasks();
        final key = _HookKey('mine');
        final gate = Completer<void>();
        final mine = solo.job<int, void>((ctx) => gate.future, key: key);
        key.hooks.add(() => parent.start(mine));
        expect(
          () => solo.enqueueJob(mine, policy: Policy.droppable),
          throwsStateError,
        );
        expect(key.hooks, isEmpty);
        expect(solo.queue.jobs, isEmpty);
        mine.cancel().ignore();
        gate.complete();
        async.flushMicrotasks();
        expect(mine.outcome, isA<Cancelled>());
        parentGate.complete();
        async.flushMicrotasks();
      });
    });
  });

  group('the claim of a call', () {
    for (final kind in _kinds) {
      test('a nested cancelAll from the cancellation of a child leaves no '
          'descendant of the tree a close claimed hidden in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final resume = Completer<void>.sync();
          late SoloJob<void> leaf;
          raw.enqueue((ctx) async {
            final branch = ctx.child<void>((ctx) async {
              leaf = ctx.child((ctx) => gate.future);
              final ran = ctx.run(leaf);
              await resume.future;
              await ctx.uncancellable(() => gate.future);
              await ran;
            });
            final ranBranch = ctx.run(branch);
            // Started after [branch], so the cascade reaches it first.
            final first = ctx.child<void>((ctx) async {
              ctx.onCancel(() {
                raw.controller.cancelAll().ignore();
                resume.complete();
              });
              await gate.future;
            });
            await Future.wait([ranBranch, ctx.run(first)]);
          }, key: 'k');
          async.flushMicrotasks();
          raw.controller.close().ignore();
          async.flushMicrotasks();
          leaf.cancel().ignore();
          expect(leaf.isCancelled, isTrue);
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a fake ParentCancelReason from a sibling waits behind the '
          'cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> c2;
          raw.enqueue((ctx) async {
            c2 = ctx.child((ctx) => gate.future);
            final ran = ctx.run(c2);
            // Started after [c2], so the cascade reaches it first.
            final c1 = ctx.child<void>((ctx) async {
              ctx.onCancel(
                () => c2.cancel(reason: const ParentCancelReason()).ignore(),
              );
              await gate.future;
            });
            await Future.wait([ran, ctx.run(c1)]);
          }, key: 'k');
          async.flushMicrotasks();
          raw.controller.cancelAll().ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(c2.outcome, _parent);
          expect(
            (c2.outcome! as Cancelled).reason,
            isA<ParentCancelReason>().having(
              (reason) => reason.cause,
              'cause',
              isNotNull,
            ),
          );
        });
      });

      test('a descendant that cancels itself under a close cascades to its '
          'own children at once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final resume = Completer<void>();
          late SoloJob<void> c1;
          late SoloJob<void> g;
          raw.enqueue((ctx) async {
            c1 = ctx.child<void>((ctx) async {
              g = ctx.child((ctx) => gate.future);
              ctx.run(g).ignore();
              await resume.future;
              throw Cancelled.by(
                reason: const ManualCancelReason(),
                stackTrace: StackTrace.current,
              );
            });
            await ctx.run(c1);
          }, key: 'k');
          async.flushMicrotasks();
          bool? seen;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            resume.complete();
            // Runs the self-cancellation of [c1] from inside the close.
            async.flushMicrotasks();
            seen = g.isCancelled;
          });
          raw.controller.close().ignore();
          expect(seen, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(c1.outcome, _manual);
          expect(g.outcome, _parent);
        });
      });
    }
    for (final handedOver in [false, true]) {
      test(
        handedOver
            ? 'a running job handed over to a cancelAll before it got there '
                  'ends with its reason in a pool'
            : 'a running job let go of unended ends with the reason of the '
                  'cancelAll that waited for it, not of a handler nested in '
                  'it, in a pool',
        () {
          fakeAsync((async) {
            final lanes = _Lanes(pool: true);
            final gate = Completer<void>();
            late SoloJob<void> b;
            void removeB() => lanes.q.queue.remove(b, force: true);
            final r = lanes.q.enqueue<int, void>(
              (ctx) => gate.future,
              key: 'k',
            );
            lanes.q.enqueue<int, void>((ctx) async {
              ctx.onCancel(removeB);
              await gate.future;
            }, key: 'k2');
            async.flushMicrotasks();
            lanes.q.enqueue<int, void>((ctx) async {}, key: 'k3').whenFinished((
              _,
            ) {
              r.cancel().ignore();
              if (handedOver) removeB();
            });
            lanes.q
                .enqueue<int, void>((ctx) async {}, key: 'k')
                .whenFinished(
                  (_) => lanes.cancelAll(reason: const _AllReason()).ignore(),
                );
            b = lanes.q.job<int, void>(
              (ctx) async {},
              key: 'k',
              cancellable: false,
            );
            lanes.q.enqueueJob(b, policy: Policy.restart);
            gate.complete();
            async.flushMicrotasks();
            expect(r.outcome, _all);
          });
        },
      );
    }

    for (final kind in _kinds) {
      test('the running job a removed restart lets go of goes to a nested '
          'cancelAll, and a droppable from its handler runs in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          final r = owner.enqueueJob(owner.make('R', body: () => gate.future));
          async.flushMicrotasks();
          owner
              .enqueueJob(owner.make('A'))
              .whenFinished((_) => owner.controller.cancelAll().ignore());
          var extra = 0;
          SoloJob<void>? d;
          final b = owner.make('b')
            ..whenFinished((_) {
              d = owner.enqueueJob(
                owner.make('d', body: () async => extra++),
                policy: Policy.droppable,
              );
            });
          owner.enqueueJob(b, policy: Policy.restart);
          gate.complete();
          async.flushMicrotasks();
          expect(identical(d, r), isFalse);
          expect(d?.outcome, isA<Done<void>>());
          expect(extra, 1);
          expect(r.outcome, _manual);
        });
      });
    }

    test('a claim that has begun its release gets no job handed over in a '
        'pool', () {
      fakeAsync((async) {
        final lanes = _Lanes(pool: true);
        final gate = Completer<void>();
        final key = _HookKey('x');
        final root = lanes.q.enqueue<int, void>((ctx) => gate.future, key: 'k');
        lanes.q.enqueue<int, void>((ctx) => gate.future, key: 'y');
        async.flushMicrotasks();
        late SoloJob<void> b;
        lanes.q.enqueue<int, void>((ctx) async {}, key: 'q').whenFinished((_) {
          // Waits for the cancelAll, which lets go of it unremoved: the
          // removal of the next job asks its key, which throws.
          b.cancel().ignore();
          key.hooks.add(() => throw StateError('key'));
        });
        // Two of the key: the queue asks it as it takes the first out.
        lanes.q
          ..enqueue<int, void>((ctx) async {}, key: key)
          ..enqueue<int, void>((ctx) async {}, key: key);
        Object? thrown;
        lanes.q.enqueue<int, void>((ctx) async {}, key: 'k').whenFinished((_) {
          try {
            lanes.cancelAll().ignore();
          } on Object catch (error) {
            thrown = error;
          }
        });
        b = lanes.q.job<int, void>((ctx) async {}, key: 'k');
        lanes.q.enqueueJob(b, policy: Policy.restart);
        expect(thrown, isStateError);
        expect(b.outcome, _manual);
        expect(lanes.q.lastJobWhere((job) => identical(job, root)), same(root));
        gate.complete();
        async.flushMicrotasks();
        expect(root.outcome, isA<Done<void>>());
      });
    });

    test('a nested call without force leaves a job that is not cancellable '
        'to the call that has force, and it stays visible, in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final gate = Completer<void>();
        final key = _HookKey('h');
        raw
          ..enqueue((ctx) => gate.future, key: 'x')
          ..enqueue((ctx) => gate.future, key: 'y');
        async.flushMicrotasks();
        raw.enqueue((ctx) async {}, key: 'p').whenFinished((_) {
          raw.queue.clear();
          key.hooks.add(() => throw StateError('key'));
        });
        // Two of the key: the queue asks it as it takes the first out, and
        // the removal throws before it reaches [j].
        raw
          ..enqueue((ctx) async {}, key: key)
          ..enqueue((ctx) async {}, key: key);
        final j = raw.enqueue((ctx) async {}, key: 'j', cancellable: false);
        Object? thrown;
        try {
          raw.queue.clear(force: true);
        } on Object catch (error) {
          thrown = error;
        }
        expect(thrown, isStateError);
        expect(j.outcome, isNull);
        expect(raw.lastJobWhere((job) => identical(job, j)), same(j));
        gate.complete();
        async.flushMicrotasks();
      });
    });
    test('a restart whose key throws as it looks up the running job runs no '
        'body and leaves the handle free in a pool', () {
      fakeAsync((async) {
        final lanes = _Lanes(pool: true);
        final key = _HookKey('k');
        final gate = Completer<void>();
        lanes.q.enqueue<int, void>((ctx) => gate.future, key: key);
        async.flushMicrotasks();
        var ran = false;
        final b = lanes.q.job<int, void>((ctx) async => ran = true, key: key);
        key.hooks.add(() => throw StateError('key'));
        expect(
          () => lanes.q.enqueueJob(b, policy: Policy.restart),
          throwsA(isA<StateError>()),
        );
        expect(lanes.q.queue.length, 0);
        gate.complete();
        async.flushMicrotasks();
        expect(ran, isFalse);
        expect(lanes.q.enqueueJob(b), same(b));
        async.flushMicrotasks();
        expect(ran, isTrue);
      });
    });

    for (final kind in _kinds) {
      test('the line of the removal of a removed restart finds the running '
          'job in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final r = raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'k')
              .whenFinished((_) => raw.queue.clear());
          SoloJob<Object?>? found;
          var asked = false;
          Solo.debug = (said) {
            if (asked || !said.contains('remove Job(k: b)')) return;
            asked = true;
            found = raw.lastJobWhere((job) => true);
          };
          raw.enqueue(
            (ctx) async {},
            key: 'k',
            describe: () => 'b',
            policy: Policy.restart,
          );
          Solo.debug = null;
          expect(asked, isTrue);
          expect(found, same(r));
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a child cancelled from the removal line of the new job waits '
          'behind the cascade of the nested cancelAll in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          raw.enqueue((ctx) async {
            child = ctx.child((ctx) => gate.future);
            await ctx.run(child);
          }, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'k')
              .whenFinished((_) => raw.controller.cancelAll().ignore());
          var asked = false;
          Solo.debug = (said) {
            if (asked || !said.contains('remove Job(k: b)')) return;
            asked = true;
            child.cancel().ignore();
          };
          raw.enqueue(
            (ctx) async {},
            key: 'k',
            describe: () => 'b',
            policy: Policy.restart,
          );
          Solo.debug = null;
          expect(asked, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(child.outcome, _parent);
        });
      });

      test('a nested call takes nothing below a descendant another call '
          'holds, and both leave nothing hidden, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          late SoloJob<void> grandchild;
          raw.enqueue((ctx) async {
            child = ctx.child((ctx) async {
              grandchild = ctx.child((ctx) => gate.future);
              await ctx.run(grandchild);
            });
            await ctx.run(child);
          }, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'k')
              .whenFinished((_) => raw.queue.clear());
          var asked = false;
          Solo.debug = (said) {
            if (asked || !said.contains('remove Job(k: b)')) return;
            asked = true;
            raw.controller.cancelAll().ignore();
          };
          raw.enqueue(
            (ctx) async {},
            key: 'k',
            describe: () => 'b',
            policy: Policy.restart,
          );
          Solo.debug = null;
          expect(asked, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(child.outcome, _parent);
          expect(grandchild.outcome, _parent);
          expect(raw.lastJobWhere((_) => true), isNull);
          expect(_jobsOf(raw.pending()), isEmpty);
        });
      });
    }
    for (final kind in _kinds) {
      test("a running job in an uncancellable section ends with the call's "
          'reason, not the one its handler asked, and stays visible in a '
          '$kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>();
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => release.future),
            key: 'k',
          );
          // A second place taken: the job below waits in a pool too.
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<Object?>? found;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            root.cancel().ignore();
            found = raw.lastJobWhere((job) => identical(job, root));
          });
          raw.controller.close().ignore();
          expect(found, same(root));
          release.complete();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _closed);
        });
      });

      test('a cancellation of the keep rule deferred behind a held one ends '
          'an ordered running job, and the close ends in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => gate.future),
            key: 'k',
            keepWhile: (state) => state == 0,
          );
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'q')
              .whenFinished((_) => raw.setState(1));
          var closed = false;
          raw.controller.close().then((_) => closed = true).ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _rejected);
          expect(closed, isTrue);
        });
      });

      test('a running job that entered its section during the call is '
          'visible in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final resume = Completer<void>.sync();
          final root = raw.enqueue((ctx) async {
            final child = ctx.child<void>((ctx) => gate.future);
            final ran = ctx.run(child);
            await resume.future;
            await ctx.uncancellable(() => gate.future);
            await ran;
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<Object?>? found;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            // The root enters its section here, taken by the cancelAll.
            resume.complete();
            found = raw.lastJobWhere((job) => identical(job, root));
          });
          raw.controller.cancelAll().ignore();
          expect(found, same(root));
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a running job a call took in its section is not found once it '
          'leaves it, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>.sync();
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) async {
            await ctx.uncancellable(() => release.future);
            await ctx.abandonable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<Object?>? found;
          var newBodyRan = false;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            // The section closes here, and the cancellation the call is
            // going to ask now ends the root at once.
            release.complete();
            found = raw.lastJobWhere((job) => identical(job, root));
            raw.enqueue(
              (ctx) async => newBodyRan = true,
              key: 'k',
              policy: Policy.droppable,
            );
          });
          raw.controller.cancelAll().ignore();
          expect(found, isNull);
          gate.complete();
          async.flushMicrotasks();
          expect(newBodyRan, isTrue);
        });
      });

      test('a running job a call took in its section is found again once '
          'it enters a section anew, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>.sync();
          final again = Completer<void>.sync();
          final gate = Completer<void>();
          final root = raw.enqueue((ctx) async {
            await ctx.uncancellable(() => release.future);
            await again.future;
            await ctx.uncancellable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<Object?>? found;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            release.complete();
            again.complete();
            found = raw.lastJobWhere((job) => identical(job, root));
          });
          raw.controller.cancelAll().ignore();
          expect(found, same(root));
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a child of a running job a call took in its section, cancelled '
          'once the job leaves it, ends with the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>.sync();
          final gate = Completer<void>();
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child<void>((ctx) => gate.future);
            ctx.run(child).ignore();
            await ctx.uncancellable(() => release.future);
            await ctx.abandonable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            release.complete();
            child.cancel().ignore();
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _all);
          expect(child.outcome, _parent);
          expect(_topReason(child), isA<_AllReason>());
        });
      });

      test('a child started under a running job a call has, and cancelled, '
          'ends with the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> Function() startChild;
          final root = raw.enqueue((ctx) async {
            startChild = () {
              final child = ctx.child<void>((ctx) => gate.future);
              try {
                ctx.run(child).ignore();
              } on Cancelled {
                // A call with a reason turns it away at once: it ends as
                // the cascade would end it.
              }
              return child;
            };
            await ctx.abandonable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<void>? late;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            final child = late = startChild();
            child.cancel().ignore();
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _all);
          expect(late!.outcome, _parent);
          expect(_topReason(late!), isA<_AllReason>());
        });
      });

      test('a child started under a running job a restart hands over to a '
          'nested cancelAll ends with the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> Function() startChild;
          final root = raw.enqueue((ctx) async {
            startChild = () {
              final child = ctx.child<void>((ctx) => gate.future);
              try {
                ctx.run(child).ignore();
              } on Cancelled {
                // A call with a reason turns it away at once: it ends as
                // the cascade would end it.
              }
              return child;
            };
            await ctx.abandonable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<void>? child;
          raw.enqueue((ctx) async {}, key: 'k').whenFinished((_) {
            final started = child = startChild();
            raw
                .enqueue((ctx) async {}, key: 'x')
                .whenFinished((_) => started.cancel().ignore());
            raw.controller.cancelAll(reason: const _AllReason()).ignore();
          });
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _all);
          expect(child!.outcome, _parent);
        });
      });

      test('a grandchild started under a child a call took with its root, '
          'and cancelled, ends with the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> Function() startGrandchild;
          final root = raw.enqueue((ctx) async {
            await ctx.run(
              ctx.child<void>((ctx) async {
                startGrandchild = () {
                  final grandchild = ctx.child<void>((ctx) => gate.future);
                  try {
                    ctx.run(grandchild).ignore();
                  } on Cancelled {
                    // A call with a reason turns it away at once: it ends
                    // as the cascade would end it.
                  }
                  return grandchild;
                };
                await ctx.abandonable(() => gate.future);
              }),
            );
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<void>? grandchild;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            final started = grandchild = startGrandchild();
            started.cancel().ignore();
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _all);
          expect(grandchild!.outcome, _parent);
          expect(_topReason(grandchild!), isA<_AllReason>());
        });
      });

      test('a grandchild started in the section a child entered after a call '
          'took it is cancelled at once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final resume = Completer<void>.sync();
          final gate = Completer<void>();
          SoloJob<void>? grandchild;
          raw.enqueue((ctx) async {
            await ctx.run(
              ctx.child<void>((ctx) async {
                await resume.future;
                await ctx.uncancellable(() {
                  final started = grandchild = ctx.child<void>(
                    (ctx) => gate.future,
                  );
                  ctx.run(started).ignore();
                  return gate.future;
                });
              }),
            );
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          bool? cancelledAtOnce;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            // The child enters its section here and starts the grandchild
            // in it: the cascade of the cancelAll does not reach below.
            resume.complete();
            grandchild!.cancel().ignore();
            cancelledAtOnce = grandchild!.isCancelled;
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          expect(cancelledAtOnce, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(grandchild!.outcome, _manual);
        });
      });

      test('a grandchild started under a descendant a restart keeps, whose '
          'root it hands over to a close, ends with the cascade of the close '
          'in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> Function() startGrandchild;
          final root = raw.enqueue((ctx) async {
            await ctx.run(
              ctx.child<void>((ctx) async {
                startGrandchild = () {
                  final grandchild = ctx.child<void>((ctx) => gate.future);
                  try {
                    ctx.run(grandchild).ignore();
                  } on Cancelled {
                    // A call with a reason turns it away at once: it ends
                    // as the cascade would end it.
                  }
                  return grandchild;
                };
                await ctx.abandonable(() => gate.future);
              }),
            );
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          SoloJob<void>? grandchild;
          raw.enqueue((ctx) async {}, key: 'k').whenFinished((_) {
            // Queued behind the new job of the restart: the close drops that
            // one first, and the restart lets go of the root and hands it
            // over to the close.
            raw.enqueue((ctx) async {}, key: 'x').whenFinished((_) {
              final started = grandchild = startGrandchild();
              started.cancel().ignore();
            });
            raw.controller.close().ignore();
          });
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          expect(grandchild, isNotNull);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _closed);
          expect(grandchild!.outcome, _parent);
          expect(_topReason(grandchild!), isA<ClosedCancelReason>());
        });
      });

      test('a cancellation of the leaf of a deep chain under a running job a '
          'call took in its section waits for the cascade once the job '
          'leaves it in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>.sync();
          final gate = Completer<void>();
          late SoloJob<void> leaf;
          Future<void> down(SoloContext<int, int> ctx, int depth) async {
            if (depth == 0) return gate.future;
            await Future<void>.value();
            final child = ctx.child<void>((ctx) => down(ctx, depth - 1));
            if (depth == 1) leaf = child;
            await ctx.run(child);
          }

          final root = raw.enqueue((ctx) async {
            down(ctx, 1500).ignore();
            await ctx.uncancellable(() => release.future);
            await ctx.abandonable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            release.complete();
            leaf.cancel().ignore();
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _all);
          expect(leaf.outcome, _parent);
        });
      });

      for (final fromHandler in [true, false]) {
        final where = fromHandler ? 'from a handler of the close' : 'after it';
        test('a running job behind its own deadline in a section ends with a '
            'cancelling close, cancelled $where, in a $kind', () {
          fakeAsync((async) {
            final raw = _raw(kind);
            final gate = Completer<void>();
            final root = raw.enqueue(
              (ctx) async {
                ctx.onDispose(() => _wait(100));
                ctx.uncancellable(() => _wait(50)).ignore();
                await _wait(20);
              },
              key: 'k',
              timeout: const Duration(milliseconds: 10),
            );
            if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
            async
              ..flushMicrotasks()
              ..elapse(const Duration(milliseconds: 15));
            raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
              if (fromHandler) root.cancel().ignore();
            });
            raw.controller.close().ignore();
            if (!fromHandler) root.cancel().ignore();
            gate.complete();
            async.elapse(const Duration(seconds: 1));
            expect(root.outcome, _closed);
          });
        });
      }

      test('the own deadline of a running job a close has lands as its '
          'section closes from a handler of the close in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>.sync();
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => release.future),
            key: 'k',
            timeout: const Duration(milliseconds: 10),
          );
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async
            ..flushMicrotasks()
            ..elapse(const Duration(milliseconds: 15));
          raw
              .enqueue((ctx) async {}, key: 'q')
              .whenFinished((_) => release.complete());
          raw.controller.close().ignore();
          gate.complete();
          async.elapse(const Duration(seconds: 1));
          expect(
            root.outcome,
            isA<Cancelled>().having(
              (cancelled) => cancelled.reason,
              'reason',
              isA<TimeoutCancelReason>(),
            ),
          );
        });
      });

      test('a running job behind its own deadline a restart hands over to a '
          'nested cancelAll is found, and ends with the cancelAll, in a '
          '$kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) async {
              ctx.onDispose(() => _wait(100));
              ctx.uncancellable(() => _wait(50)).ignore();
              await _wait(20);
            },
            key: 'k',
            timeout: const Duration(milliseconds: 10),
          );
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async
            ..flushMicrotasks()
            ..elapse(const Duration(milliseconds: 15));
          SoloJob<Object?>? found;
          raw.enqueue((ctx) async {}, key: 'k').whenFinished((_) {
            // Queued behind the new job of the restart: the cancelAll drops
            // that one first, and the restart hands the root over to it.
            raw.enqueue((ctx) async {}, key: 'x').whenFinished((_) {
              found = raw.lastJobWhere((job) => identical(job, root));
              root.cancel().ignore();
            });
            raw.controller.cancelAll(reason: const _AllReason()).ignore();
          });
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          gate.complete();
          async.elapse(const Duration(seconds: 1));
          expect(found, same(root));
          expect(root.outcome, _all);
        });
      });

      test('a rules cancel of a running job that holds back a timeout given '
          'by hand ends it at once under a cancelAll in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => gate.future),
            key: 'k',
            keepWhile: (state) => state == 0,
          );
          if (kind == 'pool') raw.enqueue((ctx) => gate.future, key: 'y');
          async.flushMicrotasks();
          root
              .cancel(
                reason: const TimeoutCancelReason(Duration(milliseconds: 10)),
              )
              .ignore();
          bool? cancelledAtOnce;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            raw.setState(1);
            cancelledAtOnce = root.isCancelled;
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          expect(cancelledAtOnce, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(root.outcome, _rejected);
        });
      });

      /// A root of key `k` that keeps its context in [onContext] and waits
      /// for [gate], and a second running job of a pool that stops at once.
      SoloJob<void> doomed(
        _Raw raw,
        Completer<void> gate,
        void Function(SoloContext<int, int> ctx) onContext,
      ) {
        final root = raw.enqueue((ctx) async {
          onContext(ctx);
          await ctx.abandonable(() => gate.future);
        }, key: 'k');
        if (kind == 'pool') {
          raw.enqueue((ctx) => ctx.abandonable(() => gate.future), key: 'y');
        }
        return root;
      }

      test('a run of a child that is not cancellable, under a running job a '
          'close is about to cancel, throws the cancellation of the job at '
          'once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          var childBodyRan = false;
          final child = raw.job(
            (ctx) async => childBodyRan = true,
            key: 'c',
            cancellable: false,
          );
          Object? thrown;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            try {
              rootCtx.run(child).ignore();
            } on Object catch (error) {
              thrown = error;
            }
          });
          var closed = false;
          raw.controller.close().then((_) => closed = true).ignore();
          expect(thrown, _closed);
          expect(child.outcome, _parent);
          expect(_notStarted(child), isTrue);
          expect(childBodyRan, isFalse);
          async.flushMicrotasks();
          expect(thrown, same(root.outcome));
          expect(_causeOf(child), same(root.outcome));
          expect(closed, isTrue);
        });
      });

      test(
        'a start of a child under a running job a close is about to '
        'cancel throws at once and leaves nothing to the zone in a $kind',
        () {
          final zone = <Object>[];
          Object? thrown;
          Outcome<void>? outcome;
          runZonedGuarded(() {
            fakeAsync((async) {
              final raw = _raw(kind);
              final gate = Completer<void>();
              late SoloContext<int, int> rootCtx;
              doomed(raw, gate, (ctx) => rootCtx = ctx);
              async.flushMicrotasks();
              final child = raw.job(
                (ctx) async {},
                key: 'c',
                cancellable: false,
              );
              raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
                try {
                  rootCtx.start(child);
                } on Object catch (error) {
                  thrown = error;
                }
              });
              raw.controller.close().ignore();
              async.flushMicrotasks();
              outcome = child.outcome;
            });
          }, (error, _) => zone.add(error));
          expect(thrown, _closed);
          expect(outcome, _parent);
          expect(zone, isEmpty);
        },
      );

      test('an each under a running job a close is about to cancel throws '
          "the close's cancellation and not one of its rules in a $kind", () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = raw.enqueue(
            (ctx) async {
              rootCtx = ctx;
              await ctx.abandonable(() => gate.future);
            },
            key: 'k',
            keepWhile: (state) => state == 0,
          );
          if (kind == 'pool') {
            raw.enqueue((ctx) => ctx.abandonable(() => gate.future), key: 'y');
          }
          async.flushMicrotasks();
          Object? thrown;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            // The keep rule cancels the root, and that waits for the close.
            raw.setState(1);
            try {
              rootCtx.each(Stream.value(1), (ctx, _) {});
            } on Object catch (error) {
              thrown = error;
            }
          });
          raw.controller.close().ignore();
          expect(thrown, _closed);
          async.flushMicrotasks();
          expect(root.outcome, _closed);
        });
      });

      test('a runAll under a running job a close is about to cancel turns '
          'every branch away and throws at once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          final first = raw.job((ctx) async {}, key: 'a', cancellable: false);
          final second = raw.job((ctx) async {}, key: 'b');
          Object? thrown;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            try {
              rootCtx.runAll([first, second]).ignore();
            } on Object catch (error) {
              thrown = error;
            }
          });
          raw.controller.close().ignore();
          expect(thrown, _closed);
          for (final branch in [first, second]) {
            expect(branch.outcome, _parent);
            expect(_notStarted(branch), isTrue);
          }
          async.flushMicrotasks();
          expect(_causeOf(first), same(root.outcome));
        });
      });

      test('a run of a child under a running job a cancelAll is about to '
          'cancel throws its cancellation at once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          final child = raw.job((ctx) async {}, key: 'c');
          Object? thrown;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            try {
              rootCtx.run(child).ignore();
            } on Object catch (error) {
              thrown = error;
            }
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          expect(thrown, _all);
          expect(child.outcome, _parent);
          expect(_notStarted(child), isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(thrown, same(root.outcome));
          expect(_causeOf(child), same(root.outcome));
        });
      });

      test('a run of a child under a running job a close took in its '
          'section, once the job leaves it, throws at once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final release = Completer<void>.sync();
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = raw.enqueue((ctx) async {
            rootCtx = ctx;
            await ctx.uncancellable(() => release.future);
            await ctx.abandonable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') {
            raw.enqueue((ctx) => ctx.abandonable(() => gate.future), key: 'y');
          }
          async.flushMicrotasks();
          final child = raw.job((ctx) async {}, key: 'c', cancellable: false);
          Object? thrown;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            release.complete();
            try {
              rootCtx.run(child).ignore();
            } on Object catch (error) {
              thrown = error;
            }
          });
          raw.controller.close().ignore();
          expect(thrown, _closed);
          async.flushMicrotasks();
          expect(thrown, same(root.outcome));
        });
      });

      test('a child under a grandchild of a running job a close is about to '
          'cancel is turned away with a chain of parent reasons, link by '
          'link, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> grandchildCtx;
          final root = raw.enqueue((ctx) async {
            await ctx.run(
              ctx.child<void>((ctx) async {
                await ctx.run(
                  ctx.child<void>((ctx) async {
                    grandchildCtx = ctx;
                    await ctx.abandonable(() => gate.future);
                  }),
                );
              }),
            );
          }, key: 'k');
          if (kind == 'pool') {
            raw.enqueue((ctx) => ctx.abandonable(() => gate.future), key: 'y');
          }
          async.flushMicrotasks();
          final child = raw.job((ctx) async {}, key: 'c', cancellable: false);
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            try {
              grandchildCtx.run(child).ignore();
            } on Cancelled {
              // Turned away.
            }
          });
          raw.controller.close().ignore();
          async.flushMicrotasks();
          // The grandchild's cancellation, then the child's, then the root's.
          final ofGrandchild = _causeOf(child)!;
          final ofChild = (ofGrandchild.reason as ParentCancelReason).cause!;
          expect(ofChild.reason, isA<ParentCancelReason>());
          expect(
            (ofChild.reason as ParentCancelReason).cause,
            same(root.outcome),
          );
        });
      });

      test('two children under a descendant of a running job a close is '
          'about to cancel are turned away with one cancellation, whose '
          "cause is the job's, in a $kind", () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> childCtx;
          final root = raw.enqueue((ctx) async {
            await ctx.run(
              ctx.child<void>((ctx) async {
                childCtx = ctx;
                await ctx.abandonable(() => gate.future);
              }),
            );
          }, key: 'k');
          if (kind == 'pool') {
            raw.enqueue((ctx) => ctx.abandonable(() => gate.future), key: 'y');
          }
          async.flushMicrotasks();
          final first = raw.job((ctx) async {}, key: 'a', cancellable: false);
          final second = raw.job((ctx) async {}, key: 'b', cancellable: false);
          final thrown = <Object>[];
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            for (final grandchild in [first, second]) {
              try {
                childCtx.run(grandchild).ignore();
              } on Object catch (error) {
                thrown.add(error);
              }
            }
          });
          raw.controller.close().ignore();
          expect(thrown, hasLength(2));
          expect(thrown.last, same(thrown.first));
          expect(_causeOf(first), same(thrown.first));
          expect(_causeOf(second), same(thrown.first));
          async.flushMicrotasks();
          expect(
            (_causeOf(first)!.reason as ParentCancelReason).cause,
            same(root.outcome),
          );
        });
      });

      test('the start rule of a child under a running job a close is about '
          'to cancel is not asked in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          var asked = false;
          final child = raw.job(
            (ctx) async {},
            key: 'c',
            canStart: (_) => asked = true,
          );
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            try {
              rootCtx.run(child).ignore();
            } on Cancelled {
              // Turned away.
            }
          });
          raw.controller.close().ignore();
          expect(asked, isFalse);
          expect(child.outcome, _parent);
          async.flushMicrotasks();
        });
      });

      test('a run of a child under a running job a restart hands over to a '
          "close throws the close's cancellation in a $kind", () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          final child = raw.job((ctx) async {}, key: 'c', cancellable: false);
          Object? thrown;
          raw.enqueue((ctx) async {}, key: 'k').whenFinished((_) {
            // Queued behind the new job of the restart: the close drops that
            // one first, and the restart hands the root over to the close.
            raw.enqueue((ctx) async {}, key: 'x').whenFinished((_) {
              try {
                rootCtx.run(child).ignore();
              } on Object catch (error) {
                thrown = error;
              }
            });
            raw.controller.close().ignore();
          });
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          expect(thrown, _closed);
          async.flushMicrotasks();
          expect(thrown, same(root.outcome));
        });
      });

      test('a child under a running job a restart holds starts in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          var ran = false;
          final child = raw.job(
            (ctx) async => ran = true,
            key: 'c',
            cancellable: false,
          );
          raw.enqueue((ctx) async {}, key: 'k').whenFinished((_) {
            rootCtx.run(child).ignore();
          });
          raw.enqueue((ctx) async {}, key: 'k', policy: Policy.restart);
          expect(ran, isTrue);
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a child under a running job in an uncancellable section a close '
          'has starts in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          raw.enqueue((ctx) async {
            rootCtx = ctx;
            await ctx.uncancellable(() => gate.future);
          }, key: 'k');
          if (kind == 'pool') {
            raw.enqueue((ctx) => ctx.abandonable(() => gate.future), key: 'y');
          }
          async.flushMicrotasks();
          var ran = false;
          final child = raw.job((ctx) async => ran = true, key: 'c');
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            rootCtx.run(child).ignore();
          });
          raw.controller.close().ignore();
          expect(ran, isTrue);
          gate.complete();
          async.flushMicrotasks();
        });
      });

      for (final inSection in [true, false]) {
        final what = inSection
            ? 'in an uncancellable section'
            : 'that is not cancellable';
        test('a child under a descendant $what of a running job a close is '
            'about to cancel starts in a $kind', () {
          fakeAsync((async) {
            final raw = _raw(kind);
            final resume = Completer<void>.sync();
            final gate = Completer<void>();
            late SoloContext<int, int> childCtx;
            Future<void> descendant(SoloContext<int, int> ctx) async {
              childCtx = ctx;
              await resume.future;
              await ctx.uncancellable(() => gate.future);
            }

            raw.enqueue((ctx) async {
              await ctx.run(
                inSection
                    ? ctx.child<void>(descendant)
                    : raw.job(
                        (ctx) async {
                          childCtx = ctx;
                          await gate.future;
                        },
                        key: 'd',
                        cancellable: false,
                      ),
              );
            }, key: 'k');
            if (kind == 'pool') {
              raw.enqueue(
                (ctx) => ctx.abandonable(() => gate.future),
                key: 'y',
              );
            }
            async.flushMicrotasks();
            var ran = false;
            final grandchild = raw.job((ctx) async => ran = true, key: 'g');
            raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
              resume.complete();
              childCtx.run(grandchild).ignore();
            });
            raw.controller.close().ignore();
            expect(ran, isTrue);
            gate.complete();
            async.flushMicrotasks();
          });
        });
      }

      test('a child turned away during a close says what one turned away '
          'after it says, and throws the same, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          doomed(raw, gate, (ctx) => rootCtx = ctx);
          async.flushMicrotasks();
          final lines = <String>[];
          var recording = false;
          // The core says the lines of a child turned away, not the queue.
          Job.debug = (said) {
            if (recording) lines.add(said);
          };
          addTearDown(() => Job.debug = null);
          Object? turnAway() {
            final child = raw.job((ctx) async {}, key: 'c', cancellable: false);
            recording = true;
            try {
              rootCtx.run(child).ignore();
            } on Object catch (error) {
              return error;
            } finally {
              recording = false;
            }
            return null;
          }

          Object? during;
          raw
              .enqueue((ctx) async {}, key: 'q')
              .whenFinished((_) => during = turnAway());
          raw.controller.close().ignore();
          final linesDuring = [...lines];
          lines.clear();
          final after = turnAway();
          expect(linesDuring, isNotEmpty);
          expect(linesDuring, lines);
          expect(during, same(after));
          async.flushMicrotasks();
        });
      });
    }
    test('a child whose start rule cancels it under a running job a restart '
        'has is turned down at once', () {
      fakeAsync((async) {
        final solo = _Solo();
        final resume = Completer<void>.sync();
        final gate = Completer<void>();
        var ran = false;
        late SoloJob<void> child;
        bool? endedAtOnce;
        solo.enqueue<int, void>((ctx) async {
          await resume.future;
          child = solo.job<int, void>(
            (ctx) async => ran = true,
            key: 'c',
            canStart: (_) {
              child.cancel().ignore();
              return true;
            },
          );
          ctx.run(child).ignore();
          endedAtOnce = child.isFinished;
          await ctx.abandonable(() => gate.future);
        }, key: 'k');
        async.flushMicrotasks();
        // From the line of a restart, which has no cancellation of its own
        // to turn the child away with: the start rule is asked.
        solo
            .enqueue<int, void>((ctx) async {}, key: 'k')
            .whenFinished((_) => resume.complete());
        solo.enqueue<int, void>(
          (ctx) async {},
          key: 'k',
          policy: Policy.restart,
        );
        gate.complete();
        async.flushMicrotasks();
        expect(endedAtOnce, isTrue);
        expect(ran, isFalse);
        expect(child.outcome, isA<Cancelled>());
      });
    });

    test('an overflow on the first running job still cancels the second '
        'after a cancelAll in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final treeGate = Completer<void>();
        final gate = Completer<void>();
        raw.enqueue((ctx) => _deep(ctx, 3000, treeGate.future), key: 'a');
        final r2 = raw.enqueue((ctx) => gate.future, key: 'b');
        async.flushMicrotasks();
        expect(raw.controller.cancelAll, throwsA(isA<StackOverflowError>()));
        expect(r2.isCancelled, isTrue);
        expect(raw.lastJobWhere((_) => true), isNull);
        treeGate.complete();
        gate.complete();
        async.flushMicrotasks();
      });
    });

    test('a close whose cascade overflows on a deep tree still cancels and '
        'waits for the job of the other lane', () {
      fakeAsync((async) {
        final lanes = _TwoLanes();
        final treeGate = Completer<void>();
        final gate = Completer<void>();
        lanes.a.enqueue<int, void>(
          (ctx) => _deep(ctx, 3000, treeGate.future),
          key: 'a',
        );
        final other = lanes.b.enqueue<int, void>(
          (ctx) => gate.future,
          key: 'b',
        );
        async.flushMicrotasks();
        expect(lanes.close, throwsA(isA<StackOverflowError>()));
        expect(other.isCancelled, isTrue);
        var closed = false;
        lanes.close().then((_) => closed = true).ignore();
        treeGate.complete();
        gate.complete();
        async.flushMicrotasks();
        expect(closed, isTrue);
      });
    });

    test('a key that throws as cancelAll clears the queue leaves both '
        'running jobs visible in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final gate = Completer<void>();
        final r1 = raw.enqueue((ctx) => gate.future, key: 'a');
        final r2 = raw.enqueue((ctx) => gate.future, key: 'b');
        async.flushMicrotasks();
        // Two jobs of the key: the removal of the first asks the key whether
        // a running job holds it before it touches the queue.
        final key = _HookKey('h');
        raw
          ..enqueue((ctx) async {}, key: key)
          ..enqueue((ctx) async {}, key: key);
        key.hooks.add(() => throw StateError('key'));
        expect(raw.controller.cancelAll, throwsA(isA<StateError>()));
        expect(raw.lastJobWhere((job) => identical(job, r1)), same(r1));
        expect(raw.lastJobWhere((job) => identical(job, r2)), same(r2));
        gate.complete();
        async.flushMicrotasks();
      });
    });

    test('the first error of a call comes out, not a later one, in a '
        'pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final gate = Completer<void>();
        raw
          ..enqueue((ctx) => gate.future, key: 'a')
          ..enqueue((ctx) => gate.future, key: 'b');
        async.flushMicrotasks();
        final first = _HookKey('first');
        final second = _HookKey('second');
        late final SoloJob<void> j2;
        raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
          // Asked of a job the clear has: it waits for the clear to let go
          // of it, and the removal it makes then throws.
          j2.cancel().ignore();
        });
        // Two jobs of each key, as above.
        raw
          ..enqueue((ctx) async {}, key: first)
          ..enqueue((ctx) async {}, key: first);
        j2 = raw.enqueue((ctx) async {}, key: second);
        raw.enqueue((ctx) async {}, key: second);
        first.hooks.add(() => throw StateError('first'));
        second.hooks.add(() => throw StateError('second'));
        expect(
          raw.queue.clear,
          throwsA(
            isA<StateError>().having((e) => e.message, 'message', 'first'),
          ),
        );
        gate.complete();
        async.flushMicrotasks();
      });
    });
    test('a group a thrown key lets go of starts once its interval is '
        'over, not one interval later, in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final started = <List<int>>[];
        final key = _HookKey('k');
        final accumulator = raw.collect(
          started.add,
          key: key,
          timing: _throttle,
        );
        // Both places taken by other keys: the jobs of the key wait for a
        // place, the first of them a candidate for the next one.
        final gate = Completer<void>();
        raw
          ..enqueue((ctx) => gate.future, key: 'a')
          ..enqueue((ctx) => gate.future, key: 'b');
        async.flushMicrotasks();
        // The first job the clear removes, ahead of the group.
        raw.enqueue((ctx) async {}, key: key).whenFinished((_) {
          accumulator.add(2);
          // Asked as the removal of the group, a candidate with the job of
          // `[2]` behind it, looks for a running job of the key.
          key.hooks.add(() => throw StateError('key'));
        });
        accumulator.add(1);
        // The interval of `[1]` is over: it waits for a place only.
        async.elapse(const Duration(milliseconds: 150));
        expect(raw.queue.clear, throwsA(isA<StateError>()));
        gate.complete();
        async.flushMicrotasks();
        expect(started, [
          [1],
        ]);
        async.elapse(const Duration(seconds: 1));
      });
    });

    for (final kind in _kinds) {
      test('a descendant the cascade of its parent reaches as the call lets '
          'go of them ends with that cascade, not with a cancel asked of it '
          'after, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final resume = Completer<void>.sync();
          final gate = Completer<void>();
          late ChildJob<void> child;
          late ChildJob<void> leaf;
          final root = raw.enqueue((ctx) async {
            child = ctx.child<void>((ctx) async {
              leaf = ctx.child<void>((ctx) async {
                ctx.onCancel(() {
                  if (!gate.isCompleted) gate.complete();
                });
                await gate.future;
              });
              await ctx.run(leaf);
            });
            ctx.run(child).ignore();
            await resume.future;
            await ctx.uncancellable(() => gate.future);
          }, key: 'k');
          async.flushMicrotasks();
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            // The root holds back the close: the cancels below wait for
            // the close to let go of the child and the leaf, in that order.
            resume.complete();
            child.cancel().ignore();
            leaf.cancel().ignore();
          });
          raw.controller.close().ignore();
          async.flushMicrotasks();
          expect(child.outcome, _manual);
          expect(leaf.outcome, _parent);
          expect(root.outcome, _closed);
        });
      });
    }

    test('a group a thrown key lets go of behind one the call removed starts '
        'once a place is free, not one interval later, in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final started = <String>[];
        final accumulator = raw.collect(
          (events) => started.add('$events@${async.elapsed.inMilliseconds}'),
          key: 'k',
          timing: _throttle,
          policy: AccumulationPolicy.adjacent,
        );
        final gate = Completer<void>();
        raw
          ..enqueue((ctx) => gate.future, key: 'a')
          ..enqueue((ctx) => gate.future, key: 'b');
        async.flushMicrotasks();
        // Both groups are hidden as the first job is removed: `[3]` is the
        // first one after them only if the call removes both.
        raw
            .enqueue((ctx) async {}, key: 'x')
            .whenFinished((_) => accumulator.add(3));
        accumulator.add(1);
        // Two jobs of the key between the groups: the removal of the first
        // asks the key whether a running job holds it, and throws, before
        // it touches the queue. `[2]` stays.
        final key = _HookKey('y');
        raw
          ..enqueue((ctx) async {}, key: key)
          ..enqueue((ctx) async {}, key: key);
        accumulator.add(2);
        async.elapse(const Duration(milliseconds: 150));
        key.hooks.add(() => throw StateError('key'));
        expect(raw.queue.clear, throwsA(isA<StateError>()));
        gate.complete();
        async.flushMicrotasks();
        expect(started, ['[2]@150']);
        async.elapse(const Duration(milliseconds: 100));
        expect(started, ['[2]@150', '[3]@250']);
        async.elapse(const Duration(seconds: 1));
      });
    });

    test('a timer that does not start as a call lets go of a group keeps '
        'none of the jobs after it, and the first error comes out, in a '
        'pool', () {
      fakeAsync((async) {
        var refuse = false;
        runZoned(
          () {
            final raw = _raw('pool');
            final accumulator = raw.collect(
              (events) {},
              key: 'k',
              timing: _throttle,
            );
            final gate = Completer<void>();
            final root = raw.enqueue((ctx) => gate.future, key: 'a');
            raw.enqueue((ctx) => gate.future, key: 'b');
            async.flushMicrotasks();
            late final SoloJob<Object?> group;
            raw.enqueue((ctx) async {}, key: 'x').whenFinished((_) {
              // `[3]` waits for the hidden group; the cancel of the group
              // waits for the call to let go of it, and its removal then
              // starts the interval of `[3]`, which the zone refuses.
              accumulator.add(3);
              group.cancel().ignore();
              refuse = true;
            });
            final key = _HookKey('y');
            raw
              ..enqueue((ctx) async {}, key: key)
              ..enqueue((ctx) async {}, key: key);
            accumulator.add(1);
            group = raw.lastJobWhere((job) => job.isQueued)!;
            // The interval of `[1]` is over: `[3]` starts one of its own.
            async.elapse(const Duration(milliseconds: 150));
            key.hooks.add(() => throw StateError('key'));
            expect(
              raw.controller.cancelAll,
              throwsA(
                isA<StateError>().having((e) => e.message, 'message', 'key'),
              ),
            );
            refuse = false;
            root.cancel().ignore();
            async.flushMicrotasks();
            expect(root.isCancelled, isTrue);
            gate.complete();
            async.elapse(const Duration(seconds: 1));
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              if (refuse) throw StateError('timer');
              return parent.createTimer(zone, duration, callback);
            },
          ),
        );
      });
    });

    test('the rules cancel of a running job in a section a cancelAll has is '
        'made before the next running job hears of the call in a pool', () {
      fakeAsync((async) {
        final raw = _raw('pool');
        final gate = Completer<void>();
        final first = raw.enqueue(
          (ctx) => ctx.uncancellable(() => gate.future),
          key: 'a',
          keepWhile: (state) => state == 0,
        );
        bool? firstCancelled;
        raw.enqueue((ctx) async {
          ctx.onCancel(() => firstCancelled = first.isCancelled);
          await gate.future;
        }, key: 'b');
        async.flushMicrotasks();
        // The keep rule of the first job fails while the cancelAll has it:
        // the cancel of the rule waits for the cancelAll to let go of it,
        // just before the cancelAll asks the second job.
        raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
          raw.setState(1);
        });
        raw.controller.cancelAll().ignore();
        expect(firstCancelled, isTrue);
        gate.complete();
        async.flushMicrotasks();
        expect(first.outcome, _rejected);
      });
    });

    for (final kind in _kinds) {
      test('a child of a running job in an uncancellable section is not the '
          "cancelAll's: a cancel of it from the finish handler of a job the "
          'cancelAll removes ends it at once in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child<void>((ctx) {
              final done = Completer<void>();
              ctx.onCancel(done.complete);
              return done.future;
            });
            ctx.run(child).ignore();
            await ctx.uncancellable(() => gate.future);
          }, key: 'k');
          async.flushMicrotasks();
          bool? cancelledAtOnce;
          raw.enqueue((ctx) async {}, key: 'q').whenFinished((_) {
            child.cancel().ignore();
            cancelledAtOnce = child.isCancelled;
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          expect(cancelledAtOnce, isTrue);
          gate.complete();
          async.flushMicrotasks();
          expect(child.outcome, _manual);
          expect(root.outcome, _all);
        });
      });
    }

    for (final leaving in [true, false]) {
      final moved = leaving ? 'left' : 'entered';
      final found = leaving ? 'is not found' : 'is found';
      test('a running job handed over to a cancelAll once it $moved an '
          'uncancellable section $found by a lookup while the cancelAll has '
          'it', () {
        fakeAsync((async) {
          final solo = _Solo();
          final resume = Completer<void>.sync();
          final gate = Completer<void>.sync();
          final hold = Completer<void>();
          final root = solo.enqueue<int, void>((ctx) async {
            if (!leaving) await resume.future;
            await ctx.uncancellable(() => gate.future);
            await hold.future;
          }, key: 'k');
          async.flushMicrotasks();
          // Removed by the cancelAll, ahead of the new job of the restart:
          // the running job moves between the cancelAll asking for it and
          // the restart letting go of it.
          solo.enqueue<int, void>((ctx) async {}, key: 'x').whenFinished((_) {
            leaving ? gate.complete() : resume.complete();
          });
          // Removed by the restart: the cancelAll waits for the running job
          // the restart has.
          solo
              .enqueue<int, void>((ctx) async {}, key: 'k')
              .whenFinished(
                (_) => solo.cancelAll(reason: const _AllReason()).ignore(),
              );
          bool? lookedUp;
          final replacement = solo.job<int, void>((ctx) async {}, key: 'k')
            ..whenFinished((_) {
              lookedUp =
                  solo.lastJobWhere((job) => identical(job, root)) != null;
            });
          solo.enqueueJob(replacement, policy: Policy.restart);
          expect(replacement.outcome, _all);
          expect(lookedUp, !leaving);
          if (!gate.isCompleted) gate.complete();
          hold.complete();
          async.flushMicrotasks();
          expect(root.outcome, _all);
        });
      });
    }

    for (final kind in _kinds) {
      test('a cancel that names the parent as its reason with another cause, '
          'made of a child from the onCancel of a sibling the cascade of a '
          'close reaches first, waits for the cascade in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          const cause = Cancelled.by(reason: ManualCancelReason());
          late SoloJob<void> child;
          final root = raw.enqueue((ctx) async {
            child = ctx.child((ctx) => gate.future);
            final ran = ctx.run(child);
            // Started after [child], so the cascade reaches it first: the
            // parent is cancelled already, with another cancellation.
            final sibling = ctx.child<void>((ctx) async {
              ctx.onCancel(
                () => child
                    .cancel(reason: const ParentCancelReason(cause: cause))
                    .ignore(),
              );
              await gate.future;
            });
            await Future.wait([ran, ctx.run(sibling)]);
          }, key: 'k');
          async.flushMicrotasks();
          raw.controller.close().ignore();
          gate.complete();
          async.flushMicrotasks();
          expect(
            child.outcome,
            isA<Cancelled>().having(
              (cancelled) => cancelled.reason,
              'reason',
              isA<ParentCancelReason>().having(
                (reason) => reason.cause,
                'cause',
                _closed,
              ),
            ),
          );
          expect(root.outcome, _closed);
        });
      });
    }

    for (final kind in _kinds) {
      test('a group created while the only queued group is removed waits '
          'its interval from the add in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final started = <List<int>>[];
          final accumulator = raw.collect(
            started.add,
            key: 'k',
            timing: _throttle,
          );
          final gate = Completer<void>();
          raw.enqueue((ctx) => gate.future, key: 'k');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'k')
              .whenFinished((_) => accumulator.add(2));
          accumulator.add(1);
          async.elapse(const Duration(milliseconds: 150));
          raw.queue.clear();
          gate.complete();
          async.elapse(const Duration(milliseconds: 99));
          expect(started, isEmpty);
          async.elapse(const Duration(milliseconds: 1));
          expect(started, [
            [2],
          ]);
        });
      });
    }
    for (final kind in _kinds) {
      test('the pending of a cancelling close names a queued job another '
          'call has and the close waits for, until that call ends it, in a '
          '$kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final first = owner.enqueueJob(
            owner.make('first', canStart: (state) => false),
          );
          final second = owner.enqueueJob(
            owner.make('second', canStart: (state) => false),
          );
          SoloPending? seen;
          var closed = false;
          first.whenFinished((_) {
            owner.controller.close().then((_) => closed = true).ignore();
            seen = owner.pending();
          });
          owner.controller.cancelAll().ignore();
          expect(seen, isNotNull);
          expect(_jobsOf(seen), [second]);
          expect('$seen', contains('closing, 1 queued, ended by another call'));
          expect(second.isFinished, isTrue);
          expect(owner.pending(), isNull);
          async.flushMicrotasks();
          expect(closed, isTrue);
        });
      });
    }
    for (final kind in _kinds) {
      test('the pending of a cancelling close names a queued job another '
          'call has and the close waits for beside the running job it '
          'cancels, in a $kind', () {
        fakeAsync((async) {
          final owner = _owner(kind);
          final gate = Completer<void>();
          final running = owner.enqueueJob(
            owner.make('running', body: () => gate.future),
          );
          async.flushMicrotasks();
          final first = owner.enqueueJob(owner.make('first'));
          final second = owner.enqueueJob(owner.make('second'));
          SoloPending? seen;
          first.whenFinished((_) {
            owner.controller.close().ignore();
            seen = owner.pending();
          });
          owner.controller.cancelAll().ignore();
          expect(_jobsOf(seen), [second]);
          expect(_jobsOf(owner.pending()), isEmpty);
          gate.complete();
          async.flushMicrotasks();
          expect(running.isFinished, isTrue);
          expect(owner.pending(), isNull);
        });
      });
    }
  });

  group('the claim of a call and the code a refusal runs', () {
    for (final kind in _kinds) {
      test('a group a call turns away at once starts no branch when the '
          'first one it turns away opens a section of the parent, in a '
          '$kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final hold = Completer<void>();
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          raw.enqueue((ctx) async {
            rootCtx = ctx;
            await ctx.abandonable(() => gate.future);
          }, key: 'root');
          async.flushMicrotasks();
          var lastRan = false;
          final first = raw.job((ctx) async {}, key: 'a');
          final last = raw.job(
            (ctx) async {
              lastRan = true;
              await gate.future;
            },
            key: 'b',
            cancellable: false,
          );
          first.whenFinished(
            (_) => rootCtx.uncancellable(() => hold.future).ignore(),
          );
          Object? thrown;
          raw.enqueue((_) async {}, key: 'root').whenFinished((_) {
            try {
              rootCtx.runAll([first, last]).ignore();
            } on Object catch (error) {
              thrown = error;
            }
          });
          raw.controller.close().ignore();
          hold.complete();
          async.flushMicrotasks();
          expect(thrown, isA<Cancelled>());
          expect(lastRan, isFalse);
          expect(_causeOf(last), same(thrown));
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a group a call refuses midway turns the rest away when the one '
          'refused opens a section of the parent, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final section = Completer<void>.sync();
          final again = Completer<void>();
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          final root = raw.enqueue((ctx) async {
            rootCtx = ctx;
            await ctx.uncancellable(() => section.future);
            await ctx.abandonable(() => gate.future);
          }, key: 'root');
          async.flushMicrotasks();
          final first = raw.job((ctx) async {
            section.complete();
            await ctx.abandonable(() => gate.future);
          }, key: 'a');
          final refused = raw.job((ctx) async {}, key: 'b');
          final last = raw.job((ctx) async {}, key: 'c');
          refused.whenFinished(
            (_) => rootCtx.uncancellable(() => again.future).ignore(),
          );
          Object? failure;
          raw.enqueue((ctx) async {}, key: 'root').whenFinished((_) {
            rootCtx
                .runAll([first, refused, last])
                .then<void>(
                  (_) {},
                  onError: (Object error) {
                    failure = error;
                  },
                );
          });
          raw.controller.close().ignore();
          again.complete();
          gate.complete();
          async.flushMicrotasks();
          expect(root.isFinished, isTrue);
          expect(failure, isA<Cancelled>());
          expect(last.isFinished, isTrue, reason: 'no handle left waiting');
          expect(_causeOf(last), same(failure));
        });
      });

      test('a child whose start rule closes the section of a running job a '
          'close has taken is turned away, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final hold = Completer<void>.sync();
          final gate = Completer<void>();
          late SoloContext<int, int> rootCtx;
          raw.enqueue((ctx) async {
            rootCtx = ctx;
            await ctx.uncancellable(() => hold.future);
            await ctx.abandonable(() => gate.future);
          }, key: 'root');
          async.flushMicrotasks();
          var ran = false;
          final child = raw.job(
            (_) async {
              ran = true;
              await gate.future;
            },
            key: 'late',
            cancellable: false,
            canStart: (_) {
              hold.complete();
              return true;
            },
          );
          Object? thrown;
          raw.enqueue((_) async {}, key: 'root').whenFinished((_) {
            try {
              rootCtx.start(child);
            } on Cancelled catch (error) {
              thrown = error;
            }
          });
          var closed = false;
          raw.controller.close().then((_) => closed = true);
          async.flushMicrotasks();
          expect(ran, isFalse);
          expect(thrown, isA<Cancelled>());
          expect(closed, isTrue, reason: 'nothing left to wait for');
          gate.complete();
          async.flushMicrotasks();
        });
      });

      test('a running job whose body lets out the refusal of its child ends '
          'with the cancellation of the call, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final resume = Completer<void>.sync();
          final child = raw.job((_) async {}, key: 'late');
          Object? thrown;
          final root = raw.enqueue((ctx) async {
            await resume.future;
            try {
              ctx.start(child);
            } on Cancelled catch (error) {
              thrown = error;
              rethrow;
            }
          }, key: 'root');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'root')
              .whenFinished((_) => resume.complete());
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          async.flushMicrotasks();
          expect(thrown, isA<Cancelled>());
          expect(root.outcome, same(thrown));
          final top = (root.outcome! as Cancelled).stackTrace
              .toString()
              .split('\n')
              .first;
          expect(top, contains('SoloController.cancelAll'));
        });
      });

      test('a body that lets out the refusal of a child whose end opens a '
          'section of the root ends with it, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final resume = Completer<void>.sync();
          final hold = Completer<void>();
          final child = raw.job((_) async {}, key: 'late');
          late SoloContext<int, int> rootCtx;
          child.whenFinished(
            (_) => rootCtx.uncancellable(() => hold.future).ignore(),
          );
          Object? thrown;
          final root = raw.enqueue((ctx) async {
            rootCtx = ctx;
            await resume.future;
            try {
              ctx.start(child);
            } on Cancelled catch (error) {
              thrown = error;
              rethrow;
            }
          }, key: 'root');
          async.flushMicrotasks();
          raw
              .enqueue((ctx) async {}, key: 'root')
              .whenFinished((_) => resume.complete());
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          async.flushMicrotasks();
          hold.complete();
          async.flushMicrotasks();
          expect(thrown, isA<Cancelled>());
          expect(root.outcome, same(thrown));
          final top = (root.outcome! as Cancelled).stackTrace
              .toString()
              .split('\n')
              .first;
          expect(top, contains('SoloController.cancelAll'));
        });
      });

      test('a rule that cancels a running job behind its own deadline from '
          'the finish of a job a cancelAll removes wins over the deadline, '
          'in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final hold = Completer<void>.sync();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => hold.future),
            key: 'root',
            timeout: const Duration(milliseconds: 3),
            keepWhile: (state) => state == 0,
          );
          async.elapse(const Duration(milliseconds: 10));
          raw.enqueue((ctx) async {}, key: 'root').whenFinished((_) {
            raw.setState(1);
            hold.complete();
          });
          raw.controller.cancelAll(reason: const _AllReason()).ignore();
          async.flushMicrotasks();
          expect((root.outcome! as Cancelled).reason, isA<RulesCancelReason>());
        });
      });

      for (final deadline in [false, true]) {
        test('a rule that cancels a running job a cancelAll took in its '
            'section cancels it while the handler still runs, '
            '${deadline ? 'behind' : 'without'} a deadline, in a $kind', () {
          fakeAsync((async) {
            final raw = _raw(kind);
            final hold = Completer<void>.sync();
            final root = raw.enqueue(
              (ctx) => ctx.uncancellable(() => hold.future),
              key: 'root',
              timeout: deadline ? const Duration(milliseconds: 3) : null,
              keepWhile: (state) => state == 0,
            );
            async.elapse(const Duration(milliseconds: 10));
            bool? cancelledInHandler;
            raw.enqueue((ctx) async {}, key: 'root').whenFinished((_) {
              raw.setState(1);
              cancelledInHandler = root.isCancelled;
              hold.complete();
            });
            raw.controller.cancelAll(reason: const _AllReason()).ignore();
            async.flushMicrotasks();
            expect(cancelledInHandler, isTrue);
            expect(
              (root.outcome! as Cancelled).reason,
              isA<RulesCancelReason>(),
            );
          });
        });
      }

      test('a deadline lands when a handed-over root leaves its section, in '
          'a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final hold = Completer<void>.sync();
          final root = raw.enqueue(
            (ctx) => ctx.uncancellable(() => hold.future),
            key: 'root',
            timeout: const Duration(milliseconds: 3),
          );
          async.elapse(const Duration(milliseconds: 10));
          raw.enqueue((ctx) async {}, key: 'root').whenFinished((_) {
            raw
                .enqueue((ctx) async {}, key: 'q')
                .whenFinished((_) => hold.complete());
            raw.controller.cancelAll(reason: const _AllReason()).ignore();
          });
          raw.enqueue((ctx) async {}, key: 'root', policy: Policy.restart);
          async.flushMicrotasks();
          expect(
            (root.outcome! as Cancelled).reason,
            isA<TimeoutCancelReason>(),
          );
        });
      });

      test('the cancellation of a running job a cancelAll takes points its '
          'stack trace at the cancelAll, in a $kind', () {
        fakeAsync((async) {
          final raw = _raw(kind);
          final gate = Completer<void>();
          final root = raw.enqueue(
            (ctx) => ctx.abandonable(() => gate.future),
            key: 'root',
          );
          async.flushMicrotasks();
          raw.controller.cancelAll().ignore();
          async.flushMicrotasks();
          final top = (root.outcome! as Cancelled).stackTrace
              .toString()
              .split('\n')
              .first;
          expect(top, contains('SoloController.cancelAll'));
        });
      });
    }
  });

  group('a pass of the pump run from inside a pass', () {
    for (final kind in _kinds) {
      for (final window in ['drop line', 'start rule']) {
        test('a job behind one whose $window flushes the microtasks starts '
            'alone in a $kind', () {
          fakeAsync((async) {
            final (enqueue, wake) = _pumpTarget(kind);
            final starts = <String>[];
            final gate = Completer<void>();
            var nested = false;
            void flush() {
              nested = true;
              wake();
              async.flushMicrotasks();
            }

            Solo.debug = (line) {
              if (window != 'drop line' ||
                  nested ||
                  !line.contains('drop Job(a)')) {
                return;
              }
              flush();
            };
            final a = enqueue(
              'a',
              () async => starts.add('a'),
              canStart: (_) {
                if (window == 'drop line') return false;
                if (!nested) flush();
                return true;
              },
            );
            Future<void> waits(String name) async {
              starts.add(name);
              await gate.future;
            }

            final b = enqueue('b', () => waits('b'));
            final c = enqueue('c', () => waits('c'));
            async.flushMicrotasks();
            Solo.debug = null;
            expect(starts, [if (window == 'start rule') 'a', 'b']);
            expect(b.isFinished, isFalse);
            gate.complete();
            async.flushMicrotasks();
            expect(starts, [if (window == 'start rule') 'a', 'b', 'c']);
            expect(a.isFinished, isTrue);
            expect(c.outcome, isA<Done<void>>());
          });
        });
      }
    }

    test('a pass that throws after code it calls asked for the pump leaves '
        'the pump working', () {
      final errors = <Object>[];
      late SoloJob<void> wake;
      var wokenDone = false;
      var laterDone = false;
      final trap = _Trap();
      runZonedGuarded(
        () {
          fakeAsync((async) {
            final controller = _PoolThenLane();
            final other = controller.other;
            var nested = false;
            controller.p
              ..enqueue<int, void>(
                (ctx) async {},
                canStart: (_) {
                  if (!nested) {
                    nested = true;
                    wake = other.enqueue<int, void>((ctx) async {});
                    async.flushMicrotasks();
                  }
                  return false;
                },
              )
              // Taken after the one above, in the same step: the pool asks
              // the key as it takes the job, outside any guard.
              ..enqueue<int, void>((ctx) async {}, key: _ArmedKey(trap));
            trap.armed = true;
            async.flushMicrotasks();
            wokenDone = wake.isFinished;
            final later = other.enqueue<int, void>((ctx) async {});
            async.flushMicrotasks();
            laterDone = later.isFinished;
          });
        },
        (error, stackTrace) {
          errors.add(error);
          trap.armed = false;
        },
      );
      expect(errors, [isA<StateError>()]);
      expect(wokenDone, isTrue);
      expect(laterDone, isTrue);
    });

    for (final pool in [false, true]) {
      final kind = pool ? 'pool' : 'lane';
      test('a job queued in a $kind the pass has gone by, from a line that '
          'flushes the microtasks, starts after the pass', () {
        fakeAsync((async) {
          final controller = _QAndOther(pool: pool);
          late SoloJob<void> queued;
          bool? endedInTheLine;
          var nested = false;
          Solo.debug = (line) {
            if (nested || !line.contains('drop Job(a)')) return;
            nested = true;
            queued = controller.q.enqueue<int, void>((ctx) async {});
            async.flushMicrotasks();
            endedInTheLine = queued.isFinished;
          };
          controller.other.enqueue<int, void>(
            (ctx) async {},
            describe: () => 'a',
            canStart: (_) => false,
          );
          async.flushMicrotasks();
          Solo.debug = null;
          expect(endedInTheLine, isFalse);
          expect(queued.outcome, isA<Done<void>>());
        });
      });

      test('a group waiting in a $kind whose line flushes the microtasks is '
          'said once', () {
        final lines = _lines((async, lines) {
          final controller = _QAndOther(pool: pool);
          var nested = false;
          Solo.debug = (line) {
            lines.add(line);
            if (nested || line != 'q: queue has no ready jobs') return;
            nested = true;
            controller.other.enqueue<int, void>((ctx) async {});
            async.flushMicrotasks();
          };
          controller.q
              .collect<int, int, void>(
                key: 'g',
                timing: AccumulationTiming.debounce(
                  const Duration(milliseconds: 10),
                ),
                (ctx, events) async {},
              )
              .add(1);
          async.flushMicrotasks();
          Solo.debug = lines.add;
          async.flushTimers();
        });
        expect(lines.where((l) => l == 'q: queue has no ready jobs'), [
          'q: queue has no ready jobs',
        ]);
      });
    }
  });
}
