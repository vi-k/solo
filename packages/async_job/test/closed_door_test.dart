@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:async_job/async_job.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'support/delay.dart';

/// The calls an action the body walked away from may make next, each the
/// way a helper with a retry would.
final Map<String, Future<void> Function(JobContext ctx)> _doors = {
  'join': (ctx) => ctx.join(() async {}),
  'pause': (ctx) => ctx.pause(const Duration(milliseconds: 1)),
  'abandonable': (ctx) => ctx.abandonable(() async {}),
  'uncancellable': (ctx) => ctx.uncancellable(() async {}),
  'run': (ctx) => ctx.run(Job.deferred<void>((child) async {})),
  'runAll': (ctx) => ctx.runAll<void>([Job.deferred<void>((child) async {})]),
};

/// Runs [build] in a zone of its own and returns what reached that zone.
List<Object> _zoneErrors(void Function(FakeAsync async) build) {
  final errors = <Object>[];
  fakeAsync((async) {
    runZonedGuarded(() => build(async), (error, stackTrace) {
      errors.add(error);
    });
    async.flushTimers();
  });
  return errors;
}

void main() {
  group('a call of an action the body walked away from, after the '
      'cancellation, reaches no one', () {
    for (final MapEntry(key: name, value: call) in _doors.entries) {
      test('$name, once the job has finished', () {
        Object? thrown;
        late Job<void> job;
        final errors = _zoneErrors((async) {
          job = Job<void>(
            (ctx) => ctx.abandonable(() async {
              await delay(20);
              try {
                await call(ctx);
              } on Object catch (error) {
                thrown = error;
                rethrow;
              }
            }),
          );
          async.elapse(const Duration(milliseconds: 5));
          job.cancel().ignore();
        });

        expect(job.outcome, isA<Cancelled>());
        expect(thrown, isA<StateError>());
        expect(errors, isEmpty);
      });

      test('$name, while the job cleans up after its body', () {
        Object? thrown;
        late Job<void> job;
        final errors = _zoneErrors((async) {
          job = Job<void>((ctx) async {
            ctx.onDispose(() => delay(50));
            await ctx.abandonable(() async {
              await delay(20);
              try {
                await call(ctx);
              } on Object catch (error) {
                thrown = error;
                rethrow;
              }
            });
          });
          async.elapse(const Duration(milliseconds: 5));
          job.cancel().ignore();
          async.elapse(const Duration(milliseconds: 30));
          expect(job.isFinished, isFalse, reason: 'still in the cleanup');
        });

        expect(job.outcome, isA<Cancelled>());
        expect(thrown, isA<StateError>());
        expect(errors, isEmpty);
      });
    }

    for (final name in ['run', 'runAll']) {
      test('$name, while the job waits for a child after its body', () {
        Object? thrown;
        late Job<void> job;
        final errors = _zoneErrors((async) {
          job = Job<void>((ctx) async {
            ctx.start(
              Job.deferred<void>(
                (child) => child.uncancellable(() => delay(50)),
              ),
            );
            await ctx.abandonable(() async {
              await delay(20);
              try {
                await _doors[name]!(ctx);
              } on Object catch (error) {
                thrown = error;
                rethrow;
              }
            });
          });
          async.elapse(const Duration(milliseconds: 5));
          job.cancel().ignore();
          async.elapse(const Duration(milliseconds: 30));
          expect(job.isFinished, isFalse, reason: 'the child holds it');
        });

        expect(job.outcome, isA<Cancelled>());
        expect(
          thrown,
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('has ended its body'),
          ),
        );
        expect(errors, isEmpty);
      });
    }
  });

  group('stays loud', () {
    test('a closed door of unattended work on a job that ended Done', () {
      final errors = _zoneErrors((async) {
        Job<void>((ctx) async {
          ctx.unattended(() async {
            await delay(20);
            await ctx.join(() async {});
          });
        });
      });

      expect(errors, [isA<StateError>()]);
    });

    test('a registration on a cancelled job that has finished', () {
      final errors = _zoneErrors((async) {
        final job = Job<void>(
          (ctx) => ctx.abandonable(() async {
            await delay(20);
            ctx.onDispose(() {});
          }),
        );
        async.elapse(const Duration(milliseconds: 5));
        job.cancel().ignore();
      });

      expect(errors, [
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('cannot register a cleanup'),
        ),
      ]);
    });

    test('a closed door of another job', () {
      final errors = _zoneErrors((async) {
        late JobContext otherContext;
        final other = Job<void>((ctx) async => otherContext = ctx);
        async.flushMicrotasks();
        expect(other.isFinished, isTrue);
        final job = Job<void>(
          (ctx) => ctx.abandonable(() async {
            await delay(20);
            await otherContext.join(() async {});
          }),
        );
        async.elapse(const Duration(milliseconds: 5));
        job.cancel().ignore();
      });

      expect(errors, [
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('has already finished, cannot join'),
        ),
      ]);
    });

    test('a disposer that waits through the context', () {
      final errors = _zoneErrors((async) {
        final job = Job<void>((ctx) async {
          ctx.onDispose(() => ctx.join(() async {}));
          await ctx.pause(const Duration(seconds: 1));
        });
        async.elapse(const Duration(milliseconds: 5));
        job.cancel().ignore();
      });

      expect(errors, [isA<StateError>()]);
    });
  });
}
