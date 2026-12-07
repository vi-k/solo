@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:async_job/async_job.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'support/cancel_reason.dart';
import 'support/compile_errors.dart';
import 'support/delay.dart';
import 'support/error_observer.dart';
import 'support/journal.dart';
import 'support/probe_job.dart';

void main() {
  for (final group in [false, true]) {
    final name = group ? 'runAll' : 'run';
    test(
      '$name the body walked away from keeps the parent out of the zone',
      () {
        // The body ends without awaiting the future; the parent is cancelled
        // while it waits for a child that refuses the cascade and ends with a
        // value. Nobody is left to hear the future, so it must not throw the
        // parent's cancellation into the zone.
        final zone = <Object>[];
        Outcome<void>? parent;
        runZonedGuarded(() {
          fakeAsync((async) {
            final job = Job<void>((ctx) async {
              final child = Job.deferred<int>(cancellable: false, (ctx) async {
                await ctx.abandonable(() => delay(50));
                return 1;
              });
              if (group) {
                unawaited(ctx.runAll([child]));
              } else {
                unawaited(ctx.run(child));
              }
            });
            async.elapse(const Duration(milliseconds: 10));
            job.cancel().ignore();
            async.flushTimers();
            parent = job.outcome;
          });
        }, (error, stackTrace) => zone.add(error));
        expect(parent, isA<Cancelled>());
        expect(zone, isEmpty);
      },
    );
  }

  test('the values come back in the order of the list', () {
    fakeAsync((async) {
      List<int>? values;
      Job<void>((ctx) async {
        values = await ctx.runAll([
          // The second one finishes first; the list still decides.
          Job.deferred<int>(key: 'a', (ctx) async {
            await ctx.abandonable(() => delay(50));
            return 1;
          }),
          Job.deferred<int>(key: 'b', (ctx) async => 2),
        ]);
      }).ignoreFailure();
      async.flushTimers();
      expect(values, [1, 2]);
    });
  });

  test('an empty group starts nothing and answers as run would', () {
    fakeAsync((async) {
      List<int>? values;
      Object? fromUnattended;
      Object? fromCancelled;
      Object? fromFinished;
      late JobContext outlived;
      final parent = ProbeJob<void>((ctx) async {
        outlived = ctx;
        values = await ctx.runAll(const <ChildJob<int>>[]);
        ctx.unattended(() {
          try {
            ctx.runAll(const <ChildJob<int>>[]).ignore();
          } on Object catch (error) {
            fromUnattended = error;
          }
        });
        await ctx.abandonable(() => delay(50));
      })..launch();
      async.elapse(const Duration(milliseconds: 10));
      expect(values, isEmpty);
      expect(fromUnattended, isA<StateError>());
      parent.cancelBy(
        Cancelled.by(
          reason: const TestCancelReason('manual'),
          stackTrace: StackTrace.current,
        ),
      );
      try {
        outlived.runAll(const <ChildJob<int>>[]).ignore();
      } on Object catch (error) {
        fromCancelled = error;
      }
      async.elapse(const Duration(milliseconds: 10));
      try {
        outlived.runAll(const <ChildJob<int>>[]).ignore();
      } on Object catch (error) {
        fromFinished = error;
      }
      expect(fromCancelled, isA<Cancelled>());
      expect(fromFinished, isA<StateError>());
    });
  });

  test('a failing branch stops its siblings before it ends itself', () {
    fakeAsync((async) {
      final descendant = Completer<void>();
      var groupReturned = false;
      Object? thrown;
      final failing = Job.deferred<int>(key: 'a', (ctx) async {
        // A descendant of its own, held by the test: the branch cannot end
        // while it runs, and a failure does not cascade onto it.
        ctx
            .run(
              Job.deferred<void>(
                key: 'a-child',
                (ctx) => ctx.join(() => descendant.future),
              ),
            )
            .ignore();
        throw StateError('boom');
      });
      final neighbour = Job.deferred<int>(key: 'b', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 2;
      });
      Job<void>((ctx) async {
        try {
          await ctx.runAll([failing, neighbour]);
        } on Object catch (error) {
          thrown = error;
        }
        groupReturned = true;
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 20));
      expect(
        neighbour.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
        reason: 'the neighbour is stopped while the source is still running',
      );
      expect(failing.isFinished, isFalse, reason: 'it waits for its own child');
      expect(groupReturned, isFalse);
      descendant.complete();
      async.flushTimers();
      expect(thrown, isA<StateError>());
    });
  });

  test('the list is read once, by copy, before the first start', () {
    fakeAsync((async) {
      var passes = 0;
      Iterable<ChildJob<int>> twice() sync* {
        passes++;
        yield Job.deferred<int>(key: 'a', (ctx) async => 1);
        yield Job.deferred<int>(key: 'b', (ctx) async => 2);
      }

      List<int>? values;
      Job<void>((ctx) async {
        values = await ctx.runAll(twice());
      }).ignoreFailure();
      async.flushTimers();
      expect(values, [1, 2]);
      expect(passes, 1);
    });
    fakeAsync((async) {
      // The body of the first branch appends to the list the snapshot was
      // made from: the group neither starts the newcomer nor waits for it.
      final source = <ChildJob<int>>[];
      final extra = Job.deferred<int>(key: 'extra', (ctx) async => 99);
      source
        ..add(
          Job.deferred<int>(key: 'a', (ctx) async {
            source.add(extra);
            return 1;
          }),
        )
        ..add(Job.deferred<int>(key: 'b', (ctx) async => 2));
      List<int>? values;
      Job<void>((ctx) async {
        values = await ctx.runAll(source);
      }).ignoreFailure();
      async.flushTimers();
      expect(values, [1, 2]);
      expect(extra.outcome, isNull);
      expect(extra.isRunning, isFalse);
    });
    fakeAsync((async) {
      // The generator throws half way through: the same object comes out,
      // synchronously, and nothing that was listed before it has started.
      final boom = StateError('generator');
      final first = Job.deferred<int>(key: 'a', (ctx) async => 1);
      Iterable<ChildJob<int>> broken() sync* {
        yield first;
        throw boom;
      }

      Object? thrown;
      Job<void>((ctx) async {
        try {
          ctx.runAll(broken()).ignore();
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushMicrotasks();
      expect(thrown, same(boom));
      expect(first.outcome, isNull);
      expect(first.isRunning, isFalse);
    });
  });

  test('a branch twice in the list is named by both of its places', () {
    fakeAsync((async) {
      final first = Job.deferred<int>((ctx) async => 1);
      final repeated = Job.deferred<int>((ctx) async => 2);
      Object? thrown;
      Job<void>((ctx) async {
        try {
          await ctx.runAll([
            first,
            repeated,
            Job.deferred((ctx) async => 3),
            repeated,
          ]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(
        '$thrown',
        'Invalid argument (children): is in the group more than once, '
            'at 1 and at 3: "Job()"',
      );
      for (final job in [first, repeated]) {
        job.cancel().ignore();
      }
      async.flushTimers();
    });
  });

  test('an ArgumentError or a StateError leaves the jobs untouched', () {
    fakeAsync((async) {
      final repeated = Job.deferred<int>((ctx) async => 1);
      final late = Job.deferred<int>((ctx) async => 2);
      late JobContext ended;
      Job<void>((ctx) async {
        ended = ctx;
        expect(() => ctx.runAll([repeated, repeated]), throwsArgumentError);
      }).ignoreFailure();
      async.flushTimers();
      expect(() => ended.run(late), throwsStateError);

      final settled = <String>[];
      repeated.done.then((outcome) => settled.add('repeated $outcome'));
      late.done.then((outcome) => settled.add('late $outcome'));
      async.flushTimers();
      expect(settled, isEmpty, reason: 'nobody started or cancelled them');

      repeated.start();
      late.cancel().ignore();
      async.flushTimers();
      expect(settled, ['late Cancelled(manual)', 'repeated Done(1)']);
    });
  });

  test('the same child twice is refused before anything starts', () {
    fakeAsync((async) {
      final child = Job.deferred<int>(key: 'a', (ctx) async => 1);
      Object? thrown;
      Job<void>((ctx) async {
        try {
          ctx.runAll([child, child]).ignore();
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushMicrotasks();
      expect(thrown, isA<ArgumentError>());
      expect(child.outcome, isNull);
      expect(child.isRunning, isFalse);
    });
    fakeAsync((async) {
      // Two different jobs of a domain that compare equal by key are two
      // branches, not a repeat: the comparison is by identity.
      List<int>? values;
      Job<void>((ctx) async {
        values = await ctx.runAll([
          KeyedJob<int>(key: 'twin', (ctx) async => 1),
          KeyedJob<int>(key: 'twin', (ctx) async => 2),
        ]);
      }).ignoreFailure();
      async.flushTimers();
      expect(values, [1, 2]);
    });
  });

  for (final escapes in [false, true]) {
    test('a real failure beats a cancellation, whenever it arrives, '
        'escapes: $escapes', () {
      fakeAsync((async) {
        final journal = JobJournal();
        final selected = StateError('selected');
        final cancelled = Job.deferred<int>(key: 'b', (ctx) async {
          await ctx.abandonable(() => delay(1000));
          return 2;
        });
        final failing = Job.deferred<int>(key: 'a', cancellable: false, (
          ctx,
        ) async {
          await ctx.abandonable(() => delay(50));
          throw selected;
        });
        Object? thrown;
        final parent = Job<void>(key: 'parent', observer: journal, (ctx) async {
          if (escapes) {
            await ctx.runAll([failing, cancelled]);
            return;
          }
          try {
            await ctx.runAll([failing, cancelled]);
          } on Object catch (error) {
            thrown = error;
          }
        })..ignoreFailure();
        async.elapse(const Duration(milliseconds: 10));
        cancelled.cancel().ignore();
        async.flushTimers();
        expect(cancelled.outcome, isA<Cancelled>());
        expect(failing.outcome, isA<Failed>());
        if (!escapes) {
          expect(thrown, same(selected));
          expect(parent.outcome, isA<Done<void>>());
        }
        expect(
          journal.take().where((line) => line.contains('error')).toList(),
          escapes
              ? [
                  '> [a] error Bad state: selected',
                  '[parent] error Bad state: selected',
                ]
              : ['> [a] error Bad state: selected'],
          reason:
              'the branch tells the observer, and the group never '
              'retells what the caller received',
        );
      });
    });
  }

  test('a failure covered by the stop does not beat a real cancellation', () {
    final zone = <Object>[];
    final journal = JobJournal();
    final covered = StateError('covered');
    Object? thrown;
    Outcome<int>? acceptingOutcome;
    Outcome<int>? foreignOutcome;
    runZonedGuarded(() {
      fakeAsync((async) {
        final accepting = Job.deferred<int>(key: 'a', (ctx) async {
          try {
            await ctx.abandonable(() => delay(1000));
            return 1;
          } finally {
            // The point of the run: a failure after the mark leaves the
            // outcome to the cancellation the branch accepted.
            // ignore: throw_in_finally
            throw covered;
          }
        });
        final foreign = Job.deferred<int>(key: 'b', (ctx) async {
          await ctx.abandonable(() => delay(1000));
          return 2;
        });
        Job<void>(key: 'parent', observer: journal, (ctx) async {
          try {
            await ctx.runAll([accepting, foreign]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.elapse(const Duration(milliseconds: 10));
        foreign.cancel().ignore();
        async.flushTimers();
        acceptingOutcome = accepting.outcome;
        foreignOutcome = foreign.outcome;
      });
    }, (error, stackTrace) => zone.add(error));
    // Outside the guarded zone, every one of them: an `expect` that fails
    // inside it is caught by the handler, added to `zone`, and never fails
    // the test.
    expect(
      acceptingOutcome,
      isA<Cancelled>().having(
        (cancelled) => cancelled.reason,
        'reason',
        isA<SiblingCancelReason>(),
      ),
      reason: 'the cancellation the branch accepted is its outcome',
    );
    expect(thrown, same(foreignOutcome));
    expect(journal.take().where((line) => line.contains('error')).toList(), [
      '> [a] error Bad state: covered',
    ], reason: 'the observer hears it once, from the branch');
    expect(
      zone,
      [same(covered)],
      reason:
          'the outcome does not carry it, so the branch answers for it, '
          'and ignoreFailure on the parent does not reach the branch',
    );
  });

  test('the cancellation that comes out names the branch it came from', () {
    fakeAsync((async) {
      final descendant = Completer<void>();
      final branch = Job.deferred<int>(key: 'b', (ctx) async {
        ctx
            .run(
              Job.deferred<void>(
                key: 'b-child',
                (ctx) => ctx.join(() => descendant.future),
              ),
            )
            .ignore();
        // A value, and the early seam hears one. A body that cancelled itself
        // would not do here: it is marked the moment it does, and from then on
        // nothing replaces the reason it chose.
        return 1;
      });
      Object? thrown;
      Job<void>((ctx) async {
        try {
          await ctx.runAll([branch]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 10));
      // The outcome of the branch is replaced while it waits for its own
      // child: the outcome the early seam saw is not the one that ends it,
      // and only the second one may come out.
      branch.cancel(reason: const TestCancelReason('outside')).ignore();
      descendant.complete();
      async.flushTimers();
      expect(thrown, same(branch.outcome));
      expect(
        thrown,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<TestCancelReason>(),
        ),
      );
    });
    fakeAsync((async) {
      // The same cancellation let out of the body of the parent: the
      // core classifies it, finds the branch behind it and says so.
      var heardCancelled = 0;
      final branch = Job.deferred<int>(key: 'b', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 1;
      });
      final parent =
          Job<void>(key: 'parent', (ctx) async {
              await ctx.runAll([branch]);
            })
            ..ignoreFailure()
            ..whenCancelled((_) => heardCancelled++);
      async.elapse(const Duration(milliseconds: 10));
      branch.cancel(reason: const TestCancelReason('outside')).ignore();
      async.flushTimers();
      expect(
        parent.outcome,
        isA<Cancelled>()
            .having(
              (cancelled) => cancelled.reason,
              'reason',
              isA<BodyCancelReason>().having(
                (reason) => reason.cause,
                'cause',
                same(branch.outcome),
              ),
            )
            .having(
              (cancelled) => cancelled.description,
              'description',
              startsWith('Job(b): '),
            ),
      );
      expect(heardCancelled, 1);
    });
  });

  for (final listOrder in ['ab', 'ba']) {
    for (final finishOrder in ['ab', 'ba']) {
      test('the first outcome to arrive wins, whatever the list order, '
          'listOrder: $listOrder, finishOrder: $finishOrder', () {
        fakeAsync((async) {
          final gates = {'a': Completer<void>(), 'b': Completer<void>()};
          final errors = {'a': StateError('a'), 'b': StateError('b')};
          ChildJob<int> branch(String name) =>
              Job.deferred<int>(key: name, cancellable: false, (ctx) async {
                ctx.onDispose(() => gates[name]!.future);
                throw errors[name]!;
              });

          final a = branch('a');
          final b = branch('b');
          Object? thrown;
          // An observer that answers, so that the failure the group does
          // not throw stops there: where it goes is criterion ten's
          // business.
          Job<void>(observer: ErrorObserver.answering(<Object>[]), (ctx) async {
            try {
              await ctx.runAll(listOrder == 'ab' ? [a, b] : [b, a]);
            } on Object catch (error) {
              thrown = error;
            }
          }).ignoreFailure();
          async.flushMicrotasks();
          // The test decides the order the group learns the outcomes in.
          gates[finishOrder[0]]!.complete();
          async.flushMicrotasks();
          gates[finishOrder[1]]!.complete();
          async.flushTimers();
          expect(
            thrown,
            same(errors[finishOrder[0]]),
            reason: 'list $listOrder, finish $finishOrder',
          );
        });
      });
    }
  }

  test('the stop is cooperative and reaches only what listens', () {
    fakeAsync((async) {
      var written = false;
      final neighbour = Job.deferred<void>(key: 'b', (ctx) async {
        final device = Completer<void>();
        Timer? timer;
        ctx.onCancel(() {
          timer?.cancel();
          if (!device.isCompleted) device.complete();
        });
        await ctx.join(() {
          timer = Timer(const Duration(milliseconds: 100), () {
            written = true;
            if (!device.isCompleted) device.complete();
          });
          return device.future;
        });
      });
      Job<void>((ctx) async {
        try {
          await ctx.runAll([
            Job.deferred<void>(key: 'a', (ctx) async => throw StateError('go')),
            neighbour,
          ]);
        } on Object catch (_) {
          // The failure is the point of the run, not what it checks.
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(written, isFalse, reason: 'the operation was handed the stop');
    });
    fakeAsync((async) {
      // The other half, and it is a boundary rather than a defect: a
      // branch that walks away from its operation ends, and the operation
      // plays out.
      var written = false;
      final neighbour = Job.deferred<void>(key: 'b', (ctx) async {
        await ctx.abandonable(() async {
          await delay(100);
          written = true;
        });
      });
      Job<void>((ctx) async {
        try {
          await ctx.runAll([
            Job.deferred<void>(key: 'a', (ctx) async => throw StateError('go')),
            neighbour,
          ]);
        } on Object catch (_) {
          // As above.
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(written, isTrue);
    });
  });

  test('a cancellation this call asked for never comes out of it', () {
    final zone = <Object>[];
    final errors = <Object>[];
    Object? thrown;
    Outcome<int>? foreignOutcome;
    var stoppedFinishedFirst = false;
    var foreignStillHeldUp = false;
    runZonedGuarded(() {
      fakeAsync((async) {
        final tail = Completer<void>();
        // The branch the group stops finishes first; the branch somebody
        // else cancelled finishes last. Without the filter the first one
        // would be chosen.
        final stopped = Job.deferred<int>(key: 'a', (ctx) async {
          await ctx.abandonable(() => delay(1000));
          return 1;
        });
        final foreign = Job.deferred<int>(key: 'b', (ctx) async {
          ctx.onDispose(() => tail.future);
          await ctx.abandonable(() => delay(1000));
          return 2;
        });
        Job<void>(key: 'parent', observer: ErrorObserver(errors), (ctx) async {
          try {
            await ctx.runAll([stopped, foreign]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.elapse(const Duration(milliseconds: 10));
        foreign.cancel(reason: const TestCancelReason('outside')).ignore();
        async.elapse(const Duration(milliseconds: 10));
        stoppedFinishedFirst = stopped.isFinished;
        foreignStillHeldUp = !foreign.isFinished;
        tail.complete();
        async.flushTimers();
        foreignOutcome = foreign.outcome;
      });
    }, (error, stackTrace) => zone.add(error));
    expect(stoppedFinishedFirst, isTrue, reason: 'ours arrives first');
    expect(foreignStillHeldUp, isTrue, reason: 'the other is held up');
    expect(thrown, same(foreignOutcome));
    expect(errors, isEmpty);
    expect(zone, isEmpty, reason: 'a cancellation is nobody’s failure');
  });

  test('a cancellation nobody asked for is trouble, whatever it wears', () {
    fakeAsync((async) {
      // The stop is recognised by whom this call asked, not by the kind of
      // reason the cancellation carries: `SiblingCancelReason` is public,
      // and anyone may build one.
      var neighbourFinishedItsWork = false;
      final neighbour = Job.deferred<int>(key: 'a', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        neighbourFinishedItsWork = true;
        return 1;
      });
      final foreign = Job.deferred<int>(key: 'b', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 2;
      });
      Object? thrown;
      Job<void>(key: 'parent', (ctx) async {
        try {
          await ctx.runAll([neighbour, foreign]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 10));
      foreign
          .cancel(reason: const SiblingCancelReason(cause: 'another group'))
          .ignore();
      async.flushTimers();
      expect(thrown, same(foreign.outcome));
      expect(
        neighbour.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
      expect(
        neighbourFinishedItsWork,
        isFalse,
        reason: 'the neighbour was stopped at once, not left to run out',
      );
    });
  });

  test('a branch registers on arrival what a child of its own opened', () {
    // The promise of `doc/groups.md`: the branch that did not take the
    // resource itself is covered by the same recipe as anyone else, and
    // then everything the group promises holds for it too.
    final closed = <String>[];
    late Job<void> group;
    fakeAsync((async) {
      final opener = Job.deferred<String>(
        key: 'opener',
        (ctx) => ctx.abandonable(() => 'db', discard: closed.add),
      );
      final taker = Job.deferred<String>(
        key: 'taker',
        (ctx) => ctx.abandonable(() => ctx.run(opener), discard: closed.add),
      );
      final bad = Job.deferred<String>(key: 'bad', (ctx) async {
        await ctx.abandonable(() => delay(10));
        throw StateError('boom');
      });
      group = Job<void>(key: 'group', observer: ErrorObserver(<Object>[]), (
        ctx,
      ) async {
        await ctx.runAll([taker, bad]);
      })..ignoreFailure();
      async.flushTimers();
    });
    expect(group.outcome, isA<Failed>());
    expect(closed, [
      'db',
    ], reason: 'the branch closed it once, and before the group returned');
  });

  test('a branch the group stopped never gives the group its outcome', () {
    fakeAsync((async) {
      // The request to stop can lose: a cancellation from elsewhere was
      // already held inside `uncancellable` and lands first. The branch
      // then ends with somebody else's object — and it is still the stop
      // this call asked for, so it is not what the group gives back.
      final inside = Completer<void>();
      final tail = Completer<void>();
      final stopped = Job.deferred<int>(key: 'b', (ctx) async {
        await ctx.uncancellable(() => inside.future);
        return 2;
      });
      final source = Job.deferred<int>(key: 'a', (ctx) async {
        ctx.onDispose(() => tail.future);
        await ctx.abandonable(() => delay(10));
        throw const Cancelled('a gave up');
      });
      Object? thrown;
      Job<void>(key: 'parent', (ctx) async {
        try {
          await ctx.runAll([source, stopped]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 5));
      // Held, not accepted: the branch is inside an uncancellable step.
      stopped.cancel(reason: const TestCancelReason('outside')).ignore();
      async.elapse(const Duration(milliseconds: 20));
      inside.complete();
      async.elapse(const Duration(milliseconds: 10));
      expect(stopped.isFinished, isTrue, reason: 'it ends first of the two');
      expect(source.isFinished, isFalse);
      tail.complete();
      async.flushTimers();
      expect(
        stopped.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<TestCancelReason>(),
        ),
        reason: "the request lost: the object is not the group's",
      );
      expect(
        thrown,
        same(source.outcome),
        reason: 'and the group still gives back the branch nobody stopped',
      );
    });
  });

  for (final dropOrder in ['ab', 'ba']) {
    test('between two cancellations the first one to arrive wins, '
        'dropOrder: $dropOrder', () {
      fakeAsync((async) {
        // Two branches are ended by hand while they stand at the second
        // barrier, one after the other in the same synchronous burst. The
        // group asked neither of them to stop, so both are outcomes of its
        // own; the one it learned first is the one it gives back.
        final gate = Completer<void>();
        final cancellations = {
          for (final name in ['a', 'b'])
            name: Cancelled.by(
              reason: TestCancelReason('dropped-$name'),
              stackTrace: StackTrace.current,
            ),
        };
        final dropped = {
          for (final name in ['a', 'b'])
            name: ProbeJob<int>(key: name, (ctx) async => 1),
        };
        // The slow branch keeps the group in the first pass, so the other
        // two are standing at the second barrier when they are dropped.
        final slow = Job.deferred<int>(key: 'slow', (ctx) async {
          ctx.onDispose(() => gate.future);
          return 3;
        });
        Object? thrown;
        Job<void>(key: 'parent', (ctx) async {
          try {
            await ctx.runAll(<ChildJob<int>>[
              dropped['a']!,
              dropped['b']!,
              slow,
            ]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.flushMicrotasks();
        expect(dropped['a']!.isFinished, isFalse, reason: 'both are held');
        dropped[dropOrder[0]]!.drop(cancellations[dropOrder[0]]!);
        dropped[dropOrder[1]]!.drop(cancellations[dropOrder[1]]!);
        gate.complete();
        async.flushTimers();
        expect(
          thrown,
          same(cancellations[dropOrder[0]]),
          reason: 'drop order $dropOrder',
        );
        expect(
          slow.outcome,
          isA<Cancelled>().having(
            (cancelled) => cancelled.reason,
            'reason',
            isA<SiblingCancelReason>(),
          ),
          reason: 'and the branch the group stopped is not in the running',
        );
      });
    });
  }

  test('a failure the group received and did not throw is not lost', () {
    fakeAsync((async) {
      // Answering: this half counts the announcements, and the zone below
      // is where the one nobody received goes.
      final journal = JobJournal(answers: true);
      final chosen = StateError('chosen');
      final other = StateError('other');
      Job<void>(key: 'parent', observer: journal, (ctx) async {
        try {
          await ctx.runAll([
            Job.deferred<int>(key: 'a', (ctx) async => throw chosen),
            Job.deferred<int>(key: 'b', cancellable: false, (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw other;
            }),
          ]);
        } on Object catch (_) {
          // Checked through the journal below.
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(
        journal.take().where((line) => line.contains('error')).toList(),
        ['> [a] error Bad state: chosen', '> [b] error Bad state: other'],
        reason:
            'each branch announces its own failure once, and the group '
            'announces neither',
      );
    });
    final zone = <Object>[];
    runZonedGuarded(() {
      fakeAsync((async) {
        final chosen = StateError('chosen');
        final other = StateError('other');
        Job<void>(key: 'parent', (ctx) async {
          try {
            await ctx.runAll([
              Job.deferred<int>(key: 'a', (ctx) async => throw chosen),
              Job.deferred<int>(key: 'b', cancellable: false, (ctx) async {
                await ctx.abandonable(() => delay(50));
                throw other;
              }),
            ]);
          } on Object catch (_) {
            // Checked through the zone below.
          }
        }).ignoreFailure();
        async.flushTimers();
      });
    }, (error, stackTrace) => zone.add(error));
    // Outside the guarded zone: an `expect` that fails inside it lands in
    // the handler and is counted as a zone error instead of failing.
    expect(
      zone.map((error) => '$error').toList(),
      ['Bad state: other'],
      reason:
          'with nobody watching, the one nobody received goes to the '
          'zone, once',
    );
  });

  for (final withObserver in [false, true]) {
    test('a failure that never went through a body is not lost either, '
        'withObserver: $withObserver', () {
      final zone = <Object>[];
      final heard = <Object>[];
      final chosen = StateError('chosen');
      final other = StateError('other');
      runZonedGuarded(() {
        fakeAsync((async) {
          // An engine may end a branch by hand while it stands at a barrier.
          // Such a failure went through no body, so nobody announced it: the
          // group is the last one holding it.
          final gate = Completer<void>();
          final dropped = {
            for (final name in ['a', 'b'])
              name: ProbeJob<int>(key: name, (ctx) async => 1),
          };
          final slow = Job.deferred<int>(key: 'slow', (ctx) async {
            ctx.onDispose(() => gate.future);
            return 3;
          });
          Job<void>(
            key: 'parent',
            observer: withObserver ? ErrorObserver(heard) : null,
            (ctx) async {
              try {
                await ctx.runAll(<ChildJob<int>>[
                  dropped['a']!,
                  dropped['b']!,
                  slow,
                ]);
              } on Object catch (_) {
                // Which one comes out is settled by the arrival order.
              }
            },
          ).ignoreFailure();
          async.flushMicrotasks();
          dropped['a']!.drop(Failed(chosen, StackTrace.current));
          dropped['b']!.drop(Failed(other, StackTrace.current));
          gate.complete();
          async.flushTimers();
        });
      }, (error, stackTrace) => zone.add(error));
      // Outside the guarded zone: a failing `expect` inside it would be
      // swallowed by the handler and never fail the test.
      expect(
        heard.where((error) => identical(error, other)).length,
        withObserver ? 1 : 0,
        reason: 'observer: $withObserver',
      );
      expect(
        zone.where((error) => identical(error, other)).length,
        1,
        reason:
            'an observer that only watches answers for nothing: '
            'observer: $withObserver',
      );
    });
  }

  test(
    'a job that starts itself is no branch: the compiler turns it away',
    () async {
      final errors = await compileErrors('''
import 'package:async_job/async_job.dart';

final parent = Job<void>((ctx) async {
  final branches = [Job<int>((ctx) async => 1)];
  await ctx.runAll(branches);
});
''');
      const refusal =
          "The argument type 'List<Job<int>>' can't be assigned to "
          "the parameter type 'Iterable<ChildJob<dynamic>>'.";
      expect(errors, [refusal]);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test('a handle the core refuses is refused before any branch starts', () {
    fakeAsync((async) {
      final waiting = <ChildJob<int>>[
        Job.deferred<int>(key: 'a', (ctx) async => 1),
        Job.deferred<int>(key: 'b', (ctx) async => 2),
      ];
      // The third handle is already running: that needs no adoption to
      // see.
      final refused = Job.deferred<int>(key: 'c', (ctx) async => 3)..start();
      Object? thrown;
      Job<void>((ctx) async {
        try {
          await ctx.runAll([...waiting, refused]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<StateError>());
      expect('$thrown', contains('Job(c)'), reason: 'named, not its class');
      for (final branch in waiting) {
        expect(branch.isRunning || branch.isFinished, isFalse);
      }
    });
  });

  test('under a cancelled parent every branch is turned away', () {
    fakeAsync((async) {
      final branches = <ChildJob<int>>[
        Job.deferred<int>(key: 'a', (ctx) async => 1),
        Job.deferred<int>(key: 'b', (ctx) async => 2),
        Job.deferred<int>(key: 'c', (ctx) async => 3),
      ];
      Object? thrown;
      Job<void>((ctx) async {
        ctx.job.cancel().ignore();
        try {
          await ctx.runAll(branches);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<Cancelled>());
      for (final branch in branches) {
        expect(
          branch.outcome,
          isA<Cancelled>()
              .having((c) => c.started, 'started', isFalse)
              .having((c) => c.reason, 'reason', isA<ParentCancelReason>()),
          reason: 'nobody would ever start it',
        );
      }
    });
  });

  test('under a cancelled parent an engine refusal still comes out', () {
    fakeAsync((async) {
      final turnedAway = Job.deferred<int>(key: 'b', (ctx) async => 2);
      Object? thrown;
      Job<void>((ctx) async {
        ctx.job.cancel().ignore();
        try {
          await ctx.runAll([
            UnadoptableJob<int>(key: 'a', (ctx) async => 1),
            turnedAway,
          ]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<ArgumentError>(), reason: 'what run would give');
      expect(turnedAway.outcome, isA<Cancelled>());
    });
  });

  test('a parent cancelled while the list starts turns the rest away', () {
    fakeAsync((async) {
      late final ChildJob<int> tail;
      Object? thrown;
      Job<void>((ctx) async {
        tail = Job.deferred<int>(key: 'c', (ctx) async => 3);
        try {
          await ctx.runAll([
            // Cancels the parent before its first `await`, inside the start.
            Job.deferred<int>(key: 'a', (c) {
              ctx.job.cancel().ignore();
              return Future.value(1);
            }),
            Job.deferred<int>(key: 'b', (ctx) async => 2),
            tail,
          ]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<Cancelled>());
      expect(tail.outcome, isA<Cancelled>(), reason: 'nobody would start it');
    });
  });

  test('the same handle twice is named in the refusal', () {
    fakeAsync((async) {
      final twice = Job.deferred<int>(key: 'a', (ctx) async => 1);
      Object? thrown;
      Job<void>((ctx) async {
        try {
          await ctx.runAll([twice, twice]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<ArgumentError>());
      expect('$thrown', contains('Job(a)'));
    });
  });

  test('a refusal of admission stops whatever already started', () {
    fakeAsync((async) {
      final started = <ChildJob<int>>[
        Job.deferred<int>(key: 'a', (ctx) async {
          await ctx.abandonable(() => delay(1000));
          return 1;
        }),
        Job.deferred<int>(key: 'b', (ctx) async {
          await ctx.abandonable(() => delay(1000));
          return 2;
        }),
      ];
      // The third handle is a job of this core, and its engine refuses the
      // parent: a refusal that only the adoption itself can give, after the
      // first two have started.
      final refused = UnadoptableJob<int>(key: 'c', (ctx) async => 3);
      Object? thrown;
      final zone = <Object>[];
      runZonedGuarded(() {
        Job<void>((ctx) async {
          try {
            await ctx.runAll([...started, refused]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.flushTimers();
      }, (error, stackTrace) => zone.add(error));
      expect(thrown, isA<ArgumentError>());
      for (final branch in started) {
        expect(
          branch.outcome,
          isA<Cancelled>().having(
            (cancelled) => cancelled.reason,
            'reason',
            isA<SiblingCancelReason>(),
          ),
        );
      }
      expect(zone, isEmpty);
    });
    final zone = <Object>[];
    Object? refusal;
    Outcome<int>? stubbornOutcome;
    runZonedGuarded(() {
      fakeAsync((async) {
        // A branch that refuses the stop and then fails: the refusal of
        // admission is still what comes out, and the failure is not lost.
        final other = StateError('other');
        final stubborn = Job.deferred<int>(key: 'a', cancellable: false, (
          ctx,
        ) async {
          await ctx.abandonable(() => delay(50));
          throw other;
        });
        final refused = UnadoptableJob<int>(key: 'c', (ctx) async => 3);
        Object? thrown;
        Job<void>((ctx) async {
          try {
            await ctx.runAll([stubborn, refused]);
          } on Object catch (error) {
            thrown = error;
          }
        }).ignoreFailure();
        async.flushTimers();
        refusal = thrown;
        stubbornOutcome = stubborn.outcome;
      });
    }, (error, stackTrace) => zone.add(error));
    expect(refusal, isA<ArgumentError>());
    expect(stubbornOutcome, isA<Failed>());
    expect(zone.map((error) => '$error').toList(), ['Bad state: other']);
  });

  test('the cancellation of the parent wins over the group', () {
    fakeAsync((async) {
      // In the middle of the waiting.
      final errors = <Object>[];
      final branches = [
        for (final key in ['a', 'b'])
          Job.deferred<int>(key: key, (ctx) async {
            await ctx.abandonable(() => delay(1000));
            return 1;
          }),
      ];
      Cancelled? accepted;
      final parent =
          Job<void>(
              key: 'parent',
              observer: ErrorObserver(errors),
              (ctx) async => ctx.runAll(branches),
            )
            ..ignoreFailure()
            ..whenCancelled((cancelled) => accepted = cancelled);
      async.elapse(const Duration(milliseconds: 10));
      parent.cancel().ignore();
      async.flushTimers();
      expect(parent.outcome, same(accepted));
      for (final branch in branches) {
        expect(
          branch.outcome,
          isA<Cancelled>().having(
            (cancelled) => cancelled.reason,
            'reason',
            isA<ParentCancelReason>(),
          ),
        );
      }
      expect(errors, isEmpty);
    });
    fakeAsync((async) {
      // The cancellation arrives when the error is already chosen, and it
      // wins: that is the rule of the core, not of the group.
      final errors = <Object>[];
      final held = Completer<void>();
      final parent = Job<void>(
        key: 'parent',
        observer: ErrorObserver(errors),
        (ctx) async => ctx.runAll([
          Job.deferred<int>(key: 'a', (ctx) async => throw StateError('boom')),
          Job.deferred<int>(key: 'b', (ctx) async {
            ctx.onDispose(() => held.future);
            await ctx.abandonable(() => delay(1000));
            return 2;
          }),
        ]),
      )..ignoreFailure();
      async.elapse(const Duration(milliseconds: 10));
      parent.cancel().ignore();
      held.complete();
      async.flushTimers();
      expect(parent.outcome, isA<Cancelled>());
    });
    fakeAsync((async) {
      // After the commit: the list is already in the caller's hands, and
      // nothing the cancellation does can take the resources back.
      var closes = 0;
      List<String>? values;
      final parent = Job<void>(key: 'parent', (ctx) async {
        values = await ctx.runAll([
          for (final key in ['a', 'b'])
            Job.deferred<String>(
              key: key,
              (ctx) =>
                  ctx.abandonable(() async => key, discard: (_) => closes++),
            ),
        ]);
        await ctx.abandonable(() => delay(1000));
      })..ignoreFailure();
      async.elapse(const Duration(milliseconds: 10));
      expect(values, ['a', 'b']);
      parent.cancel().ignore();
      async.flushTimers();
      expect(parent.outcome, isA<Cancelled>());
      expect(closes, 0, reason: 'the values were handed over before it came');
    });
  });

  for (final trigger in ['cancel', 'rules', 'reentrant']) {
    test('the group checks the parent before it commits, and reads again, '
        'trigger: $trigger', () {
      fakeAsync((async) {
        var continued = false;
        var closes = 0;
        List<int>? values;
        Object? thrown;
        final stubborn = [
          for (final key in ['a', 'b'])
            Job.deferred<int>(key: key, cancellable: trigger == 'reentrant', (
              ctx,
            ) async {
              await ctx.abandonable(() => delay(50));
              // A resource taken for the caller: on every one of these
              // paths the caller gets an error instead, so the branch
              // has to close it itself.
              return ctx.abandonable(() async => 1, discard: (_) => closes++);
            }),
        ];
        late CheckingContext context;
        final parent = CheckingJob<void>(key: 'parent', (ctx) async {
          context = ctx;
          try {
            values = await ctx.runAll(stubborn);
            continued = true;
          } on Object catch (error) {
            thrown = error;
          }
        })..launch();
        switch (trigger) {
          case 'cancel':
            // The parent is already cancelled, and both branches refused
            // the cascade and kept their values.
            async.elapse(const Duration(milliseconds: 10));
            parent.cancelBy(
              Cancelled.by(
                reason: const TestCancelReason('outside'),
                stackTrace: StackTrace.current,
              ),
            );
          case 'rules':
            // The parent is not marked at all, and the rules of the domain
            // refuse when the group asks.
            context.rules = () => throw const Cancelled('keepWhile');
          case 'reentrant':
            // The rules answer yes and cancel a branch on the way.
            context.rules = () => stubborn.first.cancel().ignore();
        }
        async.flushTimers();
        expect(continued, isFalse, reason: trigger);
        expect(values, isNull, reason: trigger);
        expect(thrown, isA<Cancelled>(), reason: trigger);
        expect(
          closes,
          trigger == 'reentrant' ? 2 : 0,
          reason: trigger == 'reentrant'
              ? 'both branches took the stop and closed what they held'
              : 'both refused the stop and hand their values over through '
                    'their own `value`: the named boundary of cancellable '
                    'false',
        );
      });
    });
  }

  test('a cancellation from outside a branch comes out as it is', () {
    fakeAsync((async) {
      final outside = Job.deferred<int>(key: 'b', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 2;
      });
      final neighbour = Job.deferred<int>(key: 'a', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 1;
      });
      final parent = Job<void>(
        key: 'parent',
        (ctx) async => ctx.runAll([neighbour, outside]),
      )..ignoreFailure();
      async.elapse(const Duration(milliseconds: 10));
      outside.cancel(reason: const TestCancelReason('outside')).ignore();
      async.flushTimers();
      expect(
        parent.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<BodyCancelReason>().having(
            (reason) => reason.cause,
            'cause',
            same(outside.outcome),
          ),
        ),
      );
      expect(
        neighbour.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
    });
  });

  test('a resource a branch took for the caller is closed by the branch', () {
    fakeAsync((async) {
      // The branch returned its value and a sibling failed afterwards.
      final resource = Object();
      final closed = <Object>[];
      final holder = Job.deferred<Object>(
        key: 'db',
        (ctx) => ctx.abandonable(() async => resource, discard: closed.add),
      );
      Job<void>(observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([
            holder,
            Job.deferred<Object>(key: 'bad', (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw StateError('late');
            }),
          ]);
        } on Object catch (_) {
          // The closing is what this checks.
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(closed, [same(resource)]);
      expect(
        holder.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
    });
    fakeAsync((async) {
      // Full success: nothing is closed, and the caller holds it.
      final resource = Object();
      final closed = <Object>[];
      List<Object>? values;
      Job<void>((ctx) async {
        values = await ctx.runAll([
          Job.deferred<Object>(
            key: 'db',
            (ctx) => ctx.abandonable(() async => resource, discard: closed.add),
          ),
          Job.deferred<Object>(key: 'x', (ctx) async => 'x'),
        ]);
      }).ignoreFailure();
      async.flushTimers();
      expect(values, [same(resource), 'x']);
      expect(closed, isEmpty);
    });
    fakeAsync((async) {
      // The parent caught the error and returned success: by the time it
      // catches, the closing has already happened.
      final closed = <Object>[];
      var closedAtCatch = -1;
      Job<void>(observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([
            Job.deferred<Object>(
              key: 'db',
              (ctx) =>
                  ctx.abandonable(() async => Object(), discard: closed.add),
            ),
            Job.deferred<Object>(key: 'bad', (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw StateError('late');
            }),
          ]);
        } on Object catch (_) {
          closedAtCatch = closed.length;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(closedAtCatch, 1);
    });
    fakeAsync((async) {
      // A branch that refuses the stop ends [Done] and hands its value
      // over through its own `value`: nothing is closed. A boundary, and
      // it is written down as one.
      final closed = <Object>[];
      final stubborn = Job.deferred<Object>(
        key: 'db',
        cancellable: false,
        (ctx) => ctx.abandonable(() async => Object(), discard: closed.add),
      );
      Job<void>(observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([
            stubborn,
            Job.deferred<Object>(key: 'bad', (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw StateError('late');
            }),
          ]);
        } on Object catch (_) {
          // The closing is what this checks.
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(stubborn.outcome, isA<Done<Object>>());
      expect(closed, isEmpty);
    });
  });

  test('the decision of the group is what runs the conditional cleanup', () {
    fakeAsync((async) {
      // The main input: the body of the branch succeeded, and its own
      // outcome would never have run these.
      final order = <String>[];
      final slow = Completer<void>();
      var groupReturned = false;
      final holder = Job.deferred<int>(key: 'db', (ctx) async {
        ctx
          ..onDiscard(() => order.add('first'))
          ..onDiscard(() async {
            order.add('second-start');
            await slow.future;
            order.add('second-end');
          });
        return 1;
      });
      Job<void>(observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([
            holder,
            Job.deferred<int>(key: 'bad', (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw StateError('late');
            }),
          ]);
        } on Object catch (_) {
          // The order below is what this checks.
        }
        groupReturned = true;
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 100));
      expect(order, [
        'second-start',
      ], reason: 'the last registration unwinds first, and it is awaited');
      expect(groupReturned, isFalse, reason: 'the group waits for it');
      slow.complete();
      async.flushTimers();
      expect(order, ['second-start', 'second-end', 'first']);
      expect(groupReturned, isTrue);
    });
    fakeAsync((async) {
      // An error in that cleanup does not replace what comes out, and does
      // not stop the unwinding of the other branch. The observer answers
      // for it: where it goes after the observer is not what this checks.
      final errors = <Object>[];
      final closed = <String>[];
      final chosen = StateError('chosen');
      Object? thrown;
      Job<void>(observer: ErrorObserver.answering(errors), (ctx) async {
        try {
          await ctx.runAll([
            Job.deferred<int>(key: 'a', (ctx) async {
              ctx.onDiscard(() => throw StateError('disposer'));
              return 1;
            }),
            Job.deferred<int>(key: 'b', (ctx) async {
              ctx.onDiscard(() => closed.add('b'));
              return 2;
            }),
            Job.deferred<int>(key: 'bad', (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw chosen;
            }),
          ]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, same(chosen));
      expect(closed, ['b']);
      expect(errors.map((error) => '$error'), contains('Bad state: disposer'));
    });
    fakeAsync((async) {
      // Two branches unwinding asynchronously at once: the order between
      // them is not promised, only that the group waits for both.
      final gates = {'a': Completer<void>(), 'b': Completer<void>()};
      final closed = <String>[];
      var groupReturned = false;
      Job<void>(observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([
            for (final key in ['a', 'b'])
              Job.deferred<int>(key: key, (ctx) async {
                ctx.onDiscard(() async {
                  await gates[key]!.future;
                  closed.add(key);
                });
                return 1;
              }),
            Job.deferred<int>(key: 'bad', (ctx) async {
              await ctx.abandonable(() => delay(50));
              throw StateError('late');
            }),
          ]);
        } on Object catch (_) {
          // The waiting is what this checks.
        }
        groupReturned = true;
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 100));
      expect(groupReturned, isFalse);
      gates['b']!.complete();
      async.elapse(const Duration(milliseconds: 10));
      expect(groupReturned, isFalse, reason: 'one of the two is still going');
      gates['a']!.complete();
      async.flushTimers();
      expect(closed, ['b', 'a']);
      expect(groupReturned, isTrue);
    });
  });

  test('a group inside a branch of a group stops both levels', () {
    fakeAsync((async) {
      final inner = StateError('inner');
      final outerNeighbour = Job.deferred<int>(key: 'outer-b', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 2;
      });
      late ChildJob<int> innerNeighbour;
      final branch = Job.deferred<int>(key: 'outer-a', (ctx) async {
        innerNeighbour = Job.deferred<int>(key: 'inner-b', (ctx) async {
          await ctx.abandonable(() => delay(1000));
          return 20;
        });
        final values = await ctx.runAll([
          Job.deferred<int>(key: 'inner-a', (ctx) async => throw inner),
          innerNeighbour,
        ]);
        return values.first;
      });
      Object? thrown;
      Job<void>(observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([branch, outerNeighbour]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, same(inner));
      for (final stopped in [innerNeighbour, outerNeighbour]) {
        expect(
          stopped.outcome,
          isA<Cancelled>().having(
            (cancelled) => cancelled.reason,
            'reason',
            isA<SiblingCancelReason>().having(
              (reason) => reason.cause,
              'cause',
              same(inner),
            ),
          ),
        );
      }
    });
    fakeAsync((async) {
      // The outer group does not commit while the inner one is still
      // holding its own branches.
      final held = Completer<void>();
      List<int>? values;
      Job<void>((ctx) async {
        values = await ctx.runAll([
          Job.deferred<int>(key: 'outer-a', (ctx) async {
            final inner = await ctx.runAll([
              Job.deferred<int>(
                key: 'inner-a',
                (ctx) => ctx.join(() async {
                  await held.future;
                  return 10;
                }),
              ),
              Job.deferred<int>(key: 'inner-b', (ctx) async => 20),
            ]);
            return inner.first;
          }),
          Job.deferred<int>(key: 'outer-b', (ctx) async => 2),
        ]);
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 20));
      expect(values, isNull);
      held.complete();
      async.flushTimers();
      expect(values, [10, 2]);
    });
  });

  for (final path in ['success', 'branch-error', 'parent-cancel']) {
    test('a branch is held before it unwinds, and let go on every path, '
        'path: $path', () {
      fakeAsync((async) {
        final slow = Completer<void>();
        var bodyEnded = false;
        var disposed = 0;
        var discarded = 0;
        final held = Job.deferred<int>(key: 'held', (ctx) async {
          ctx
            ..onDispose(() => disposed++)
            ..onDiscard(() => discarded++);
          bodyEnded = true;
          return 1;
        });
        final other = Job.deferred<int>(key: 'other', (ctx) async {
          await ctx.join(() => slow.future);
          if (path == 'branch-error') throw StateError('boom');
          return 2;
        });
        final parent = Job<void>(
          key: 'parent',
          // Answering: what the group throws, and where, is other
          // criteria's business.
          observer: ErrorObserver.answering(<Object>[]),
          (ctx) async {
            try {
              await ctx.runAll([held, other]);
            } on Object catch (_) {
              // What the group throws is other criteria's business.
            }
          },
        )..ignoreFailure();
        async.elapse(const Duration(milliseconds: 10));
        // First half: the branch is in the hold. Its body is over, it
        // registered its cleanups, and none of them has run.
        expect(bodyEnded, isTrue);
        expect(held.isFinished, isFalse);
        expect(disposed, 0, reason: 'the unwinding has not started');
        expect(discarded, 0);
        switch (path) {
          case 'parent-cancel':
            parent.cancel().ignore();
            slow.complete();
          case _:
            slow.complete();
        }
        async.flushTimers();
        expect(held.isFinished, isTrue, reason: path);
        expect(disposed, 1, reason: path);
        expect(
          discarded,
          path == 'success' ? 0 : 1,
          reason: 'on success the value went to the caller: $path',
        );
      });
    });
  }

  for (final barrier in ['first', 'second']) {
    test('a group whose own code throws at a barrier leaves nothing held, '
        'barrier: $barrier', () {
      fakeAsync((async) {
        // The code of the group itself throws while branches stand at a
        // barrier: at the first one an engine fails to stop, at the second one
        // the rules of the parent throw. Neither may leave a branch held, and
        // neither may turn the stop into a bare release — a branch let go
        // without being cancelled would keep what it took for a caller that
        // gets nothing.
        var disposed = 0;
        var discarded = 0;
        final slow = Completer<void>();
        final broken = UncancellableByBugJob<int>(
          key: 'broken',
          (ctx) async => 1,
        );
        final holder = Job.deferred<int>(key: 'holder', (ctx) async {
          ctx
            ..onDispose(() => disposed++)
            ..onDiscard(() => discarded++);
          return 2;
        });
        final bad = Job.deferred<int>(key: 'bad', (ctx) async {
          await ctx.join(() => slow.future);
          throw StateError('boom');
        });
        late CheckingContext context;
        Object? thrown;
        CheckingJob<void>(
          key: 'parent',
          // Answering: what the group throws, and where, is other
          // criteria's business.
          observer: ErrorObserver.answering(<Object>[]),
          (ctx) async {
            context = ctx;
            try {
              await ctx.runAll(
                barrier == 'first'
                    ? <ChildJob<int>>[broken, holder, bad]
                    : <ChildJob<int>>[broken, holder],
              );
            } on Object catch (error) {
              thrown = error;
            }
          },
        ).launch();
        if (barrier == 'second') {
          context.rules = () => throw StateError('rules');
        }
        async.elapse(const Duration(milliseconds: 10));
        slow.complete();
        async.flushTimers();
        expect(thrown, isA<StateError>(), reason: barrier);
        expect(broken.isFinished, isTrue, reason: 'nothing is left held');
        expect(holder.isFinished, isTrue, reason: barrier);
        expect(disposed, 1, reason: barrier);
        expect(
          discarded,
          1,
          reason:
              'the branch that could be stopped was stopped, not merely '
              'released: $barrier',
        );
      });
    });
  }

  test('a refusal of admission after part of the list has started stops the '
      'started branch and discards what it took', () {
    fakeAsync((async) {
      // A refusal of admission after part of the list has started: only an
      // engine refusing the adoption gives one, everything else is asked
      // before the first start. The whole list starts before any body
      // continues, so the refusal cannot be asked to come "after the first
      // ones are held".
      var disposed = 0;
      var discarded = 0;
      final started = Job.deferred<int>(key: 'a', (ctx) async {
        ctx
          ..onDispose(() => disposed++)
          ..onDiscard(() => discarded++);
        await ctx.abandonable(() => delay(1000));
        return 1;
      });
      final refused = UnadoptableJob<int>(key: 'c', (ctx) async => 3);
      Object? thrown;
      Job<void>((ctx) async {
        try {
          await ctx.runAll([started, refused]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<ArgumentError>());
      expect(started.isFinished, isTrue);
      expect(disposed, 1);
      expect(discarded, 1);
    });
  });

  for (final trigger in ['branch', 'parent']) {
    test('the second barrier catches what the first one would have missed, '
        'trigger: $trigger', () {
      fakeAsync((async) {
        // Both branches took a resource for the caller and returned. The
        // group let them into the unwinding; one is still in an
        // asynchronous disposer, and a cancellation arrives there.
        final closes = {'a': 0, 'b': 0};
        final unwinding = Completer<void>();
        ChildJob<String> holder(String key) =>
            Job.deferred<String>(key: key, (ctx) async {
              if (key == 'b') ctx.onDispose(() => unwinding.future);
              return ctx.abandonable(
                () async => key,
                discard: (_) => closes[key] = closes[key]! + 1,
              );
            });

        final a = holder('a');
        final b = holder('b');
        Object? thrown;
        final parent = Job<void>(key: 'parent', (ctx) async {
          try {
            await ctx.runAll([a, b]);
          } on Object catch (error) {
            thrown = error;
          }
        })..ignoreFailure();
        async.elapse(const Duration(milliseconds: 10));
        expect(closes, {'a': 0, 'b': 0}, reason: 'nothing is decided yet');
        if (trigger == 'branch') {
          b.cancel(reason: const TestCancelReason('outside')).ignore();
        } else {
          parent.cancel().ignore();
        }
        unwinding.complete();
        async.flushTimers();
        expect(closes, {'a': 1, 'b': 1}, reason: trigger);
        expect(thrown, isA<Cancelled>(), reason: trigger);
      });
    });
  }

  test('a cancellation from the finish of a sibling comes after the commit '
      'and is turned away', () {
    fakeAsync((async) {
      // A cancellation that arrives from the finish of a sibling, in the
      // very window the commit closes: synchronous, with no schedule of
      // microtasks to pick from.
      var closes = 0;
      List<String>? values;
      late ChildJob<String> b;
      var heardCancelled = 0;
      final a = Job.deferred<String>(
        key: 'a',
        (ctx) => ctx.abandonable(() async => 'a', discard: (_) => closes++),
      );
      b = Job.deferred<String>(
        key: 'b',
        (ctx) => ctx.abandonable(() async => 'b', discard: (_) => closes++),
      );
      Job<void>(
        key: 'parent',
        observer: FinishHook((job) {
          if (job.key == 'a') {
            b.cancel(reason: const TestCancelReason('from onFinish')).ignore();
          }
        }),
        (ctx) async {
          values = await ctx.runAll([a, b]);
        },
      ).ignoreFailure();
      b.whenCancelled((_) => heardCancelled++);
      async.flushTimers();
      expect(values, ['a', 'b'], reason: 'the group still returned success');
      expect(closes, 0, reason: 'the values were already handed over');
      expect(
        b.outcome,
        isA<Done<String>>(),
        reason: "its value is in the caller's hands: nothing to cancel",
      );
      expect(heardCancelled, 0);
    });
  });

  // The commit says what the branches dropped on the debug channel, and that
  // line runs the code of whoever turned the channel on: [Job.debug] and the
  // `describe` of the branch. Either may cancel something; the branches must
  // already be marked as handed over when it does.
  for (final from in ['Job.debug', 'describe']) {
    for (final target in ['the branch', 'a sibling', 'the parent']) {
      test('a cancellation of $target from $from on the line of the commit '
          'finds the values handed over', () {
        fakeAsync((async) {
          addTearDown(() => Job.debug = null);
          final closed = <String>[];
          final heard = <String>[];
          late Job<void> parent;
          late ChildJob<String> a;
          late ChildJob<String> b;
          var armed = false;
          var fired = false;
          void fire() {
            if (!armed || fired) {
              return;
            }
            fired = true;
            switch (target) {
              case 'the branch':
                a.cancel(reason: const TestCancelReason('own')).ignore();
              case 'a sibling':
                b.cancel(reason: const TestCancelReason('sibling')).ignore();
              default:
                parent.cancel().ignore();
            }
          }

          a = Job.deferred<String>(
            key: 'a',
            describe: () {
              if (from == 'describe') {
                fire();
              }
              return 'a';
            },
            (ctx) async {
              ctx
                ..onCancel(() => heard.add('a onCancel'))
                ..onDiscard(() => closed.add('a'));
              // From here the next line that names this branch is the one of
              // the commit.
              armed = from == 'describe';
              return 'a';
            },
          )..whenCancelled((_) => heard.add('a whenCancelled'));
          b = Job.deferred<String>(key: 'b', (ctx) async {
            ctx
              ..onCancel(() => heard.add('b onCancel'))
              ..onDiscard(() => closed.add('b'));
            return 'b';
          })..whenCancelled((_) => heard.add('b whenCancelled'));
          Job.debug = (line) {
            if (line.contains('handed its value over')) {
              armed = true;
              if (from == 'Job.debug') {
                fire();
              }
            }
          };
          List<String>? values;
          parent = Job<void>(key: 'parent', (ctx) async {
            values = await ctx.runAll([a, b]);
          })..ignoreFailure();
          async.flushTimers();
          expect(fired, isTrue, reason: 'the trigger has to run');
          expect(values, ['a', 'b']);
          expect(a.outcome, isA<Done<String>>());
          expect(b.outcome, isA<Done<String>>());
          expect(closed, isEmpty, reason: 'the values are with the caller');
          expect(heard, isEmpty, reason: 'no branch accepted a cancellation');
        });
      });
    }
  }

  test('on success the group does not wait for the tails of its branches', () {
    fakeAsync((async) {
      final unwinding = Completer<void>();
      final tail = Completer<void>();
      var tailRan = false;
      var tailEnded = false;
      late JobContext quick;
      final bare = Job.deferred<String>(key: 'bare', (ctx) async {
        quick = ctx;
        return 'bare';
      });
      final slow = Job.deferred<String>(key: 'slow', (ctx) async {
        ctx.onDispose(() => unwinding.future);
        return 'slow';
      });
      List<String>? values;
      final parent = Job<void>(key: 'parent', (ctx) async {
        values = await ctx.runAll([slow, bare]);
      })..ignoreFailure();
      async.flushMicrotasks();
      Timer.run(() {
        // Registered at the second barrier and not in the body: a tail
        // registered in the body holds the first pass, and then no group
        // reaches its decision early enough to tell the two apart.
        quick.onDispose(() async {
          tailRan = true;
          await tail.future;
          tailEnded = true;
        });
      });
      async.elapse(const Duration(milliseconds: 10));
      unwinding.complete();
      async.elapse(const Duration(milliseconds: 10));
      expect(values, ['slow', 'bare'], reason: 'the list is already here');
      expect(tailRan, isTrue);
      expect(tailEnded, isFalse, reason: 'and the tail is still playing out');
      expect(parent.isFinished, isFalse, reason: 'under the parent, as ever');
      tail.complete();
      async.flushTimers();
      expect(tailEnded, isTrue);
      expect(parent.isFinished, isTrue);
    });
  });

  test(
    'a branch whose value the group handed over is not cancelled after it',
    () {
      // The parent took the list inside a section that held its cancellation.
      // The section closes, the cancellation lands and cascades -- onto a
      // branch that has not ended yet, with its value already in the body.
      // `run` in the same place ends its child [Done]: the value comes after
      // the child's end. A branch turns the cascade away for the same reason.
      final closed = <String>[];
      final finished = <String>[];
      late final ChildJob<String> branch;
      late final Job<String> parent;
      List<String>? held;
      bool? branchOverThen;
      fakeAsync((async) {
        branch = Job.deferred<String>(
          key: 'branch',
          (ctx) => ctx.join(() async {
            await delay(30);

            return 'db';
          }, discard: closed.add),
        );
        parent = Job<String>(
          key: 'parent',
          observer: FinishHook((job) => finished.add('$job ${job.outcome}')),
          (ctx) async {
            held = await ctx.uncancellable(() => ctx.runAll([branch]));
            branchOverThen = branch.isFinished;

            return held!.single;
          },
        )..ignoreFailure();
        async.elapse(const Duration(milliseconds: 10));
        parent.cancel().ignore();
        async.flushTimers();
      });
      expect(held, ['db'], reason: 'the value reached the body');
      expect(branchOverThen, isFalse, reason: 'and the branch had not ended');
      expect(parent.outcome, isA<Cancelled>());
      expect(branch.outcome, isA<Done<String>>());
      expect(branch.isCancelled, isFalse);
      expect(closed, isEmpty, reason: "the value is the body's to close");
      expect(finished, contains('Job(branch) Done(db)'));
    },
  );

  test('a branch whose value the group handed over refuses a cancellation', () {
    // The same window, reached from outside: a cancellation of the branch
    // itself, of the kind the rules of a domain hand in, which a job created
    // with `cancellable: false` cannot refuse either.
    late final CheckingJob<String> branch;
    var heard = 0;
    List<String>? held;
    fakeAsync((async) {
      branch = CheckingJob<String>((ctx) async => 'db')
        ..whenCancelled((_) => heard++);
      Job<void>((ctx) async {
        held = await ctx.runAll([branch]);
        branch.cancelBy(const Cancelled('rules'));
      }).ignoreFailure();
      async.flushTimers();
    });
    expect(held, ['db']);
    expect(branch.outcome, isA<Done<String>>());
    expect(branch.isCancelled, isFalse);
    expect(heard, 0);
  });

  for (final path in ['success', 'accepted', 'late-cancel', 'refused']) {
    test('what a branch registers while it waits follows the verdict, '
        'path: $path', () {
      fakeAsync((async) {
        var disposed = 0;
        var discarded = 0;
        var isDisposingAtBarrier = false;
        Object? checkAtBarrier;
        final unwinding = Completer<void>();
        late JobContext quick;
        // The branch that registered nothing of its own reaches the second
        // barrier at once and stands there while the other one unwinds.
        final bare = ProbeJob<String>(
          key: 'bare',
          cancellable: path != 'refused',
          (ctx) async {
            quick = ctx;
            return 'bare';
          },
        );
        final slow = Job.deferred<String>(key: 'slow', (ctx) async {
          ctx.onDispose(() => unwinding.future);
          return 'slow';
        });
        List<String>? values;
        Job<void>(
          key: 'parent',
          observer: FinishHook((job) {
            if (path == 'late-cancel' && job.key == 'slow') {
              bare.cancelBy(
                Cancelled.by(
                  reason: const TestCancelReason('late'),
                  stackTrace: StackTrace.current,
                ),
              );
            }
          }),
          (ctx) async {
            try {
              values = await ctx.runAll([slow, bare]);
            } on Object catch (_) {
              // What comes out is other criteria's business.
            }
          },
        ).ignoreFailure();
        async.flushMicrotasks();
        Timer.run(() {
          // The branch stands at the second barrier, and it stands there
          // in the same phase as the branch that has a stack to unwind.
          isDisposingAtBarrier = bare.isDisposingNow;
          try {
            quick.check();
          } on Object catch (error) {
            checkAtBarrier = error;
          }
          quick
            ..onDispose(() => disposed++)
            ..onDiscard(() => discarded++);
        });
        async.elapse(const Duration(milliseconds: 10));
        switch (path) {
          case 'accepted':
            bare.cancelBy(
              Cancelled.by(
                reason: const TestCancelReason('outside'),
                stackTrace: StackTrace.current,
              ),
            );
          case 'refused':
            // The group fails for a reason of its own, and this branch
            // refuses the stop: it ends [Done] and hands its value over.
            slow.cancel(reason: const TestCancelReason('outside')).ignore();
          case _:
        }
        unwinding.complete();
        async.flushTimers();
        expect(isDisposingAtBarrier, isTrue, reason: path);
        expect(checkAtBarrier, isA<StateError>(), reason: path);
        expect(disposed, 1, reason: 'the stack is read again: $path');
        expect(
          discarded,
          path == 'accepted' ? 1 : 0,
          reason:
              'only a branch that took the cancellation gives up its '
              'value: $path',
        );
        if (path == 'success') {
          expect(values, ['slow', 'bare']);
        }
        if (path == 'refused') {
          expect(bare.outcome, isA<Done<String>>());
        }
      });
    });
  }

  test('a branch of the bare core that ends without a body is announced', () {
    fakeAsync((async) {
      final journal = JobJournal();
      final started = Job.deferred<int>(key: 'a', (ctx) async {
        await ctx.abandonable(() => delay(1000));
        return 1;
      });
      // Its own context refuses to be built: the child ends [Failed]
      // without a body. `finish` tells its observer, as it tells every
      // failure handed in, and the same error goes to the parent's body.
      final unstartable = UnstartableJob<int>(key: 'b');
      Object? thrown;
      Job<void>(key: 'parent', observer: journal, (ctx) async {
        try {
          await ctx.runAll(<ChildJob<int>>[started, unstartable]);
        } on Object catch (error) {
          thrown = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(thrown, isA<StateError>());
      expect(unstartable.outcome, isA<Failed>());
      expect(
        started.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
      expect(journal.take().where((line) => line.contains('error')).toList(), [
        '> [b] error Bad state: no context',
      ], reason: 'a refusal of admission is announced once, on the branch');
    });
  });

  test('a handle refused to a second group keeps the hold of the first', () {
    fakeAsync((async) {
      // A handle already running as a branch of one group is refused to
      // another — and the refusal must cost the first group nothing. Get
      // this wrong and the branch is quietly taken out of its hold: it
      // ends `Done`, its `discard` is passed over, and the resource it
      // took for a caller that gets an error is closed by nobody.
      var closes = 0;
      final shared = Job.deferred<String>(key: 'shared', (ctx) async {
        await ctx.abandonable(() => delay(40));
        return ctx.abandonable(() async => 'db', discard: (_) => closes++);
      });
      final bad = Job.deferred<String>(key: 'bad', (ctx) async {
        await ctx.abandonable(() => delay(80));
        throw StateError('boom');
      });
      Job<void>(key: 'first', observer: ErrorObserver(<Object>[]), (ctx) async {
        try {
          await ctx.runAll([shared, bad]);
        } on Object catch (_) {
          // The closing below is what this checks.
        }
      }).ignoreFailure();
      async.elapse(const Duration(milliseconds: 10));
      Object? refused;
      Job<void>(key: 'second', (ctx) async {
        try {
          await ctx.runAll([shared]);
        } on Object catch (error) {
          refused = error;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(refused, isA<StateError>());
      expect(
        shared.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
      expect(closes, 1, reason: 'the branch still closed what it took');
    });
  });

  test('a lone child is not held: it ends on its own', () {
    fakeAsync((async) {
      var discarded = 0;
      late ChildJob<int> child;
      var finishedAtReturn = false;
      Job<void>((ctx) async {
        child = Job.deferred<int>(key: 'child', (ctx) async {
          ctx.onDiscard(() => discarded++);
          return 1;
        });
        await ctx.run(child);
        finishedAtReturn = child.isFinished;
      }).ignoreFailure();
      async.flushTimers();
      expect(finishedAtReturn, isTrue);
      expect(discarded, 0);
    });
  });

  test('a child waiting for another child under wait still gets its value', () {
    fakeAsync((async) {
      int? seen;
      final source = Job.deferred<int>(key: 'source', (ctx) async {
        await ctx.abandonable(() => delay(20));
        return 7;
      });
      final reader = Job.deferred<void>(key: 'reader', (ctx) async {
        seen = await source.value;
      });
      Job<void>((ctx) async {
        final running = [ctx.run(source), ctx.run(reader)];
        await running.wait;
      }).ignoreFailure();
      async.flushTimers();
      expect(seen, 7);
      expect(source.outcome, isA<Done<int>>());
      expect(reader.outcome, isA<Done<void>>());
    });
  });

  test('a branch that throws before its first await stops the siblings', () {
    fakeAsync((async) {
      final ran = <String>[];
      Duration? endedAt;
      Object? caught;
      final b = Job.deferred<void>(key: 'b', (ctx) async {
        await ctx.abandonable(() => delay(300));
        ran.add('b reached its end');
      });
      Job<void>((ctx) async {
        try {
          await ctx.runAll([
            // Not `async`, so it throws inside `startChild` itself: the
            // body is over before the group has anything attached to it.
            Job.deferred<void>(key: 'a', (ctx) => throw StateError('boom')),
            b,
          ]);
        } on Object catch (error) {
          caught = error;
          endedAt = async.elapsed;
        }
      }).ignoreFailure();
      async.flushTimers();
      expect(caught, isA<StateError>());
      expect(
        ran,
        isEmpty,
        reason:
            'the stop is what this member is for, and a body that throws '
            'before its first await is still a branch going wrong',
      );
      expect(
        endedAt,
        Duration.zero,
        reason: 'nobody waits for the sibling to play its 300 ms out',
      );
      expect(b.outcome, isA<Cancelled>());
      expect(
        (b.outcome! as Cancelled).reason,
        isA<SiblingCancelReason>(),
        reason: 'and the outcome says what actually happened',
      );
    });
  });

  // Where each path of the unwinding leaves its trace.
  const unwinding = {
    'value': [
      '40: late body ends',
      '80: child of late ends',
      '80: early disposed',
    ],
    'failure': [
      '40: late body ends',
      '40: early disposed',
      '80: child of late ends',
    ],
    // Cancelled on its own, not through the parent: its body ends there
    // and then, and that is as much an early word as a failure. `slow`,
    // still in its body, is what the others would otherwise wait for.
    'cancellation': ['20: late cancelled', '20: early disposed'],
  };
  for (final path in unwinding.keys) {
    test('a branch unwinds once every body is over, or one ended without a '
        'value, path: $path', () {
      fakeAsync((async) {
        final trace = <String>[];
        void at(String what) =>
            trace.add('${async.elapsed.inMilliseconds}: $what');
        final early = Job.deferred<int>(key: 'early', (ctx) async {
          ctx.onDispose(() => at('early disposed'));
          await ctx.abandonable(() => delay(10));
          return 1;
        });
        final childOfLate = Job.deferred<void>((ctx) async {
          await ctx.abandonable(() => delay(80));
          at('child of late ends');
        });
        final late = Job.deferred<int>(key: 'late', (ctx) async {
          ctx.run(childOfLate).ignore();
          await ctx.abandonable(() => delay(40));
          at('late body ends');
          if (path == 'failure') throw StateError('late');
          return 2;
        });
        final slow = Job.deferred<int>(key: 'slow', (ctx) async {
          await ctx.abandonable(() => delay(60));
          return 3;
        });
        Job<void>((ctx) async {
          try {
            await ctx.runAll([early, late, slow]);
          } on Object catch (_) {
            // The failure is the path under test, not its subject.
          }
        }).ignoreFailure();
        if (path == 'cancellation') {
          async.elapse(const Duration(milliseconds: 20));
          at('late cancelled');
          late.cancel().ignore();
        }
        async.flushTimers();
        expect(trace, unwinding[path], reason: path);
      });
    });
  }

  for (final through in ['join', 'bare await', 'abandonable']) {
    test('a lock the branches share through dispose hangs the group, '
        'through: $through', () {
      fakeAsync((async) {
        final trace = <String>[];
        final lock = SharedSlots(trace);
        ChildJob<int> branch(String name) =>
            Job.deferred<int>(key: name, (ctx) async {
              switch (through) {
                case 'join':
                  await ctx.join(
                    () => lock.acquire(name),
                    dispose: (_) => lock.release(name),
                  );
                case 'bare await':
                  await lock.acquire(name);
                  ctx.onDispose(() => lock.release(name));
                case _:
                  await ctx.abandonable(
                    () => lock.acquire(name),
                    dispose: (_) => lock.release(name),
                  );
              }
              await ctx.abandonable(() => delay(10));
              return 1;
            });
        final parent = Job<List<int>>(
          (ctx) => ctx.runAll([branch('a'), branch('b')]),
        )..ignoreFailure();
        async.elapse(const Duration(seconds: 1));
        expect(trace, ['a holds', 'b waits'], reason: through);
        expect(parent.isFinished, isFalse, reason: through);
        expect(
          async.pendingTimers,
          isEmpty,
          reason: 'nothing is left to wake the group: $through',
        );
        var returned = false;
        parent.cancel().then((_) => returned = true).ignore();
        async.elapse(const Duration(seconds: 1));
        if (through == 'abandonable') {
          expect(returned, isTrue);
          expect(parent.outcome, isA<Cancelled>());
          expect(trace, [
            'a holds',
            'b waits',
            'a releases',
            'b holds',
            'b releases',
          ]);
        } else {
          expect(
            returned,
            isFalse,
            reason: 'the waiting branch never hears the cancellation: $through',
          );
          expect(parent.isFinished, isFalse, reason: through);
          expect(trace, ['a holds', 'b waits'], reason: through);
        }
      });
    });
  }

  // A pool with fewer free slots than the branches that want one, the
  // same way: three branches for two slots, or two branches for two slots
  // of which the parent already holds one.
  for (final parentHolds in [false, true]) {
    test('a pool the branches share through dispose hangs the group, '
        'parentHolds: $parentHolds', () {
      fakeAsync((async) {
        final trace = <String>[];
        final pool = SharedSlots(trace, slots: 2);
        ChildJob<int> branch(String name) =>
            Job.deferred<int>(key: name, (ctx) async {
              await ctx.join(
                () => pool.acquire(name),
                dispose: (_) => pool.release(name),
              );
              await ctx.abandonable(() => delay(10));
              return 1;
            });
        final parent = Job<List<int>>((ctx) async {
          if (!parentHolds) {
            return ctx.runAll([branch('a'), branch('b'), branch('c')]);
          }
          await ctx.join(
            () => pool.acquire('parent'),
            dispose: (_) => pool.release('parent'),
          );
          return ctx.runAll([branch('a'), branch('b')]);
        })..ignoreFailure();
        async.elapse(const Duration(seconds: 1));
        expect(
          trace,
          parentHolds
              ? ['parent holds', 'a holds', 'b waits']
              : ['a holds', 'b holds', 'c waits'],
        );
        expect(
          parent.isFinished,
          isFalse,
          reason: 'parent holds: $parentHolds',
        );
        expect(async.pendingTimers, isEmpty);
      });
    });
  }

  group(
    'a cancellation unties the hang only by ending what a branch waits for',
    () {
      // `a` takes the lock and ends its body; `b`, or a child `b` starts and
      // does not await, waits for the lock the way the case says. What is
      // cancelled, and what the waiting goes through, decide whether something
      // a branch still waits for ends, and with it the hang.
      const cases = {
        // case: untied
        'parent; b joins an acquire that hears ctx.onCancel': true,
        'parent; b joins, a third branch waits through ctx.abandonable': true,
        "parent; b's body is over, its child waits through ctx.abandonable":
            true,
        "parent; b's body is over, its child awaits bare": false,
        'parent; b is cancellable: false and waits through ctx.abandonable':
            false,
        'parent; b waits through ctx.abandonable inside ctx.uncancellable':
            false,
        'b itself; b waits through ctx.abandonable': true,
        'b itself; b joins': false,
        'a, which holds the lock; b waits through ctx.abandonable': false,
      };
      for (final MapEntry(key: name, value: untied) in cases.entries) {
        test(name, () {
          fakeAsync((async) {
            final trace = <String>[];
            final lock = SharedSlots(trace);
            if (name.contains('hears ctx.onCancel')) {
              _stopsAreCancellations();
            }
            Future<int> waitForLock(JobContext ctx, String who) async {
              if (name.contains('hears ctx.onCancel')) {
                ctx.onCancel(() => lock.giveUp(who));
              }
              if (name.contains('bare')) {
                await lock.acquire(who);
              } else if (name.contains('joins')) {
                await ctx.join(
                  () => lock.acquire(who),
                  dispose: (_) => lock.release(who),
                );
              } else if (name.contains('uncancellable')) {
                await ctx.uncancellable(
                  () => ctx.abandonable(
                    () => lock.acquire(who),
                    dispose: (_) => lock.release(who),
                  ),
                );
              } else {
                await ctx.abandonable(
                  () => lock.acquire(who),
                  dispose: (_) => lock.release(who),
                );
              }
              return 2;
            }

            final holder = Job.deferred<int>(key: 'a', (ctx) async {
              await ctx.join(
                () => lock.acquire('a'),
                dispose: (_) => lock.release('a'),
              );
              return 1;
            });
            final waiter = Job.deferred<int>(
              key: 'b',
              cancellable: !name.contains('cancellable: false'),
              (ctx) async {
                if (name.contains('its child')) {
                  ctx
                      .run(
                        Job.deferred<int>(
                          key: 'b-child',
                          (ctx) => waitForLock(ctx, 'b-child'),
                        ),
                      )
                      .ignore();
                  return 2;
                }
                return waitForLock(ctx, 'b');
              },
            );
            final third = Job.deferred<int>(key: 'c', (ctx) async {
              await ctx.abandonable(() => delay(60000));
              return 3;
            });
            final parent = Job<List<int>>(
              (ctx) => ctx.runAll([
                holder,
                waiter,
                if (name.contains('third branch')) third,
              ]),
            )..ignoreFailure();
            async.elapse(const Duration(seconds: 1));
            expect(parent.isFinished, isFalse, reason: 'hung before: $name');
            if (name.startsWith('parent')) {
              parent.cancel().ignore();
            } else if (name.startsWith('b')) {
              waiter.cancel().ignore();
            } else {
              holder.cancel().ignore();
            }
            async.elapse(const Duration(seconds: 1));
            expect(parent.isFinished, untied, reason: name);
            expect(
              trace.contains('a releases'),
              untied,
              reason: 'the lock goes back only when the group unties: $name',
            );
          });
        });
      }
    },
  );

  for (final form in ['child of the branch', '.wait']) {
    test(
      'a lock two branches share is free in a child of each, or under .wait, '
      'form: $form',
      () {
        fakeAsync((async) {
          final trace = <String>[];
          final lock = SharedSlots(trace);
          Future<int> underLock(JobContext ctx, String name) async {
            await ctx.join(
              () => lock.acquire(name),
              dispose: (_) => lock.release(name),
            );
            await ctx.abandonable(() => delay(10));
            return 1;
          }

          ChildJob<int> branch(String name) => form == '.wait'
              ? Job.deferred<int>(key: name, (ctx) => underLock(ctx, name))
              : Job.deferred<int>(
                  key: name,
                  (ctx) =>
                      ctx.run(Job.deferred<int>((ctx) => underLock(ctx, name))),
                );
          final parent = Job<List<int>>(
            (ctx) => form == '.wait'
                ? [ctx.run(branch('a')), ctx.run(branch('b'))].wait
                : ctx.runAll([branch('a'), branch('b')]),
          )..ignoreFailure();
          async.flushTimers();
          expect(parent.outcome, isA<Done<List<int>>>(), reason: form);
          expect(trace, [
            'a holds',
            'b waits',
            'a releases',
            'b holds',
            'b releases',
          ], reason: form);
        });
      },
    );
  }

  group('a branch awaiting a sibling hangs until the group can decide', () {
    // `a` returns at once and stands held; `b` awaits `a` the way the case
    // says. `a` is let go only when the group decides: once every branch is
    // held, or once the body of one of them has ended in anything but a
    // value. The words before the semicolon say what happens after the hang.
    const cases = {
      // case: untied
      'nothing; b awaits a.value bare': false,
      'nothing; b awaits a.done bare': false,
      'parent; b awaits a.value bare': false,
      'parent; b awaits a.done bare': false,
      'parent; b joins a.value': false,
      'parent; b joins a.value with an abort that hears ctx.onCancel': true,
      'parent; b waits for a.value through ctx.abandonable': true,
      'parent; b waits for a.done through ctx.abandonable': true,
      'parent; b is cancellable: false and waits through ctx.abandonable':
          false,
      'parent; b waits through ctx.abandonable inside ctx.uncancellable': false,
      'parent; b awaits a.value bare, a third branch waits through '
              'ctx.abandonable':
          true,
      'c fails; b awaits a.value bare, a third branch waits through '
              'ctx.abandonable':
          true,
      'c itself; b awaits a.value bare, a third branch waits through '
              'ctx.abandonable':
          true,
      'b itself; b awaits a.value bare': false,
      'b itself; b waits for a.value through ctx.abandonable': true,
      'a itself; b waits for a.value through ctx.abandonable': false,
    };
    for (final MapEntry(key: name, value: untied) in cases.entries) {
      test(name, () {
        if (name.contains('abort')) {
          _stopsAreCancellations();
        }
        fakeAsync((async) {
          final a = Job.deferred<int>(key: 'a', (ctx) async => 1);
          Future<int> sibling() async {
            if (!name.contains('a.done')) return a.value;
            await a.done;
            return 1;
          }

          final b = Job.deferred<int>(
            key: 'b',
            cancellable: !name.contains('cancellable: false'),
            (ctx) async {
              if (name.contains('abort')) {
                final abort = Completer<int>();
                ctx.onCancel(
                  () => abort.completeError(const _Stopped('abort')),
                );
                return ctx.join(() => Future.any([sibling(), abort.future]));
              }
              if (name.contains('bare')) return await sibling() + 1;
              if (name.contains('joins')) return ctx.join(sibling);
              if (name.contains('uncancellable')) {
                return ctx.uncancellable(() => ctx.abandonable(sibling));
              }
              return await ctx.abandonable(sibling) + 1;
            },
          );
          final release = Completer<void>();
          final c = Job.deferred<int>(key: 'c', (ctx) async {
            await ctx.abandonable(() => release.future);
            return 3;
          });
          final parent = Job<List<int>>(
            (ctx) => ctx.runAll([a, b, if (name.contains('third')) c]),
          )..ignoreFailure();
          async.elapse(const Duration(seconds: 1));
          expect(parent.isFinished, isFalse, reason: 'hung before: $name');
          expect(async.pendingTimers, isEmpty, reason: 'nothing ticks: $name');
          switch (name.split(';').first) {
            case 'parent':
              parent.cancel().ignore();
            case 'b itself':
              b.cancel().ignore();
            case 'a itself':
              a.cancel().ignore();
            case 'c itself':
              c.cancel().ignore();
            case 'c fails':
              release.completeError(StateError('c failed'));
          }
          async.elapse(const Duration(seconds: 1));
          expect(parent.isFinished, untied, reason: name);
          expect(a.isFinished, untied, reason: 'a is let go: $name');
        });
      });
    }
  });

  // An engine may end a branch by hand wherever it stands. The group must
  // count such a branch as done at either barrier, or it waits for good.
  test(
    'a branch an engine ends with a value in its body does not hang',
    () async {
      final slow = Completer<void>();
      final branches = [
        ProbeJob<int>((c) async {
          await slow.future;
          return 0;
        }),
        ProbeJob<int>((c) async => 1),
      ];
      final job = Job<List<int>>((ctx) => ctx.runAll(branches));
      await _hops(5);
      branches[0].drop(const Done(100));
      slow.complete();
      expect(await job.value.timeout(const Duration(seconds: 2)), [100, 1]);
    },
  );

  test('a branch an engine ends with a value at the first barrier does not '
      'hang', () async {
    final slow = Completer<void>();
    final branches = [
      ProbeJob<int>((c) async => 0),
      ProbeJob<int>((c) async {
        await slow.future;
        return 1;
      }),
    ];
    final job = Job<List<int>>((ctx) => ctx.runAll(branches));
    await _hops(8);
    branches[0].drop(const Done(100));
    slow.complete();
    expect(await job.value.timeout(const Duration(seconds: 2)), [100, 1]);
  });

  test('a branch an engine ends at the second barrier no longer reads as '
      'disposing', () async {
    final slow = Completer<void>();
    late JobContext leaked;
    final branches = [
      ProbeJob<int>((c) async {
        leaked = c;
        return 0;
      }),
      // A cleanup that waits keeps this one in its first pass, and the
      // other at the second barrier.
      ProbeJob<int>((c) async {
        c.onDispose(() => slow.future);
        return 1;
      }),
    ];
    final job = Job<List<int>>((ctx) => ctx.runAll(branches));
    await _hops(12);
    expect(
      branches[0].isDisposingNow,
      isTrue,
      reason: 'the branch stands at the second barrier',
    );
    branches[0].drop(const Done(100));
    slow.complete();
    expect(await job.value.timeout(const Duration(seconds: 2)), [100, 1]);
    expect(branches[0].isDisposingNow, isFalse);
    expect(leaked.check, returnsNormally);
  });

  test('a branch an engine ends by hand at the first barrier', () {
    fakeAsync((async) {
      // The branch returns at once and waits at the first barrier for the
      // slow one; the engine ends it there. When the slow one arrives the
      // group lets both past, and the slow one stays in its first pass on
      // its cleanup. The branch ended by hand is over: it is not in a phase
      // of the core's unwinding, then or ever.
      final arrive = Completer<int>();
      final unwound = Completer<void>();
      final branch = ProbeJob<int>(key: 'a', (ctx) async => 1);
      final slow = Job.deferred<int>(key: 'slow', (ctx) async {
        ctx.onDispose(() => unwound.future);
        return arrive.future;
      });
      List<int>? values;
      Job<void>(key: 'parent', (ctx) async {
        values = await ctx.runAll(<ChildJob<int>>[branch, slow]);
      });
      async.flushMicrotasks();
      expect(branch.isFinished, isFalse, reason: 'held at the first barrier');
      branch.drop(const Done(10));
      arrive.complete(3);
      async.flushMicrotasks();
      expect(slow.isFinished, isFalse, reason: 'still in its first pass');
      expect(
        [branch.isFinished, branch.isDisposingNow],
        [true, false],
        reason: 'a job ended by hand does not read as disposing',
      );
      unwound.complete();
      async.flushTimers();
      expect(values, [10, 3]);
      expect(branch.isDisposingNow, isFalse);
    });
  });

  for (final byHand in [false, true]) {
    test('a branch at the second barrier with a registration that landed '
        'there, byHand: $byHand', () {
      fakeAsync((async) {
        // The branch has unwound its first pass and waits at the second
        // barrier for the slow one, still in its own first pass. A
        // registration lands on it there, which is legal: the stack is read
        // again past the barrier, and the pass after it runs it. Unless the
        // engine ends the branch by hand first: a job ended by hand unwinds no
        // cleanup stack.
        final unwound = Completer<void>();
        final ran = <String>[];
        late JobContext held;
        final branch = ProbeJob<int>(key: 'a', (ctx) async {
          held = ctx;
          return 1;
        });
        final slow = Job.deferred<int>(key: 'slow', (ctx) async {
          ctx.onDispose(() => unwound.future);
          return 3;
        });
        List<int>? values;
        Job<void>(key: 'parent', (ctx) async {
          values = await ctx.runAll(<ChildJob<int>>[branch, slow]);
        });
        async.flushMicrotasks();
        expect(
          [branch.isFinished, branch.isDisposingNow],
          [false, true],
          reason: 'held at the second barrier',
        );
        held.onDispose(() => ran.add('landed at the barrier'));
        if (byHand) branch.drop(const Done(10));
        unwound.complete();
        async.flushTimers();
        expect(values, [if (byHand) 10 else 1, 3]);
        expect(
          ran,
          [if (!byHand) 'landed at the barrier'],
          reason: byHand
              ? 'dropped with the job ended by hand, never run'
              : 'run by the pass after the barrier',
        );
        expect(branch.isDisposingNow, isFalse);
      });
    });
  }

  test('branches that end one a turn are gathered in linear time', () async {
    // The group looks at the barriers of its branches each time one of them
    // moves. Looked at from the first branch every time, the walk passes
    // all the ones already there, and branches ending one a turn cost the
    // square of their number. Measured on this test, 160 000 branches:
    // about 24 s from the first branch; on from where the last look
    // stopped, about 2 s alone.
    //
    // A bound in milliseconds does not hold on a shared machine: under the
    // load of other sessions the linear walk took 18 s. So the test times
    // the run in sixteen spans of as many branches and sets the end against
    // the start, both on the machine of the moment. A walk from the first
    // branch makes each span cost more than the one before, about seven
    // times the first eighth by the last quarter; measured, 5.5 to 25. On
    // from where it stopped, the spans cost the same, give or take the
    // noise; measured, up to 1.3. The start is the first eighth taken
    // whole, which a stall only makes look slower; the end is the median
    // of the last four spans, which one stall cannot move.
    //
    // The timeout of this file cannot guard this: the branches end in
    // microtasks, one after another, and no timer of the runner gets a
    // turn until the group is over. Hence a watch of our own, and a timeout
    // of its own that leaves the verdict to it.
    const count = 160000;
    const spans = 16;
    final turns = [for (var i = 0; i <= count; i++) Completer<void>()];
    final marks = <int>[];
    final watch = Stopwatch()..start();
    final job = Job<List<int>>(
      (ctx) => ctx.runAll([
        for (var i = 0; i < count; i++)
          Job.deferred<int>((ctx) async {
            await turns[i].future;
            if (i % (count ~/ spans) == 0 || i == count - 1) {
              marks.add(watch.elapsedMicroseconds);
            }
            turns[i + 1].complete();
            return i;
          }),
      ]),
    );
    turns.first.complete();
    final values = await job.value;
    expect(values, [for (var i = 0; i < count; i++) i]);
    final span = [for (var i = 0; i < spans; i++) marks[i + 1] - marks[i]];
    final start = (span[0] + span[1]) / 2;
    final end = ([...span.sublist(spans - 4)]..sort());
    expect(
      (end[1] + end[2]) / 2 / start,
      lessThan(3),
      reason:
          'a look at the barriers goes on from where the last one '
          'stopped; spans in ms: ${[for (final s in span) s ~/ 1000]}',
    );
  }, timeout: const Timeout(Duration(minutes: 1)));

  // Last: the tests of a file share the isolate, and a filter left behind
  // would silence the failures of every test after it.
  test('the filter of cancellation errors is left as it was found', () {
    expect(Job.isCancellationError, isNull);
  });
}

/// A lock, or a pool when it has more than one slot, and a trace of who
/// holds a slot and who waits for one.
final class SharedSlots {
  final List<String> trace;
  final _waiting = <(String, Completer<void>)>[];
  int _free;

  SharedSlots(this.trace, {int slots = 1}) : _free = slots;

  Future<void> acquire(String name) async {
    if (_free == 0) {
      trace.add('$name waits');
      final turn = Completer<void>();
      _waiting.add((name, turn));
      // A release hands its slot straight to the first in line.
      await turn.future;
    } else {
      _free--;
    }
    trace.add('$name holds');
  }

  void release(String name) {
    trace.add('$name releases');
    if (_waiting.isEmpty) {
      _free++;
    } else {
      _waiting.removeAt(0).$2.complete();
    }
  }

  /// The waiter [name] gives up its place in line: its [acquire] throws.
  void giveUp(String name) {
    final at = _waiting.indexWhere((waiter) => waiter.$1 == name);
    if (at < 0) return;
    trace.add('$name gives up');
    _waiting.removeAt(at).$2.completeError(_Stopped('$name gave up'));
  }
}

/// What an operation throws once the cancellation of its job stopped it.
final class _Stopped implements Exception {
  final String message;

  const _Stopped(this.message);

  @override
  String toString() => message;
}

/// Names [_Stopped] an error of a cancellation until the test ends.
void _stopsAreCancellations() {
  Job.isCancellationError = (error) => error is _Stopped;
  addTearDown(() => Job.isCancellationError = null);
}

Future<void> _hops(int count) async {
  for (var i = 0; i < count; i++) {
    await null;
  }
}
