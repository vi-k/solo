@Timeout(Duration(seconds: 5))
library;

import 'dart:async';
import 'dart:math';

import 'package:solo/solo.dart';
import 'package:test/test.dart';

import 'support/run_solo.dart';
import 'support/test_solo.dart';
import 'support/test_state.dart';

SoloJob<void> slow(TestSolo solo, String key, {bool cancellable = true}) =>
    solo.job<TestState, void>(
      key: key,
      cancellable: cancellable,
      (ctx) async => delay(100),
    );

void main() {
  test('the queue and the current job hand out jobs of the controller', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'a'));
      solo.enqueueJob(slow(solo, 'b'));
      async.flushMicrotasks();
      // No cast in sight: `isQueued` belongs to `SoloJob`, not to `Job`, so
      // each of these reads compiles only on the narrower type.
      final queued = solo.queue.jobs.single;
      final running = solo.current;
      expect(queued.isQueued, isTrue);
      expect(running?.isQueued, isFalse);
      expect(solo.lastJobWhere((job) => job.isQueued), same(queued));
      expect(solo.queue.removeWhere((job) => job.isQueued), 1);
      async.flushTimers();
    });
  });

  test('queue.jobs is a live view that counts what the queue holds', () {
    runSolo((solo, journal, async) {
      final jobs = solo.queue.jobs;
      expect(jobs, isEmpty);
      solo.enqueueJob(slow(solo, 'a'));
      solo.enqueueJob(slow(solo, 'b'));
      solo.enqueueJob(slow(solo, 'c'));
      // `a` runs, `b` and `c` wait.
      async.flushMicrotasks();
      expect(jobs, hasLength(2));
      expect(jobs.isEmpty, isFalse);
      expect(jobs.length, solo.queue.length);
      expect(jobs.toString(), '[Job(b), Job(c)]');
      expect(solo.queue.clear(), 2);
      expect(jobs.length, 0);
      expect(jobs.isEmpty, isTrue);
      async.flushTimers();
    });
  });

  test('first: true puts the job ahead of the queue', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'a'));
      solo.enqueueJob(slow(solo, 'b'));
      solo.enqueueJob(slow(solo, 'c'), first: true);
      expect(solo.queue.jobs.map((j) => j.key), ['c', 'a', 'b']);
      async.flushTimers();
      expect(journal.take(), [
        '[c] started',
        '[c] finished Done(null)',
        '[a] started',
        '[a] finished Done(null)',
        '[b] started',
        '[b] finished Done(null)',
      ]);
    });
  });

  test('remove drops a queued job and reports the result', () {
    runSolo((solo, journal, async) {
      final a = solo.enqueueJob(slow(solo, 'a'));
      final b = solo.enqueueJob(slow(solo, 'b'));
      expect(solo.queue.remove(b), isTrue);
      expect(solo.queue.remove(b), isFalse, reason: 'no longer queued');
      expect(solo.queue.length, 1);
      expect(journal.take(), ['[b] dropped Cancelled(manual)']);
      async.flushTimers();
      expect(a.outcome, isA<Done<void>>());
    });
  });

  test('removeWhere survives a predicate that touches the queue', () {
    runSolo((solo, journal, async) {
      // The predicate is the caller's code, and this one takes a job out
      // while it answers about another: the walk used to be over the very
      // list it was changing.
      solo.enqueueJob(slow(solo, 'a'));
      solo.enqueueJob(slow(solo, 'b'));
      final c = solo.enqueueJob(slow(solo, 'c'));
      final removed = solo.queue.removeWhere((job) {
        if (job.key == 'a') {
          solo.queue.remove(c);
        }

        return job.key != 'b';
      });
      expect(removed, 1, reason: 'c was already gone when its turn came');
      expect(solo.queue.jobs.map((job) => job.key), ['b']);
      async.flushTimers();
    });
  });

  test('lastJobWhere survives a predicate that touches the queue', () {
    runSolo((solo, journal, async) {
      // The same walk with the same caller's code in it, one method over.
      solo.enqueueJob(slow(solo, 'a'));
      final b = solo.enqueueJob(slow(solo, 'b'));
      final found = solo.lastJobWhere((job) {
        if (job.key == 'b') {
          solo.queue.remove(b);
        }

        return job.key == 'a';
      });
      expect(found?.key, 'a');
      async.flushTimers();
    });
  });

  test('lastJobWhere does not answer with a job its predicate cancelled', () {
    runSolo((solo, journal, async) {
      final a = solo.enqueueJob(slow(solo, 'a'));
      async.flushMicrotasks();
      final b1 = solo.enqueueJob(slow(solo, 'b'));
      final b2 = solo.enqueueJob(slow(solo, 'b'));
      SoloJob<Object?>? cancelling(SoloJob<Object?> target) =>
          solo.lastJobWhere((job) {
            if (identical(job, target)) {
              job.cancel().ignore();
            }
            return job.key == target.key;
          });

      expect(identical(cancelling(b2), b1), isTrue, reason: 'the next match');
      expect(cancelling(a), isNull, reason: 'the current job, stopped');
      expect(b2.isCancelled, isTrue);
      expect(a.isCancelled, isTrue);
      journal.take();
      async.flushTimers();
    });
  });

  test('lastJobWhere from a start rule does not answer with the job its '
      'predicate cancelled', () {
    runSolo((solo, journal, async) {
      // The job whose rules are being asked is checked before the
      // predicate as well as after it: the predicate is the caller's code,
      // and it may cancel the very job it is about to accept.
      Object? found = 'not asked';
      var started = false;
      late final SoloJob<void> first;
      first = solo.job<TestState, void>(
        key: 'k',
        canStart: (state) {
          found = solo.lastJobWhere((job) {
            if (identical(job, first)) {
              job.cancel().ignore();
            }
            return job.key == 'k';
          });
          return true;
        },
        (ctx) async => started = true,
      );
      solo.enqueueJob(first);
      final next = solo.enqueueJob(slow(solo, 'next'));
      async.flushTimers();

      expect(found, isNull);
      expect(started, isFalse);
      expect(first.outcome, isA<Cancelled>());
      expect(next.outcome, isA<Done<void>>(), reason: 'the queue goes on');
      journal.take();
    });
  });

  test('remove skips a cancellable: false job unless forced', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'a'));
      final stubborn = solo.enqueueJob(
        slow(solo, 'stubborn', cancellable: false),
      );
      expect(solo.queue.remove(stubborn), isFalse);
      expect(solo.queue.isNotEmpty, isTrue);
      expect(solo.queue.remove(stubborn, force: true), isTrue);
      expect(journal.take(), ['[stubborn] dropped Cancelled(manual)']);
      async.flushTimers();
    });
  });

  test('removeWhere and clear count what they removed', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'a1'));
      solo.enqueueJob(slow(solo, 'b'));
      solo.enqueueJob(slow(solo, 'a2'));
      solo.enqueueJob(slow(solo, 'keep', cancellable: false));
      expect(
        solo.queue.removeWhere((j) => (j.key! as String).startsWith('a')),
        2,
      );
      expect(solo.queue.clear(), 1);
      expect(solo.queue.jobs.map((j) => j.key), ['keep']);
      expect(solo.queue.clear(force: true), 1);
      expect(journal.take(), [
        '[a1] dropped Cancelled(manual)',
        '[a2] dropped Cancelled(manual)',
        '[b] dropped Cancelled(manual)',
        '[keep] dropped Cancelled(manual)',
      ]);
    });
  });

  // Off the queue and not started yet, the job the pump holds while its
  // start rules are asked is queued work until it is launched: the
  // policies, `lastJobWhere` and `cancelAll` reach it, and so must these.
  const removals = [('remove', 1), ('removeWhere', 1), ('clear', 2)];
  for (final (how, count) in removals) {
    test('$how reaches the job whose start rules are being asked', () {
      runSolo((solo, journal, async) {
        int? removed;
        bool? listed;
        var ran = false;
        final asked = <Object?>[];
        late final SoloJob<void> b;
        b = solo.job<TestState, void>(
          key: 'b',
          canStart: (state) {
            listed = solo.queue.jobs.contains(b);
            removed = switch (how) {
              'remove' => solo.queue.remove(b) ? 1 : 0,
              'removeWhere' => solo.queue.removeWhere((job) {
                asked.add(job.key);
                return job.key == 'b';
              }),
              _ => solo.queue.clear(),
            };
            return true;
          },
          (ctx) async => ran = true,
        );
        solo
          ..enqueueJob(b)
          ..enqueueJob(slow(solo, 'c'));
        async.flushTimers();
        expect(listed, isFalse, reason: 'the view is the queue itself');
        expect(removed, count);
        expect(ran, isFalse);
        expect(b.outcome, isA<Cancelled>());
        if (how == 'removeWhere') {
          expect(asked, ['b', 'c'], reason: 'it goes ahead of the rest');
        }
        expect(journal.take(), [
          '[b] dropped Cancelled(manual)',
          if (how == 'clear')
            '[c] dropped Cancelled(manual)'
          else ...[
            '[c] started',
            '[c] finished Done(null)',
          ],
        ]);
      });
    });
  }

  test('remove leaves a cancellable: false job being asked unless forced', () {
    runSolo((solo, journal, async) {
      final answers = <bool>[];
      late final SoloJob<void> b;
      b = solo.job<TestState, void>(
        key: 'b',
        cancellable: false,
        canStart: (state) {
          answers
            ..add(solo.queue.remove(b))
            ..add(solo.queue.remove(b, force: true));
          return true;
        },
        (ctx) async {},
      );
      solo.enqueueJob(b);
      async.flushTimers();
      expect(answers, [false, true]);
      expect(journal.take(), ['[b] dropped Cancelled(manual)']);
    });
  });

  test('lastJobWhere searches the queue from the end, then current', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'a'));
      async.flushMicrotasks();
      final b1 = solo.enqueueJob(slow(solo, 'b'));
      final b2 = solo.enqueueJob(slow(solo, 'b'));
      expect(identical(solo.lastJobWhere((j) => j.key == 'b'), b2), isTrue);
      expect(solo.lastJobWhere((j) => j.key == 'a')?.key, 'a');
      expect(solo.lastJobWhere((j) => j.key == 'z'), isNull);
      expect(b1.isQueued, isTrue);
      async.flushTimers();
    });
  });

  test('adding a job twice or after finish throws StateError', () {
    runSolo((solo, journal, async) {
      final job = slow(solo, 'a');
      solo.enqueueJob(job);
      expect(() => solo.enqueueJob(job), throwsStateError);
      async.flushTimers();
      expect(job.isFinished, isTrue);
      expect(() => solo.enqueueJob(job), throwsStateError);
    });
  });

  test('a job from another controller is rejected', () {
    runSolo((solo, journal, async) {
      final other = TestSolo();
      final foreign = other.job<TestState, void>((ctx) async {});
      expect(() => solo.enqueueJob(foreign), throwsArgumentError);
      other.close();
      async.flushMicrotasks();
    });
  });

  test('cancelAll clears the queue and cancels the current job', () {
    runSolo((solo, journal, async) {
      solo.enqueue<TestState, void>(key: 'a', (ctx) async {
        await delay(100);
        ctx.check();
      });
      solo.enqueueJob(slow(solo, 'b'));
      solo.enqueueJob(slow(solo, 'keep', cancellable: false));
      async.elapse(const Duration(milliseconds: 50));
      var done = false;
      solo.cancelAll().then((_) => done = true);
      async.flushMicrotasks();
      expect(done, isFalse);
      expect(journal.take(), ['[a] started', '[b] dropped Cancelled(manual)']);
      async.elapse(const Duration(milliseconds: 50));
      expect(done, isTrue);
      expect(journal.take(), [
        '[a] finished Cancelled(manual)',
        '[keep] started',
      ]);
      async.flushTimers();
      expect(journal.take(), ['[keep] finished Done(null)']);
    });
  });

  test('enqueueJob from inside a body runs after the current job', () {
    runSolo((solo, journal, async) {
      solo.enqueue<TestState, void>(key: 'outer', (ctx) async {
        solo.enqueueJob(slow(solo, 'later'), first: true);
        await delay(10);
        ctx.check();
      });
      async.flushTimers();
      expect(journal.take(), [
        '[outer] started',
        '[outer] finished Done(null)',
        '[later] started',
        '[later] finished Done(null)',
      ]);
    });
  });

  // A bound in seconds does not hold on a shared machine: under the load of
  // other sessions the linear pump took nine seconds where six were the
  // bound. So the tests below run their work at `n` and at `n / 16`, best
  // of several measures each in turn, and set the large run against sixteen
  // small ones (`_scaling`): the machine of the moment slows both, and a
  // stall in one run does not count. Work that costs each job a constant
  // keeps the ratio low; a walk of the queue on every job makes it grow with
  // `n`.

  test(
    'a long queue costs each job the same, not the length of the queue',
    () async {
      // A list asked each job whether it was queued by a walk, and shifted
      // its tail to take the head: 40 000 jobs took 15 seconds to queue, to
      // clear and to run. Each of them costs a constant now. Measured, the
      // ratio is about 4 — the heap of 80 000 jobs is not free — and a walk
      // of the queue on each `isQueued` makes it 20.
      Future<int> run(int n) async {
        final solo = TestSolo();
        final gate = Completer<void>();
        solo.enqueue<TestState, void>((ctx) => ctx.join(() => gate.future));
        await Future<void>.delayed(Duration.zero);
        final watch = Stopwatch()..start();
        for (var i = 0; i < n; i++) {
          solo.enqueue<TestState, void>((ctx) async {});
        }
        expect(solo.queue.clear(), n);
        final jobs = [
          for (var i = 0; i < n; i++)
            solo.enqueue<TestState, void>((ctx) async {}),
        ];
        gate.complete();
        await jobs.last.done;
        final elapsed = watch.elapsedMicroseconds;
        expect(jobs.last.outcome, isA<Done<void>>());
        await solo.close();
        return elapsed;
      }

      expect(await _scaling(run, 40000, bound: 10), lessThan(10));
    },
    // Above the runs: the file's timeout would end them before the ratio is
    // read.
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'the pump takes the head of a long queue without a walk of it',
    () async {
      // Only the run of the queued jobs is timed: in the test above the
      // queueing and the clear hide a walk of the queue at each take, which
      // brings its ratio to 6, under its bound. Measured with a batch, the
      // ratio here is 0.9 to 1.2 at a load of 12 to 31, where the best single
      // small run made it 1.1 to 3.5; such a walk makes it 7 to 12.
      Future<int> run(int n) async {
        final solo = TestSolo();
        final gate = Completer<void>();
        solo.enqueue<TestState, void>((ctx) => ctx.join(() => gate.future));
        await Future<void>.delayed(Duration.zero);
        final jobs = [
          for (var i = 0; i < n; i++)
            solo.enqueue<TestState, void>((ctx) async {}),
        ];
        final watch = Stopwatch()..start();
        gate.complete();
        await jobs.last.done;
        final elapsed = watch.elapsedMicroseconds;
        expect(jobs.last.outcome, isA<Done<void>>());
        await solo.close();
        return elapsed;
      }

      expect(await _scaling(run, 40000, bound: 3, batch: true), lessThan(3));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a policy with a key asks the jobs of its key, not the queue', () async {
    // `droppable`, `keepLatest` and `restart` walked the whole queue on every
    // call: 20 000 calls with as many keys took 17 to 27 seconds each. They
    // ask the jobs of their own key now. Measured, the ratio is about 1, and
    // a walk of the queue on each call makes it 12.
    Future<int> run(int n) async {
      var elapsed = 0;
      for (final policy in [
        Policy.droppable,
        Policy.keepLatest,
        Policy.restart,
      ]) {
        final solo = TestSolo();
        final gate = Completer<void>();
        solo.enqueue<TestState, void>((ctx) => ctx.join(() => gate.future));
        await Future<void>.delayed(Duration.zero);
        final watch = Stopwatch()..start();
        for (var i = 0; i < n; i++) {
          solo.enqueue<TestState, void>(key: i, policy: policy, (ctx) async {});
        }
        expect(solo.queue.length, n);
        // One key replaced over and over: the jobs it replaced are gone from
        // what the next call asks.
        for (var i = 0; i < n; i++) {
          solo.enqueue<TestState, void>(
            key: 'same',
            policy: Policy.keepLatest,
            (ctx) async {},
          );
        }
        elapsed += watch.elapsedMicroseconds;
        expect(solo.queue.length, n + 1);
        gate.complete();
        await solo.close();
      }
      return elapsed;
    }

    expect(await _scaling(run, 20000, bound: 4), lessThan(4));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
    'a call that takes many jobs lets go of each at the same cost',
    () async {
      // `clear`, `cancelAll`, a cancelling `close` and a `keepLatest` that
      // replaces a key take every job they end and let go of them at the
      // end of the call. Taken from the head of an identity map, one at a
      // time, each paid again for the slots its predecessors left: 160 000
      // jobs took 9 seconds to clear, a hundred times 10 000 of them, where
      // 2.1.1 took a fifth of a second. Only the call is timed. Measured,
      // the ratio is 0.9 to 1.6 now, and that walk makes it 7 to 9; at
      // 40 000 jobs the two ranges met.
      Future<int> run(int n) async {
        var elapsed = 0;
        for (final call in <String>['clear', 'cancelAll', 'close', 'keep']) {
          final solo = TestSolo();
          final gate = Completer<void>();
          solo.enqueue<TestState, void>((ctx) => ctx.join(() => gate.future));
          await Future<void>.delayed(Duration.zero);
          for (var i = 0; i < n; i++) {
            solo.enqueue<TestState, void>(key: 'same', (ctx) async {});
          }
          final watch = Stopwatch()..start();
          final Future<void>? done;
          switch (call) {
            case 'clear':
              expect(solo.queue.clear(), n);
              done = null;
            case 'cancelAll':
              done = solo.cancelAll();
            case 'close':
              done = solo.close();
            default:
              solo.enqueue<TestState, void>(
                key: 'same',
                policy: Policy.keepLatest,
                (ctx) async {},
              );
              done = null;
          }
          elapsed += watch.elapsedMicroseconds;
          expect(solo.queue.length, call == 'keep' ? 1 : 0);
          gate.complete();
          await done;
          await solo.close();
        }
        return elapsed;
      }

      expect(await _scaling(run, 80000, bound: 4), lessThan(4));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('children of one root that end together cost each the same', () async {
    // Measured where the children end, not where they start: each ending
    // child is let go of by the controller. Removing each from a list, which
    // moved the children after it down, made a root with n children pay n²
    // for them -- 64 000 took 7 s where the core took 0.3 s.
    Future<int> run(int n) async {
      final solo = TestSolo();
      final gate = Completer<void>();
      final started = Completer<void>();
      final root = solo.enqueue<TestState, void>((ctx) async {
        for (var i = 0; i < n; i++) {
          ctx.start(solo.job<TestState, void>((_) => gate.future));
        }
        started.complete();
      });
      await started.future;
      final watch = Stopwatch()..start();
      gate.complete();
      expect(await root.done, isA<Done<void>>());
      final elapsed = watch.elapsedMicroseconds;
      await solo.close();
      return elapsed;
    }

    // Measured with a batch, the ratio is 0.9 to 2.2 at a load of 11 to 31,
    // where the best single small run made it 1.5 to 4.9, and the list makes
    // it 18 to 24; at 32 000 children the two ranges came within a factor of
    // three.
    expect(await _scaling(run, 64000, bound: 4, batch: true), lessThan(4));
  }, timeout: const Timeout(Duration(minutes: 5)));

  group('the measure of the scaling guards', () {
    /// A [run] that hands back [small] and [large] in turn, the first small
    /// one for the compiler. A run past either list throws: a measure that
    /// takes more runs than the test gives fails it.
    Future<int> Function(int n) timed(List<int> small, List<int> large) {
      var smallAt = 0;
      var largeAt = 0;
      return (n) async => n == 1600 ? large[largeAt++] : small[smallAt++];
    }

    List<int> sixteen(int value) => List.filled(16, value);

    test('a ratio that falls under the bound on a later pair, while the small '
        'run was slowed, is read with a fresh small run', () async {
      // A walk at 7: the small runs carry a load the large one of the fourth
      // pair has left.
      final run = timed([10, 20, 20, 20, 20, 10], [1600, 1600, 1600, 1120]);
      expect(await _scaling(run, 1600, bound: 4), greaterThanOrEqualTo(4));
    });

    test('a ratio that falls under the bound on a later pair stays under it '
        'when the fresh small run agrees', () async {
      final run = timed([10, 20, 20, 20, 20, 20], [1600, 1600, 1600, 300]);
      expect(await _scaling(run, 1600, bound: 4), lessThan(4));
    });

    test('with a batch, a ratio that falls under the bound on a later pair '
        'is read with a fresh batch', () async {
      // The fresh batch has a mean of 10, a walk at 7; its first run alone,
      // 25, would leave the best measure at 20 and the ratio at 3.5.
      final run = timed(
        [
          10,
          for (var i = 0; i < 4; i++) ...sixteen(20),
          25,
          ...List.filled(15, 9),
        ],
        [1600, 1600, 1600, 1120],
      );
      expect(
        await _scaling(run, 1600, bound: 4, batch: true),
        greaterThanOrEqualTo(4),
      );
    });

    test('with a batch, a ratio that falls under the bound on a later pair '
        'stays under it when the fresh batch agrees', () async {
      final run = timed(
        [10, for (var i = 0; i < 5; i++) ...sixteen(20)],
        [1600, 1600, 1600, 300],
      );
      expect(await _scaling(run, 1600, bound: 4, batch: true), lessThan(4));
    });

    test('a batch is read by its mean', () async {
      // The mean is 30, a ratio of 3.3; its best run, its first or its last
      // would read another.
      final run = timed(
        [
          10,
          for (var i = 0; i < 24; i++) ...[20, 40],
        ],
        [1600, 1600, 1600],
      );
      expect(
        await _scaling(run, 1600, bound: 4, batch: true),
        closeTo(1600 / 480, 1e-9),
      );
    });

    test('a guard without a batch reads one small run', () async {
      // A batch would run past the three small runs given.
      final run = timed([10, 100, 100, 100], [1600, 1600, 1600]);
      expect(await _scaling(run, 1600, bound: 4), lessThan(4));
    });
  });

  test('droppable hands back the last job of its key in the queue', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'busy'));
      async.flushMicrotasks();
      final tail = solo.enqueueJob(slow(solo, 'k'));
      final head = solo.enqueueJob(slow(solo, 'k'), first: true);
      expect(solo.queue.jobs, [head, tail]);
      expect(
        solo.enqueueJob(slow(solo, 'k'), policy: Policy.droppable),
        same(tail),
      );
      async.flushTimers();
      journal.take();
    });
  });

  test('keepLatest cancels the jobs of its key in their queue order', () {
    runSolo((solo, journal, async) {
      solo.enqueueJob(slow(solo, 'busy'));
      async.flushMicrotasks();
      for (final name in ['first', 'second']) {
        solo.enqueue<TestState, void>(
          key: 'k',
          describe: () => name,
          (ctx) async {},
        );
      }
      journal.take();
      solo.enqueueJob(slow(solo, 'k'), policy: Policy.keepLatest);
      expect(journal.take(), [
        '[k: first] dropped Cancelled(replaced)',
        '[k: second] dropped Cancelled(replaced)',
      ]);
      async.flushTimers();
      journal.take();
    });
  });

  test('an accumulator asks its own groups, not the queue', () async {
    // Each accumulator looked for its group, and asked whether it was idle,
    // by a walk of the queue: 10 000 accumulators with an event each took 2
    // to 6 seconds per policy. Each asks its own groups now.
    const n = 10000;
    final watch = Stopwatch()..start();
    for (final policy in AccumulationPolicy.values) {
      final solo = TestSolo();
      final gate = Completer<void>();
      solo.enqueue<TestState, void>((ctx) => ctx.join(() => gate.future));
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < n; i++) {
        solo
            .accumulate<TestState, int, void>(
              (ctx, value) async {},
              merge: (a, b) => a + b,
              policy: policy,
            )
            .add(1);
      }
      expect(solo.queue.length, n);
      gate.complete();
      await solo.close();
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 6)));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a key that is not equal to itself leaves nothing behind', () async {
    // `double.nan` is a key no job ever shares: it is not `==` to itself.
    // Indexed, every job of it left a key in the index that no removal
    // found, all of them of one hash code: the second 20 000 took 13
    // seconds. Such a key is not indexed, as no walk ever matched it.
    const n = 20000;
    final solo = TestSolo();
    final watch = Stopwatch()..start();
    for (var round = 0; round < 2; round++) {
      final gate = Completer<void>();
      solo.enqueue<TestState, void>((ctx) => ctx.join(() => gate.future));
      await Future<void>.delayed(Duration.zero);
      final jobs = [
        for (var i = 0; i < n; i++)
          solo.enqueue<TestState, void>(key: double.nan, (ctx) async {}),
      ];
      final dropped = solo.enqueue<TestState, void>(
        key: double.nan,
        policy: Policy.droppable,
        (ctx) async {},
      );
      expect(dropped, isNot(same(jobs.last)));
      gate.complete();
      await dropped.done;
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 6)));
    await solo.close();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('a key built twice is one key for the policies', () {
    runSolo((solo, journal, async) {
      String user(int id) => 'user-$id';
      final first = solo.enqueue<TestState, void>(
        key: (user(1), 2),
        policy: Policy.droppable,
        (ctx) async => delay(100),
      );
      final second = solo.enqueue<TestState, void>(
        key: (user(1), 2),
        policy: Policy.droppable,
        (ctx) async => delay(100),
      );
      expect(second, same(first));
      final queued = solo.enqueue<TestState, void>(
        key: (user(3), 4),
        (ctx) async => delay(100),
      );
      final latest = solo.enqueue<TestState, void>(
        key: (user(3), 4),
        policy: Policy.keepLatest,
        (ctx) async => delay(100),
      );
      async.flushMicrotasks();
      expect(queued.outcome, isA<Cancelled>());
      expect(latest.isQueued, isTrue);
      async.flushTimers();
    });
  });
}

/// The time [run] takes at [n] over sixteen times what it takes at `n / 16`,
/// each the best of its measures, small and large in turn; one small run first,
/// unmeasured, for the compiler. Work whose cost per job does not grow with
/// the queue keeps it to a few; work that walks the queue on every job makes
/// it several times the bound.
///
/// Three pairs of runs at least, and more, up to nine, while the ratio lies
/// between [bound] and twice that: other work on the machine slows a large
/// run more often than a small one, and three pairs could take three slowed
/// large runs. Measured on a machine at a load of 30 to 64, the noise took
/// the ratio to 1.7 times its bound at most. The walks these tests guard
/// against keep it over the bound, most of them past twice it, where the
/// pairs stop, since more of them would only spend the test's time on a
/// broken pump; a walk under twice the bound runs all nine pairs and stays
/// over it. The first pair alone says too little: its small run still pays
/// for the compiler.
///
/// A ratio that falls under the bound only on a later pair is read once more
/// with one small measure more: a load that left between the small and the
/// large run of that pair still weighs on the best small measure, and a walk
/// would show through the fresh one.
///
/// With [batch], a small measure is the mean of sixteen small runs in a row,
/// each as [run] times it, rather than one run. The best of a few runs that
/// take milliseconds comes out cheaper than their mean -- for the children
/// of one root up to half of it, the run after a large one cheapest -- while
/// the large run is no cheaper, and the ratio of sound code drew near its
/// bound. Sixteen runs take as long as the large one and carry what it
/// carries. A batch costs time, so only the guards that need it take one.
Future<double> _scaling(
  Future<int> Function(int n) run,
  int n, {
  required double bound,
  bool batch = false,
}) async {
  Future<int> measureSmall() async {
    if (!batch) return run(n ~/ 16);
    var sum = 0;
    for (var i = 0; i < 16; i++) {
      sum += await run(n ~/ 16);
    }
    return sum ~/ 16;
  }

  await run(n ~/ 16);
  var large = 1 << 62;
  var small = 1 << 62;
  var ratio = double.infinity;
  var pairs = 0;
  while (pairs < 9 && (pairs < 3 || (ratio >= bound && ratio < 2 * bound))) {
    small = min(small, await measureSmall());
    large = min(large, await run(n));
    ratio = large / (16 * small);
    pairs++;
  }
  if (pairs > 3 && ratio < bound) {
    small = min(small, await measureSmall());
    ratio = large / (16 * small);
  }
  return ratio;
}
