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
}
