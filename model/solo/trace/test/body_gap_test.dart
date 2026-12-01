import 'dart:async';

import 'package:async_job/engine.dart' show JobBase;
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

/// When the test lets the body of `a` go.
enum _Release {
  /// Before the call that schedules the pass: the body has returned and `a`
  /// is not over yet when the pass runs.
  beforePass,

  /// After the call that schedules the pass, in the same turn: the pass
  /// runs before the body returns.
  afterPassScheduled,

  /// After the flush that runs the pass.
  afterFlush,
}

/// What one call [how] made from the `canStart` of another job does to the
/// running job `a` of a pool of [cap], its body let go at [release].
final class _Gap {
  _Gap(this.how, this.release, {this.cap = 3}) {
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
  final _Release release;
  final int cap;
  late final _Lanes _ctl;

  /// `a.isFinished` when the window opens, and `a.isCancelled` after the
  /// call made from it.
  bool? finishedInWindow;
  bool? cancelledInWindow;

  /// The flag the generator writes as `back`, read when the window opens:
  /// whether the body of `a` has returned.
  bool? returnedInWindow;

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
    if (release == _Release.beforePass) body.complete();
    // Its body waits, as every body of a scenario does until its `end`.
    final b = _ctl.p.enqueue<int, void>(
      (ctx) => Completer<void>().future,
      canStart: (state) {
        finishedInWindow = a.isFinished;
        // ignore: invalid_use_of_protected_member
        returnedInWindow = (a as JobBase<void>).bodyEnded;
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
    if (release == _Release.afterPassScheduled) body.complete();
    async.flushMicrotasks();
    if (release == _Release.afterFlush) {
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
      final gap = _Gap('keep', _Release.beforePass);
      expect(gap.finishedInWindow, isFalse);
      expect(gap.returnedInWindow, isTrue);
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
        final gap = _Gap(how, _Release.beforePass);
        expect(gap.finishedInWindow, isFalse);
        expect(gap.cancelledInWindow, isTrue);
        expect(_reason(gap.outcome), reason);
      });
    }
  });

  test('while the body runs, a write its keepWhile refuses cancels it', () {
    final gap = _Gap('keep', _Release.afterFlush);
    expect(gap.returnedInWindow, isFalse);
    expect(gap.cancelledInWindow, isTrue);
    expect(_reason(gap.outcome), RulesCancelReason);
  });

  // The body is let go in the turn that scheduled the pass: the pass runs
  // first. An `end` before the flush says nothing of the moment; the flag
  // the generator writes as `back` does.
  test('a body let go after the pass was scheduled has not returned', () {
    final gap = _Gap('keep', _Release.afterPassScheduled);
    expect(gap.finishedInWindow, isFalse);
    expect(gap.returnedInWindow, isFalse);
    expect(gap.cancelledInWindow, isTrue);
    expect(_reason(gap.outcome), RulesCancelReason);
  });

  // The forged fixture late-end is this run on a pool of two, with the
  // cancellation left out.
  test('the code cancels where the forged fixture late-end does not', () {
    final gap = _Gap('keep', _Release.afterPassScheduled, cap: 2);
    expect(gap.returnedInWindow, isFalse);
    expect(gap.cancelledInWindow, isTrue);
    expect(gap.lines, isEmpty);
  });

  // The fixture keep-after-body is this run on a pool of two.
  test('the fixture keep-after-body is what the code does', () {
    final gap = _Gap('keep', _Release.beforePass, cap: 2);
    expect(gap.finishedInWindow, isFalse);
    expect(gap.returnedInWindow, isTrue);
    expect(gap.cancelledInWindow, isFalse);
    expect(gap.outcome, isA<Done<void>>());
    expect(gap.lines, isEmpty);
    expect(gap.otherRunning, isTrue);
  });
}
