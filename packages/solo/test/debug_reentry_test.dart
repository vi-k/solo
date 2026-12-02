// A call of the API made by a `Solo.debug` callback from a line in the
// middle of another call: the outer call has done what the nested one reads
// before it says the line.
@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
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
  SoloJob<void> Function(SoloJob<void> job, {Policy policy}) enqueueJob,
  SoloQueue queue,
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
        enqueueJob: (job, {policy = Policy.sequential}) =>
            lanes.q.enqueueJob(job, policy: policy),
        queue: lanes.q.queue,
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

/// The kinds [_target] makes.
const _kinds = ['Solo', 'lane', 'pool'];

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
  });
}
