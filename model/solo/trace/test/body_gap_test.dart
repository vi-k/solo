import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:solo/solo.dart';
import 'package:test/test.dart';

/// A pool, written to from outside.
final class _Lanes extends SoloLanes<int> {
  _Lanes(int cap) : super(0) {
    p = pool('P', concurrency: cap);
  }

  late final SoloQueueOwner<int> p;

  void write() => externalSetState(currentState + 1);
}

/// What one call [how] made from the `canStart` of another job does to the
/// running job `a` of a pool of [cap]: [ended] says whether the body of `a`
/// is let go before the pass that asks, so that it has returned and `a` is
/// not over yet when the pass runs.
final class _Gap {
  _Gap(this.how, {required this.ended, this.cap = 3}) {
    final debug = Solo.debug;
    Solo.debug = (message) {
      if (message.endsWith(': queue has no ready jobs')) lines.add(message);
    };
    try {
      fakeAsync(_run);
    } finally {
      Solo.debug = debug;
    }
  }

  final String how;
  final bool ended;
  final int cap;
  late final _Lanes _ctl;

  /// `a.isFinished` when the window opens, and `a.isCancelled` after the
  /// call made from it.
  bool? finishedInWindow;
  bool? cancelledInWindow;

  /// The lines of empty steps the pump said.
  final lines = <String>[];

  late final Outcome<void>? outcome;

  /// Whether the job whose `canStart` made the call runs at the end.
  late final bool otherRunning;

  void _run(FakeAsync async) {
    _ctl = _Lanes(cap);
    var doomed = false;
    final body = Completer<void>();
    final a = _ctl.p.job<int, void>(
      (ctx) => body.future,
      key: 'k1',
      keepWhile: (state) => !doomed,
    );
    _ctl.p.enqueueJob(a);
    async.flushMicrotasks();
    expect(a.isRunning, isTrue);
    if (ended) body.complete();
    // Its body waits, as every body of a scenario does until its `end`.
    final b = _ctl.p.enqueue<int, void>(
      (ctx) => Completer<void>().future,
      canStart: (state) {
        finishedInWindow = a.isFinished;
        switch (how) {
          case 'keep':
            doomed = true;
            _ctl.write();
            doomed = false;
          case 'cancel':
            unawaited(a.cancel());
          case 'cancelAll':
            unawaited(_ctl.cancelAll());
          case 'close':
            unawaited(_ctl.close());
          case 'restart':
            _ctl.p.enqueue<int, void>(
              (ctx) async {},
              key: 'k1',
              policy: Policy.restart,
            );
        }
        cancelledInWindow = a.isCancelled;
        return true;
      },
    );
    async.flushMicrotasks();
    if (!ended) {
      body.complete();
      async.flushMicrotasks();
    }
    outcome = a.outcome;
    otherRunning = b.isRunning;
  }
}

Type? _reason(Outcome<void>? outcome) =>
    outcome is Cancelled ? outcome.reason.runtimeType : null;

void main() {
  // The body of a job has returned and the job is not over yet: a pass run
  // between the two asks the rules of another job. The rules cancel the
  // job no more; every other cancellation still does.
  group('after the body returned', () {
    test('a write its keepWhile refuses leaves the job done', () {
      final gap = _Gap('keep', ended: true);
      expect(gap.finishedInWindow, isFalse);
      expect(gap.cancelledInWindow, isFalse);
      expect(gap.outcome, isA<Done<void>>());
    });

    for (final (how, reason) in [
      ('cancel', ManualCancelReason),
      ('cancelAll', ManualCancelReason),
      ('close', ClosedCancelReason),
      ('restart', ReplacedCancelReason),
    ]) {
      test('$how cancels the job', () {
        final gap = _Gap(how, ended: true);
        expect(gap.finishedInWindow, isFalse);
        expect(gap.cancelledInWindow, isTrue);
        expect(_reason(gap.outcome), reason);
      });
    }
  });

  test('while the body runs, a write its keepWhile refuses cancels it', () {
    final gap = _Gap('keep', ended: false);
    expect(gap.cancelledInWindow, isTrue);
    expect(_reason(gap.outcome), RulesCancelReason);
  });

  // The fixture keep-after-body is this run on a pool of two.
  test('the fixture keep-after-body is what the code does', () {
    final gap = _Gap('keep', ended: true, cap: 2);
    expect(gap.finishedInWindow, isFalse);
    expect(gap.cancelledInWindow, isFalse);
    expect(gap.outcome, isA<Done<void>>());
    expect(gap.lines, isEmpty);
    expect(gap.otherRunning, isTrue);
  });
}
