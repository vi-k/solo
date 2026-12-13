@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:solo/solo.dart';
import 'package:test/test.dart';

import 'support/test_solo.dart';

/// A controller whose `onChange` and `onError` run code of the test: the
/// caller's code a write runs between and inside its two walks over the
/// running jobs.
final class _HookedSolo extends Solo<int> with OpenSolo<int> {
  _HookedSolo() : super(0);

  void Function()? changed;
  void Function(Object error)? erred;

  @override
  void onChange(SoloTransition<int> transition) => changed?.call();

  @override
  void onError(
    Job<Object?> job,
    Object error,
    StackTrace stackTrace, {
    required JobErrorAnswer answer,
  }) => erred?.call(error);

  @override
  void onUnanswered(Job<Object?> job, Object error, StackTrace stackTrace) {}
}

void main() {
  // A write walks the running jobs twice, children before their parents: once
  // for the right to correct the state, once for the rules after `onChange`.
  // Each walk takes a snapshot of its own. A job started inside the first
  // walk is asked its rules by its start, not by that walk, and is in the
  // second; a job that ended between them is not in the second.
  test('each walk of a write sees the jobs running when it begins', () {
    fakeAsync((async) {
      final solo = _HookedSolo();
      final all = Completer<void>();
      final leaveBetween = Completer<void>();
      final failure = StateError('a rule that throws in the first walk');
      final log = <String>[];
      var phase = 'setup';
      late SoloContext<int, int> parentContext;

      bool asked(String name, {bool Function()? keep}) {
        if (phase != 'setup') log.add('$phase:$name');
        return keep?.call() ?? true;
      }

      SoloJob<void> startChild(String name, {bool Function()? keep}) {
        final child = solo.job<int, void>(
          (_) => all.future,
          keepWhile: (_) => asked(name, keep: keep),
          ifCancelled: (state, _) => state,
        );
        parentContext.start(child);
        return child;
      }

      final leaving = solo.job<int, void>(
        (_) => leaveBetween.future,
        keepWhile: (_) => asked('leaving'),
        ifCancelled: (state, _) => state,
      );
      final older = solo.job<int, void>((ctx) async {
        ctx.onCancel(() {
          log.add('cancel:older');
          startChild('late');
        });
        await all.future;
      }, keepWhile: (_) => asked('older', keep: () => phase != 'second'));
      final newest = solo.job<int, void>(
        (_) => all.future,
        keepWhile: (_) => asked(
          'newest',
          keep: () => phase == 'first' ? throw failure : true,
        ),
        ifCancelled: (state, _) => state,
      );
      final parent = solo.enqueue<int, void>(
        (ctx) async {
          parentContext = ctx;
          ctx
            ..start(leaving)
            ..start(older)
            ..start(newest);
          await all.future;
        },
        keepWhile: (_) => asked('parent'),
        ifCancelled: (state, _) => state,
      );
      async.flushMicrotasks();

      late SoloJob<void> added;
      solo
        ..erred = (error) {
          expect(error, same(failure));
          log.add('error:newest');
          added = startChild('added', keep: () => phase != 'second');
        }
        ..changed = () {
          log.add('between');
          leaveBetween.complete();
          async.flushMicrotasks();
          expect(leaving.isFinished, isTrue);
          phase = 'second';
        };
      phase = 'first';
      solo.externalSetState(1);

      expect(log, [
        'first:newest',
        'error:newest',
        'first:added',
        'first:leaving',
        'first:parent',
        'between',
        'second:added',
        'second:newest',
        'second:older',
        'cancel:older',
        'second:late',
        'second:parent',
      ]);
      expect(added.isCancelled, isTrue);
      expect(older.isCancelled, isTrue);
      expect(parent.isCancelled, isFalse);

      phase = 'setup';
      all.complete();
      async.flushMicrotasks();
      expect(
        added.outcome,
        isA<Cancelled>().having(
          (cancelled) => cancelled.reason,
          'reason',
          isA<RulesCancelReason>(),
        ),
      );
      expect(parent.isFinished, isTrue);
      unawaited(solo.close());
      async.flushMicrotasks();
    });
  });
}
