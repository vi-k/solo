@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:solo/solo.dart';
import 'package:test/test.dart';

import 'support/compile_errors.dart';
import 'support/foreign_job.dart';
import 'support/run_solo.dart';
import 'support/test_solo.dart';
import 'support/test_state.dart';

/// What a controller says of a job it did not make.
const _notCreatedHere =
    'was not created by this Solo (make it with job(...) or ctx.child of this '
    'controller)';

void main() {
  test('children run inside the parent, nested by level', () {
    runSolo((solo, journal, async) {
      final test3 = solo.job<Preparing, void>(key: 'test3', (ctx) async {
        await delay(100);
        ctx.emit(ctx.state.copyWith(progress: 100));
      });
      final test2 = solo.job<PreparingAndWorking, void>(
        key: 'test2',
        canStart: (state) => state is Preparing,
        (ctx) async {
          await delay(100);
          ctx.emit(ctx.stateAs<Preparing>().copyWith(progress: 50));
          await ctx.run(test3);
          ctx.emit(const Working());
        },
      );
      // Read inside the body, asserted outside: a failing `expect` in a job
      // body ends the job as `Failed` instead of failing the test.
      ({int level, bool isChild, bool isRunning})? childAtRun;
      final test1 = solo.enqueue<NotDisposed, void>(
        key: 'test1',
        canStart: (state) => state is Initial,
        (ctx) async {
          await delay(100);
          ctx.emit(const Preparing());
          final waitForChild = ctx.run(test2);
          childAtRun = (
            level: test2.level,
            isChild: test2.isChild,
            isRunning: test2.isRunning,
          );
          await waitForChild;
          await delay(100);
          ctx.emit(ctx.stateAs<Working>().copyWith(a: 1, b: 1));
          ctx.emit(const Disposed());
        },
      );
      async.flushTimers();
      expect(async.elapsed, const Duration(milliseconds: 400));
      expect(childAtRun, (
        level: 1,
        isChild: true,
        isRunning: true,
      ), reason: 'the child starts synchronously, one level deeper');
      expect(test3.level, 2);
      expect(test1.level, 0);
      expect(journal.take(), [
        '[test1] started',
        'state: Preparing(progress: 0)',
        '> [test2] started',
        'state: Preparing(progress: 50)',
        '>> [test3] started',
        'state: Preparing(progress: 100)',
        '>> [test3] finished Done(null)',
        'state: Working(a: 0, b: 0)',
        '> [test2] finished Done(null)',
        'state: Working(a: 1, b: 1)',
        'state: Disposed()',
        '[test1] finished Done(null)',
      ]);
    });
  });

  test('a child failing canStart is a finished handle, parent goes on', () {
    runSolo((solo, journal, async) {
      var childBodyRan = false;
      bool? childFinishedAtRun;
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final child = solo.job<Working, void>(key: 'child', (childCtx) async {
          childBodyRan = true;
        });
        ctx.run(child).ignore();
        childFinishedAtRun = child.isFinished;
        await child.done;
        ctx.emit(const Preparing());
      });
      async.flushTimers();
      expect(childBodyRan, isFalse);
      expect(childFinishedAtRun, isTrue, reason: 'rejected at run');
      expect(journal.take(), [
        '[parent] started',
        '> [child] dropped Cancelled(rules: is not Working)',
        'state: Preparing(progress: 0)',
        '[parent] finished Done(null)',
      ]);
    });
  });

  test('await run of a child dropped at start reports the child', () {
    runSolo((solo, journal, async) {
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final child = solo.job<Working, void>(key: 'child', (ctx) async {});
        await ctx.run(child);
      });
      async.flushTimers();
      const parentOutcome =
          '[parent] finished Cancelled(body: Job(child): '
          'Cancelled(rules: is not Working))';
      expect(journal.take(), [
        '[parent] started',
        '> [child] dropped Cancelled(rules: is not Working)',
        parentOutcome,
      ]);
    });
  });

  test('a canStart that ends the body of the parent turns its child away', () {
    runSolo((solo, journal, async) {
      // Sync: the rule ends the body while it answers.
      final resume = Completer<void>.sync();
      var childBodyRan = false;
      late SoloJob<void> child;
      late void Function() startLate;
      final parent = solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        child = solo.job<TestState, void>(
          key: 'child',
          canStart: (state) {
            resume.complete();
            return true;
          },
          (childCtx) async {
            childBodyRan = true;
            await Completer<void>().future;
          },
        );
        startLate = () => ctx.run(child).ignore();
        await resume.future;
      });
      async.flushMicrotasks();
      Object? error;
      try {
        startLate();
      } on Object catch (e) {
        error = e;
      }
      async.flushTimers();
      expect(
        error,
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('has ended its body'),
        ),
      );
      expect(childBodyRan, isFalse, reason: 'no child runs past its parent');
      expect((child.outcome! as Failed).error, same(error));
      expect(parent.outcome, isA<Done<void>>());
    });
  });

  test('the parent finishes only after an un-awaited child', () {
    runSolo((solo, journal, async) {
      final parent = solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final child = solo.job<TestState, void>(key: 'child', (ctx) async {
          await delay(100);
          ctx.emit(const Preparing());
        });
        ctx.run(child).ignore();
      });
      async.elapse(const Duration(milliseconds: 50));
      expect(parent.isRunning, isTrue);
      expect(journal.take(), ['[parent] started', '> [child] started']);
      async.elapse(const Duration(milliseconds: 50));
      expect(journal.take(), [
        'state: Preparing(progress: 0)',
        '> [child] finished Done(null)',
        '[parent] finished Done(null)',
      ]);
    });
  });

  test('cancelling the parent cascades to children, deepest first', () {
    runSolo((solo, journal, async) {
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final child = solo.job<TestState, void>(key: 'child', (ctx) async {
          final grandchild = solo.job<TestState, void>(key: 'grandchild', (
            ctx,
          ) async {
            await delay(100);
            ctx.check();
          });
          ctx.run(grandchild).ignore();
          await grandchild.done;
          ctx.check();
        });
        ctx.run(child).ignore();
        await child.done;
        ctx.check();
      });
      async.elapse(const Duration(milliseconds: 50));
      solo.current!.cancel();
      async.elapse(const Duration(milliseconds: 50));
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        '>> [grandchild] started',
        '>> [grandchild] finished Cancelled(parent)',
        '> [child] finished Cancelled(parent)',
        '[parent] finished Cancelled(manual)',
      ]);
    });
  });

  test('cancelling the parent marks children before itself', () {
    runSolo((solo, journal, async) {
      // Registered parent first, deepest child last: the recorded order can
      // only come from the order in which the marks were set.
      final marked = <String>[];
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        ctx.job.whenCancelled((_) => marked.add('parent'));
        final child = solo.job<TestState, void>(key: 'child', (ctx) async {
          ctx.job.whenCancelled((_) => marked.add('child'));
          final grandchild = solo.job<TestState, void>(key: 'grandchild', (
            ctx,
          ) async {
            ctx.job.whenCancelled((_) => marked.add('grandchild'));
            await delay(100);
            ctx.check();
          });
          ctx.run(grandchild).ignore();
          await grandchild.done;
          ctx.check();
        });
        ctx.run(child).ignore();
        await child.done;
        ctx.check();
      });
      async.elapse(const Duration(milliseconds: 50));
      solo.current!.cancel();
      async.flushMicrotasks();
      expect(marked, ['grandchild', 'child', 'parent']);
      async.elapse(const Duration(milliseconds: 50));
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        '>> [grandchild] started',
        '>> [grandchild] finished Cancelled(parent)',
        '> [child] finished Cancelled(parent)',
        '[parent] finished Cancelled(manual)',
      ]);
    });
  });

  test('await run propagates the child cancellation as handler', () {
    runSolo(initialState: const Preparing(), (solo, journal, async) {
      solo.enqueue<Preparing, void>(key: 'parent', (ctx) async {
        final child = solo.job<Preparing, void>(
          key: 'child',
          keepWhile: (state) => state.progress < 50,
          (ctx) async {
            await delay(100);
            ctx.check();
          },
        );
        await ctx.run(child);
        ctx.emit(const Working());
      });
      async.elapse(const Duration(milliseconds: 50));
      solo.externalSetState(const Preparing(progress: 50));
      async.elapse(const Duration(milliseconds: 50));
      const parentOutcome =
          '[parent] finished Cancelled(body: Job(child): '
          'Cancelled(rules: keepWhile))';
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        'state: Preparing(progress: 50)',
        '> [child] finished Cancelled(rules: keepWhile)',
        parentOutcome,
      ]);
    });
  });

  test('await child.done lets the parent continue after cancellation', () {
    runSolo(initialState: const Preparing(), (solo, journal, async) {
      solo.enqueue<PreparingAndWorking, void>(key: 'parent', (ctx) async {
        final child = solo.job<Preparing, void>(
          key: 'child',
          keepWhile: (state) => state.progress < 50,
          (ctx) async {
            await delay(100);
            ctx.check();
          },
        );
        ctx.run(child).ignore();
        await child.done;
        ctx.emit(const Working());
      });
      async.elapse(const Duration(milliseconds: 50));
      solo.externalSetState(const Preparing(progress: 50));
      async.elapse(const Duration(milliseconds: 50));
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        'state: Preparing(progress: 50)',
        '> [child] finished Cancelled(rules: keepWhile)',
        'state: Working(a: 0, b: 0)',
        '[parent] finished Done(null)',
      ]);
    });
  });

  test('a failed child reports onError and fails the parent via run', () {
    runSolo((solo, journal, async) {
      solo
          .enqueue<TestState, void>(key: 'parent', (ctx) async {
            final child = solo.job<TestState, void>(key: 'child', (ctx) async {
              throw StateError('boom');
            });
            await ctx.run(child);
          })
          // The journal below is the whole assertion; keep the parent's
          // failure out of the zone.
          .ignoreFailure();
      async.flushTimers();
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        '> [child] error Bad state: boom',
        '> [child] finished Failed(Bad state: boom)',
        '[parent] error Bad state: boom',
        '[parent] finished Failed(Bad state: boom)',
      ]);
    });
  });

  test("a child's emit re-evaluates the parent's rules", () {
    runSolo(initialState: const Preparing(), (solo, journal, async) {
      solo.enqueue<Preparing, void>(
        key: 'parent',
        keepWhile: (state) => state.progress != 50,
        (ctx) async {
          await delay(100);
          final child = solo.job<Preparing, void>(key: 'child', (ctx) async {
            ctx
              ..emit(const Preparing(progress: 25))
              ..emit(const Preparing(progress: 50))
              ..emit(const Preparing(progress: 75));
          });
          ctx.run(child).ignore();
          await child.done;
          ctx.emit(const Preparing(progress: 100));
        },
      );
      async.flushTimers();
      expect(async.elapsed, const Duration(milliseconds: 100));
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        'state: Preparing(progress: 25)',
        'state: Preparing(progress: 50)',
        '> [child] finished Cancelled(parent)',
        '[parent] finished Cancelled(rules: keepWhile)',
      ]);
    });
  });

  test("a child's emit outside the parent's W cancels the parent", () {
    runSolo(initialState: const Preparing(), (solo, journal, async) {
      solo.enqueue<Preparing, void>(key: 'parent', (ctx) async {
        final child = solo.job<PreparingAndWorking, void>(key: 'child', (
          ctx,
        ) async {
          ctx.emit(const Working());
          await delay(10);
          ctx.check();
        });
        ctx.run(child).ignore();
        await child.done;
        ctx.check();
      });
      async.flushTimers();
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        'state: Working(a: 0, b: 0)',
        '> [child] finished Cancelled(parent)',
        '[parent] finished Cancelled(rules: is not Preparing)',
      ]);
    });
  });

  test('parallel children each re-evaluate the other', () {
    runSolo(initialState: const Working(), (solo, journal, async) {
      solo.enqueue<Working, void>(key: 'parent', (ctx) async {
        final jobA = solo.job<Working, void>(
          key: 'a',
          keepWhile: (state) => state.b == 0,
          (ctx) async {
            await delay(100);
            ctx.emit(ctx.state.copyWith(a: 1));
          },
        );
        ctx.run(jobA).ignore();
        final jobB = solo.job<Working, void>(key: 'b', (ctx) async {
          await delay(50);
          ctx.emit(ctx.state.copyWith(b: 1));
        });
        ctx.run(jobB).ignore();
        await Future.wait([jobA.done, jobB.done]);
      });
      async.flushTimers();
      expect(journal.take(), [
        '[parent] started',
        '> [a] started',
        '> [b] started',
        'state: Working(a: 0, b: 1)',
        '> [b] finished Done(null)',
        '> [a] finished Cancelled(rules: keepWhile)',
        '[parent] finished Done(null)',
      ]);
    });
  });

  test('a cancellable: false child finishes and the parent waits', () {
    runSolo((solo, journal, async) {
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final child = solo.job<TestState, void>(
          key: 'child',
          cancellable: false,
          (ctx) async {
            await delay(100);
            ctx.emit(const Preparing());
          },
        );
        ctx.run(child).ignore();
        await child.done;
        ctx.check();
      });
      async.elapse(const Duration(milliseconds: 50));
      solo.current!.cancel();
      async.elapse(const Duration(milliseconds: 50));
      expect(journal.take(), [
        '[parent] started',
        '> [child] started',
        'state: Preparing(progress: 0)',
        '> [child] finished Done(null)',
        '[parent] finished Cancelled(manual)',
      ]);
    });
  });

  test('run reevaluates parent rules after a successful child', () {
    runSolo((solo, journal, async) {
      var continued = false;
      final child = solo.job<TestState, int>(key: 'child', (ctx) async => 7);
      final parent = solo.enqueue<Initial, void>(key: 'parent', (ctx) async {
        ctx.emit(const Working());
        await ctx.run(child);
        continued = true;
      });

      async.flushMicrotasks();
      expect(child.outcome, isA<Done<int>>());
      expect(continued, isFalse);
      expect(parent.outcome, isA<Cancelled>());
      expect((parent.outcome! as Cancelled).reason, isA<RulesCancelReason>());
      expect(journal.take(), [
        '[parent] started',
        'state: Working(a: 0, b: 0)',
        '> [child] started',
        '> [child] finished Done(7)',
        '[parent] finished Cancelled(rules: is not Initial)',
      ]);
    });
  });

  test('run checks parent rules after a successful child cleanup', () {
    runSolo((solo, journal, async) {
      final order = <String>[];
      int? childValue;
      final child = solo.job<TestState, int>(key: 'child', cancellable: false, (
        ctx,
      ) async {
        ctx.onDispose(() async {
          order.add('cleanup starts');
          await delay(50);
          order.add('cleanup ends');
        });
        await delay(50);
        order.add('child body ends');
        return 7;
      });
      child.value.then((value) => childValue = value).ignore();
      final parent = solo.enqueue<Initial, void>(key: 'parent', (ctx) async {
        await ctx.run(child);
        order.add('parent continued');
      });
      final next = solo.enqueue<TestState, void>(key: 'next', (ctx) async {
        order.add('next starts');
      });

      async.elapse(const Duration(milliseconds: 10));
      solo.externalSetState(const Working());
      async.elapse(const Duration(milliseconds: 40));
      expect(child.outcome, isNull, reason: 'cleanup is still running');
      expect(next.outcome, isNull, reason: 'the parent still owns the slot');

      async.elapse(const Duration(milliseconds: 50));
      expect(child.outcome, isA<Done<int>>());
      expect(childValue, 7, reason: 'the original handle keeps the value');
      expect(parent.outcome, isA<Cancelled>());
      expect((parent.outcome! as Cancelled).reason, isA<RulesCancelReason>());
      expect(next.outcome, isA<Done<void>>());
      expect(order, [
        'child body ends',
        'cleanup starts',
        'cleanup ends',
        'next starts',
      ]);
    });
  });

  test('run of a used job, after finish, or when cancelled', () {
    runSolo((solo, journal, async) {
      late SoloContext<TestState, TestState> leaked;
      final used = solo.job<TestState, void>(key: 'used', (ctx) async {});
      Object? secondRunError;
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        leaked = ctx;
        ctx.run(used).ignore();
        try {
          ctx.run(used).ignore();
        } on Object catch (error) {
          secondRunError = error;
        }
      });
      async.flushTimers();
      expect(secondRunError, isStateError, reason: 'the job is already used');
      expect(
        () => leaked.run(solo.job<TestState, void>((ctx) async {})),
        throwsStateError,
      );

      final orphan = solo.job<TestState, void>(key: 'orphan', (ctx) async {});
      solo.enqueue<TestState, void>(key: 'cancelled', (ctx) async {
        await delay(100);
        ctx.run(orphan).ignore();
      });
      async.elapse(const Duration(milliseconds: 50));
      solo.current!.cancel();
      async.elapse(const Duration(milliseconds: 50));
      expect(orphan.outcome, isA<Cancelled>());
      expect((orphan.outcome! as Cancelled).reason, isA<ParentCancelReason>());
      expect((orphan.outcome! as Cancelled).started, isFalse);
      expect(orphan.level, 1);
      expect(orphan.isChild, isTrue);
      expect(journal.lines.last, '[cancelled] finished Cancelled(manual)');
    });
  });

  test('a queued job cannot be run as a child', () {
    runSolo((solo, journal, async) {
      final queued = solo.enqueue<TestState, void>(
        key: 'queued',
        (ctx) async {},
      );
      Object? thrown;
      solo.enqueueJob(
        solo.job<TestState, void>(key: 'parent', (ctx) async {
          try {
            ctx.run(queued).ignore();
          } on Object catch (error) {
            thrown = error;
          }
        }),
        first: true,
      );
      async.flushTimers();
      expect(thrown, isA<StateError>());
      expect(queued.outcome, isA<Done<void>>(), reason: 'ran once, by queue');
    });
  });

  test('a solo job is not adopted by a context of the core', () {
    runSolo((solo, journal, async) {
      final child = solo.job<TestState, void>(key: 'child', (ctx) async {});
      Object? thrown;
      ForeignJob<void>((ctx) async {
        try {
          ctx.run(child).ignore();
        } on Object catch (error) {
          thrown = error;
        }
      }).launch();
      async.flushTimers();
      // The job was made by job(...) of the controller: the parent is what
      // is wrong, and the message says so rather than how to make a job.
      expect(
        (thrown! as ArgumentError).message,
        'runs as a child only in a body of the Solo that made it',
      );
      expect(child.outcome, isNull, reason: 'never started, never dropped');
    });
  });

  test('a job of another controller cancelled before its run is still '
      'refused as not ours', () {
    runSolo((solo, journal, async) {
      final other = TestSolo();
      final child = other.job<TestState, void>(key: 'child', (ctx) async {});
      child.cancel().ignore();
      async.flushMicrotasks();
      Object? thrown;
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        try {
          ctx.run(child).ignore();
        } on Object catch (error) {
          thrown = error;
        }
      });
      async.flushTimers();
      expect(child.outcome, isA<Cancelled>());
      expect(thrown, isA<ArgumentError>());
      other.close().ignore();
      async.flushTimers();
    });
  });

  test('a job of this controller cancelled before its run is taken as '
      'cancelled', () {
    runSolo((solo, journal, async) {
      final child = solo.job<TestState, void>(key: 'child', (ctx) async {});
      child.cancel().ignore();
      async.flushMicrotasks();
      final parent = solo.enqueue<TestState, void>(
        key: 'parent',
        (ctx) => ctx.run(child),
      );
      async.flushTimers();
      expect(
        parent.outcome,
        isA<Cancelled>().having(
          (c) => c.reason,
          'reason',
          isA<BodyCancelReason>(),
        ),
      );
    });
  });

  test('a job of a controller cancelled before its run is taken as '
      'cancelled by a parent of the core', () {
    runSolo((solo, journal, async) {
      final outcomes = <String, String>{};
      for (final call in ['run', 'start', 'runAll']) {
        final child = solo.job<TestState, void>(key: call, (ctx) async {});
        child.cancel().ignore();
        async.flushMicrotasks();
        final parent = ForeignJob<void>((ctx) async {
          switch (call) {
            case 'run':
              await ctx.run(child);
            case 'start':
              ctx.start(child);
            default:
              await ctx.runAll([child]);
          }
        })..launch();
        async.flushTimers();
        outcomes[call] = switch (parent.outcome) {
          Cancelled(:final reason) => 'Cancelled(${reason.runtimeType})',
          final other => '$other',
        };
      }
      // The core asks no engine of a job that is over: an engine released
      // before it would take the job in `adoptedBy`. An uncancelled one is
      // still refused with ArgumentError, and so is this one under a parent
      // of the controller that made it.
      expect(outcomes, {
        'run': 'Cancelled(BodyCancelReason)',
        'start': 'Done(null)',
        'runAll': 'Cancelled(BodyCancelReason)',
      });
    });
  });

  test('a queued job cancelled before its run is still refused as taken', () {
    runSolo((solo, journal, async) {
      final gate = Completer<void>();
      Object? thrown;
      solo.enqueue<TestState, void>(key: 'first', (ctx) async {
        await ctx.join(() => gate.future);
      });
      final queued = solo.enqueue<TestState, void>(
        key: 'queued',
        (ctx) async {},
      );
      queued.cancel().ignore();
      async.flushMicrotasks();
      gate.complete();
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        try {
          ctx.run(queued).ignore();
        } on Object catch (error) {
          thrown = error;
        }
      });
      async.flushTimers();
      expect(queued.outcome, isA<Cancelled>());
      expect(thrown, isA<StateError>());
    });
  });

  test('runAll refuses a queued job cancelled before its run as the branch is '
      'taken in', () {
    runSolo((solo, journal, async) {
      final gate = Completer<void>();
      solo.enqueue<TestState, void>(key: 'first', (ctx) async {
        await ctx.join(() => gate.future);
      });
      final queued = solo.enqueue<TestState, void>(
        key: 'queued',
        (ctx) async {},
      );
      queued.cancel().ignore();
      async.flushMicrotasks();
      gate.complete();
      final sound = solo.job<TestState, void>(key: 'sound', (ctx) async {
        await ctx.pause(const Duration(seconds: 1));
      });
      Object? thrownAtTheCall;
      Object? thrownByTheFuture;
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final Future<void> group;
        try {
          group = ctx.runAll([sound, queued]);
        } on Object catch (error) {
          thrownAtTheCall = error;
          return;
        }
        try {
          await group;
        } on Object catch (error) {
          thrownByTheFuture = error;
        }
      });
      async.flushTimers();
      // Only the adoption refuses it, as it refuses a job still waiting in
      // the queue: decision 191.
      expect(thrownAtTheCall, isNull);
      expect(thrownByTheFuture, isA<StateError>());
      expect(
        sound.outcome,
        isA<Cancelled>().having(
          (c) => c.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
    });
  });

  test('a job cancelled before its run is taken as cancelled every time', () {
    runSolo((solo, journal, async) {
      final child = solo.job<TestState, void>(key: 'child', (ctx) async {});
      child.cancel().ignore();
      async.flushMicrotasks();
      final heard = <String>[];
      Future<void> take(
        void Function(SoloContext<TestState, TestState>) call,
      ) => solo.enqueue<TestState, void>((ctx) async {
        try {
          call(ctx);
          await ctx.run(child);
        } on Object catch (error) {
          heard.add(error.runtimeType.toString());
        }
      }).done;
      take((ctx) {}).ignore();
      take((ctx) {}).ignore();
      take((ctx) => ctx.start(child)).ignore();
      async.flushTimers();
      expect(heard, ['Cancelled', 'Cancelled', 'Cancelled']);
    });
  });

  test('a job cancelled before its run stays out of the lane that took it', () {
    fakeAsync((async) {
      final lanes = _TwoLanes();
      final child = lanes.b.job<int, void>((ctx) async {});
      child.cancel().ignore();
      async.flushMicrotasks();
      lanes.a.enqueue<int, void>((ctx) => ctx.run(child)).ignoreFailure();
      async.flushTimers();
      expect(child.lane, isNull);
      lanes.close().ignore();
      async.flushTimers();
    });
  });

  test('solo refuses a job of the core as a child', () {
    runSolo((solo, journal, async) {
      var foreignRan = false;
      final parent = solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        ctx.run(ForeignJob<void>((_) async => foreignRan = true)).ignore();
      })..ignoreFailure();
      async.flushTimers();
      expect(foreignRan, isFalse);
      expect(parent.outcome, isA<Failed>());
      expect((parent.outcome! as Failed).error, isA<ArgumentError>());
    });
  });

  test(
    'a job of a controller has no start: the queue or a parent starts it',
    () async {
      final errors = await compileErrors('''
import 'package:solo/solo.dart';

void attempt(SoloJob<void> job) => job.start();
''');
      // The words around the name are the analyzer's, and they change with
      // it: "The method ... 'SoloJob'" in Dart 3.13, "The member ...
      // 'SoloJob<void>'" in 3.15.
      expect(errors, [contains("'start' isn't defined for the type 'SoloJob")]);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test('a continuation is not a child, and a core job is refused', () {
    runSolo((solo, journal, async) {
      final refusals = <String>[];
      final source = solo.job<TestState, void>(key: 'source', (ctx) async {});
      final tail = source.then<void>((ctx, value) async {});
      // `ctx.run` takes a [ChildJob], and `then` makes none: the compiler
      // turns a continuation away before anything runs.
      expect(tail, isNot(isA<ChildJob<void>>()));
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        for (final job in [
          Job.deferred<void>((_) async {}),
          ForeignJob<void>((_) async {}),
        ]) {
          try {
            ctx.run(job).ignore();
          } on Object catch (error) {
            refusals.add((error as ArgumentError).message.toString());
          }
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(refusals, [_notCreatedHere, _notCreatedHere]);
    });
  });

  test('the waiting list of a parent shrinks as children finish', () {
    fakeAsync((async) {
      // The list of children is protected; the double of the core reads it,
      // and being a subclass is all it takes.
      late final ForeignJob<void> parent;
      final counts = <int>[];
      parent = ForeignJob<void>((ctx) async {
        for (var i = 0; i < 3; i++) {
          await ctx.run(
            ForeignJob<void>(key: 'child$i', (ctx) async {
              await ctx.abandonable(() => delay(10));
            }),
          );
          counts.add(parent.childCount);
        }
      })..launch();
      async.flushTimers();
      expect(parent.outcome, isA<Done<void>>());
      expect(counts, [0, 0, 0], reason: 'each child leaves as it finishes');
    });
  });

  test('a child without a key still shows in the parent outcome', () {
    runSolo(initialState: const Preparing(), (solo, journal, async) {
      final parent = solo.enqueue<Preparing, void>(key: 'parent', (ctx) async {
        await ctx.run(solo.job<Working, void>((ctx) async {}));
      });
      async.flushTimers();
      expect(
        parent.outcome.toString(),
        'Cancelled(body: Job(): Cancelled(rules: is not Working))',
      );
    });
  });

  test('a start rule of a child that throws reaches the observer', () {
    runSolo((solo, journal, async) {
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        try {
          ctx
              .run(
                solo.job<TestState, void>(
                  key: 'child',
                  canStart: (state) => throw StateError('rule boom'),
                  (childCtx) async {},
                ),
              )
              .ignore();
        } on Object catch (_) {
          // The parent handles it and ends `Done`; the failure of the
          // child still has to be heard.
        }
      });
      async.flushTimers();
      final lines = journal.take();
      expect(
        lines,
        containsAllInOrder([
          '> [child] error Bad state: rule boom',
          '> [child] finished Failed(Bad state: rule boom)',
        ]),
      );
      // Once: the core tells the observer of a failure handed in, and
      // `solo` does not tell it again.
      expect(
        lines.where((line) => line.contains('error Bad state: rule boom')),
        hasLength(1),
      );
    });
  });

  test('a start rule that ends the child and then throws is heard', () {
    runSolo((solo, journal, async) {
      Object? thrown;
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        late SoloJob<void> child;
        child = solo.job<TestState, void>(
          key: 'child',
          canStart: (state) {
            child.cancel().ignore();
            throw StateError('rule boom');
          },
          (childCtx) async {},
        );
        try {
          await ctx.run(child);
        } on Object catch (error) {
          thrown = error;
        }
      });
      async.flushTimers();
      expect(thrown, isA<StateError>());
      expect(
        journal.take().where(
          (line) => line == '> [child] error Bad state: rule boom',
        ),
        hasLength(1),
      );
    });
  });

  // The two rules that run code of the caller. The third one, the `W` of
  // the job, is a type test and has nothing to throw with.
  for (final rule in ['canStart', 'keepWhile']) {
    test('a $rule that throws leaves ctx.run before it returns', () {
      runSolo((solo, journal, async) {
        var reachedTheNextLine = false;
        Object? thrown;
        solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
          bool boom(TestState state) => throw StateError('$rule boom');
          try {
            ctx
                .run(
                  solo.job<TestState, void>(
                    key: 'child',
                    canStart: rule == 'canStart' ? boom : null,
                    keepWhile: rule == 'keepWhile' ? boom : null,
                    (childCtx) async {},
                  ),
                )
                .ignore();
            reachedTheNextLine = true;
          } on Object catch (error) {
            thrown = error;
          }
        });
        async.flushTimers();
        expect(
          reachedTheNextLine,
          isFalse,
          reason: 'the error of the rule leaves run, not the Future it returns',
        );
        expect('$thrown', 'Bad state: $rule boom');
      });
    });
  }

  // The chaining example of the page: a continuation cannot write state, so
  // it asks the controller for a job, and that job waits its turn.
  test('a job a continuation asks for goes behind what is already queued', () {
    runSolo((solo, journal, async) {
      final order = <String>[];
      final source = solo.enqueue<TestState, void>(key: 'sync', (ctx) async {
        order.add('sync');
        await ctx.abandonable(() => delay(10));
      });
      source.then<void>((ctx, _) async {
        order.add('then');
        // The shape of the page: a job of the controller, queued by
        // `enqueueJob` from the callback.
        await solo
            .enqueueJob(
              solo.job<TestState, void>(
                key: 'record',
                (recording) async => order.add('record'),
              ),
            )
            .value;
      }).ignoreFailure();
      solo
          .enqueue<TestState, void>(
            key: 'save',
            (ctx) async => order.add('save'),
          )
          .ignoreFailure();
      async.flushTimers();
      expect(order, [
        'sync',
        'save',
        'then',
        'record',
      ], reason: 'the source freed the slot, and save was already waiting');
    });
  });

  test('the Future of run carries the drop of a child nobody awaits', () {
    runSolo((solo, journal, async) {
      Object? fromTheFuture;
      solo.enqueue<TestState, void>(key: 'parent', (ctx) async {
        final child = solo.job<Working, void>(
          key: 'child',
          (childCtx) async {},
        );
        unawaited(
          ctx
              .run(child)
              .then<void>(
                (_) => fromTheFuture = 'done',
                onError: (Object error) => fromTheFuture = error,
              ),
        );
      });
      async.flushTimers();
      expect(fromTheFuture, isA<Cancelled>());
      expect('$fromTheFuture', 'Cancelled(rules: is not Working)');
    });
  });

  // Inherited from `async_job`, whose changelog names the change: a
  // controller's job reads the envelope the way the core does.
  test(
    'a child cancelled under [...].wait takes the parent to ifCancelled',
    () {
      runSolo((solo, journal, async) {
        final handled = <String>[];
        final a = solo.job<TestState, void>(key: 'a', (ctx) => pause(ctx, 100));
        final b = solo.job<TestState, void>(key: 'b', (ctx) => pause(ctx, 100));
        solo.enqueue<TestState, void>(
          key: 'parent',
          (ctx) async => [ctx.run(a), ctx.run(b)].wait,
          ifFailed: (state, error, stackTrace) {
            handled.add('ifFailed ${error.runtimeType}');
            return state;
          },
          ifCancelled: (state, cancelled) {
            handled.add('ifCancelled $cancelled');
            return state;
          },
        );
        async.flushMicrotasks();
        a.cancel();
        async.flushTimers();

        expect(handled, [
          'ifCancelled Cancelled(body: Job(a): Cancelled(manual))',
        ]);
        expect(
          journal.take(),
          anyElement(startsWith('[parent] finished Cancelled')),
        );
      });
    },
  );
}

final class _TwoLanes extends SoloLanes<int> {
  late final SoloLane<int> a;
  late final SoloLane<int> b;

  _TwoLanes() : super(0) {
    a = lane('a');
    b = lane('b');
  }
}
