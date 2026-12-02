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

/// The outcome of a job that a policy replaced.
final _replaced = isA<Cancelled>().having(
  (c) => c.reason,
  'reason',
  isA<ReplacedCancelReason>(),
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
}
