import 'dart:async';
import 'dart:math';

import 'package:async_job/async_job.dart';
import 'package:test/test.dart';

import 'support/probe_job.dart';

void main() {
  group('a registration leaves without a search', () {
    // A clock, and not the timeout: everything here ends in microtasks, and
    // no timer of the runner gets a turn until it is over. Measured on
    // 20 000 with the callbacks in a list searched on every removal: 0.9 s,
    // 2.3 s and 5.8 s, test by test; with a chain, under 0.1 s each.
    //
    // A bound in milliseconds does not hold on a shared machine: under the
    // load of other sessions the chain once took 763 ms. So each test sets
    // its work against the same work without the registrations, run in turn
    // with it, and takes the best of five runs of each: the machine of the
    // moment slows both, and a stall in one run does not count. Measured,
    // a chain costs at most 10 times the reference, and a removal that
    // walks the chain from the wrong end 380 to 1800 times.
    const count = 20000;
    const bound = 50;

    // The work of [run] over the reference work of [plain], best of five.
    Future<double> slowdown(
      Future<int> Function() run,
      Future<int> Function() plain,
    ) async {
      var best = 1 << 62;
      var bestPlain = 1 << 62;
      for (var i = 0; i < 5; i++) {
        bestPlain = min(bestPlain, await plain());
        best = min(best, await run());
      }
      return best / max(bestPlain, 1);
    }

    // Microseconds from the release of [count] calls in flight in one job
    // to its value, each call made by [call].
    Future<int> inFlight(
      Future<int> Function(JobContext ctx, Future<int> Function() action) call,
    ) async {
      final release = Completer<void>();
      final job = Job<int>((ctx) async {
        final values = await [
          for (var i = 0; i < count; i++)
            call(ctx, () async {
              await release.future;
              return i;
            }),
        ].wait;
        return values.length;
      });
      await Future<void>.delayed(Duration.zero);
      final watch = Stopwatch()..start();
      release.complete();
      expect(await job.value, count);
      return watch.elapsedMicroseconds;
    }

    Future<int> bare(JobContext ctx, Future<int> Function() action) => action();

    test('thousands of calls of abandonable in flight in one job', () async {
      expect(
        await slowdown(
          () => inFlight((ctx, action) => ctx.abandonable(action)),
          () => inFlight(bare),
        ),
        lessThan(bound),
        reason: 'each call takes its cancel callback off without a search',
      );
    });

    test(
      'thousands of calls of join with onCancel in flight in one job',
      () async {
        expect(
          await slowdown(
            () => inFlight((ctx, action) => ctx.join(action, onCancel: () {})),
            () => inFlight(bare),
          ),
          lessThan(bound),
          reason: 'each call takes its cancel callback off without a search',
        );
      },
    );

    test('thousands of listeners taken off in the order they came', () async {
      Future<int> listen({required bool takeOff}) async {
        final job = Job<void>((ctx) async {});
        final watch = Stopwatch()..start();
        final finished = [
          for (var i = 0; i < count; i++) job.whenFinished((_) {}),
        ];
        final cancelled = [
          for (var i = 0; i < count; i++) job.whenCancelled((_) {}),
        ];
        if (takeOff) {
          for (final remove in [...finished, ...cancelled]) {
            remove();
          }
        }
        final elapsed = watch.elapsedMicroseconds;
        await job.done;
        return elapsed;
      }

      expect(
        await slowdown(
          () => listen(takeOff: true),
          () => listen(takeOff: false),
        ),
        lessThan(bound),
      );
    });

    test('thousands of onCancel callbacks taken off newest first', () async {
      Future<int> register({required bool takeOff}) async {
        final done = Completer<int>();
        final job = Job<void>((ctx) async {
          final watch = Stopwatch()..start();
          final removers = [
            for (var i = 0; i < count; i++) ctx.onCancel(() {}),
          ];
          if (takeOff) {
            for (final remove in removers.reversed) {
              remove();
            }
          }
          done.complete(watch.elapsedMicroseconds);
        });
        final elapsed = await done.future;
        await job.done;
        return elapsed;
      }

      expect(
        await slowdown(
          () => register(takeOff: true),
          () => register(takeOff: false),
        ),
        lessThan(bound),
      );
    });
  });

  group('a remover takes back its own registration', () {
    test('and no other of the same function', () async {
      // Through the engine's door, which keeps the function as it is given:
      // `onCancel` wraps it, so two registrations there are never equal.
      final calls = <String>[];
      void heard() => calls.add('heard');
      final job = ProbeJob<void>((ctx) async {
        final probe = ctx as ProbeContext;
        final first = probe.onCancelRaw(heard);
        probe.onCancelRaw(heard);
        first();
        first();
        await ctx.abandonable(() => Completer<void>().future);
      })..launch();
      await Future<void>.delayed(Duration.zero);
      await job.cancel();
      expect(calls, ['heard'], reason: 'a second call takes back nothing');
    });

    test('and the others run in the order they came', () async {
      final calls = <int>[];
      final job = Job<void>(
        (ctx) => ctx.abandonable(() => Completer<void>().future),
      );
      final removers = [
        for (var i = 0; i < 5; i++) job.whenCancelled((_) => calls.add(i)),
      ];
      removers[0]();
      removers[2]();
      removers[4]();
      await job.cancel();
      expect(calls, [1, 3]);
    });

    test('and does nothing once the pass is over', () async {
      final calls = <String>[];
      final job = Job<int>((ctx) async => 1);
      final remove = job.whenFinished((_) => calls.add('first'));
      await job.done;
      remove();
      job.whenFinished((_) => calls.add('late'));
      expect(calls, ['first', 'late']);
    });
  });
}
