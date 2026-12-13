@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:async_job/async_job.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

/// A child cancelled before its parent runs it is taken as cancelled: the
/// parent ends as it would had the cancellation come a moment later, after
/// the call, and not with an error that blames the caller.
void main() {
  Job<void> waitingParent(
    Completer<void> gate,
    Future<void> Function(JobContext ctx) then,
  ) => Job<void>((ctx) async {
    await ctx.join(() => gate.future);
    await then(ctx);
  });

  Matcher cancelledByBody(Cancelled cause) => isA<Cancelled>()
      .having((c) => c.reason, 'reason', isA<BodyCancelReason>())
      .having(
        (c) => (c.reason as BodyCancelReason).cause,
        'cause',
        same(cause),
      );

  test('ctx.run of such a child ends the parent as one cancelled later', () {
    fakeAsync((async) {
      final marked = <bool>[];
      for (final early in [true, false]) {
        final gate = Completer<void>();
        final child = Job.deferred<void>(
          key: 'child',
          (ctx) => ctx.abandonable(() => Completer<void>().future),
        );
        final parent = waitingParent(gate, (ctx) => ctx.run(child));
        async.flushMicrotasks();
        if (early) {
          child.cancel().ignore();
          gate.complete();
        } else {
          gate.complete();
          async.flushMicrotasks();
          child.cancel().ignore();
        }
        async.flushMicrotasks();
        final cancelled = child.outcome! as Cancelled;
        expect(parent.outcome, cancelledByBody(cancelled), reason: '$early');
        marked.add(parent.isCancelled);
      }
      expect(marked, [true, true]);
    });
  });

  test('a child that cannot be cancelled once it runs is taken the same', () {
    fakeAsync((async) {
      final gate = Completer<void>();
      final child = Job.deferred<void>(
        key: 'child',
        cancellable: false,
        (ctx) async {},
      );
      final parent = waitingParent(gate, (ctx) => ctx.run(child));
      async.flushMicrotasks();
      child.cancel().ignore();
      gate.complete();
      async.flushMicrotasks();
      expect(parent.outcome, cancelledByBody(child.outcome! as Cancelled));
    });
  });

  test('ctx.start of such a child does nothing', () {
    fakeAsync((async) {
      final gate = Completer<void>();
      final child = Job.deferred<void>(key: 'child', (ctx) async {});
      final parent = waitingParent(gate, (ctx) async => ctx.start(child));
      async.flushMicrotasks();
      child.cancel().ignore();
      gate.complete();
      async.flushMicrotasks();
      expect(parent.outcome, isA<Done<void>>());
      expect(child.outcome, isA<Cancelled>());
    });
  });

  test('ctx.start under a cancelled parent still refuses it', () {
    fakeAsync((async) {
      final child = Job.deferred<void>(key: 'child', (ctx) async {});
      Object? thrown;
      final parent = Job<void>((ctx) async {
        await ctx.uncancellable(() => Future<void>.delayed(Duration.zero));
        try {
          ctx.start(child);
        } on Object catch (error) {
          thrown = error;
          rethrow;
        }
      });
      async.flushMicrotasks();
      child.cancel().ignore();
      parent.cancel().ignore();
      async.elapse(Duration.zero);
      expect(thrown, same(parent.outcome));
      expect(parent.outcome, isA<Cancelled>());
    });
  });

  test('ctx.runAll takes such a branch for one cancelled at its start', () {
    fakeAsync((async) {
      final gate = Completer<void>();
      final a = Job.deferred<int>(key: 'a', (ctx) async => 1);
      var bStarted = false;
      final b = Job.deferred<int>(key: 'b', (ctx) async {
        bStarted = true;
        await ctx.abandonable(() => Completer<void>().future);
        return 2;
      });
      final parent = waitingParent(gate, (ctx) => ctx.runAll([a, b]));
      async.flushMicrotasks();
      a.cancel().ignore();
      gate.complete();
      async.flushMicrotasks();
      expect(bStarted, isTrue);
      expect(
        b.outcome,
        isA<Cancelled>().having(
          (c) => c.reason,
          'reason',
          isA<SiblingCancelReason>(),
        ),
      );
      expect(parent.outcome, cancelledByBody(a.outcome! as Cancelled));
    });
  });
}
