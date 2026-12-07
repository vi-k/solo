@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:async_job/engine.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'support/cancel_reason.dart';
import 'support/delay.dart';
import 'support/error_observer.dart';
import 'support/probe_job.dart';

/// A cancellation the job cannot refuse, as a rule of a domain gives one.
Cancelled _rule() => Cancelled.by(
  reason: const TestCancelReason('rule'),
  stackTrace: StackTrace.current,
);

/// A job whose checkpoint, once [broken] is raised, cancels the job with a
/// rule and throws it: the checkpoint itself takes the cancellation.
final class _RuleJob extends JobBase<void> implements ChildJob<void> {
  final Future<void> Function(JobContext ctx) _body;

  /// Whether the next checkpoint finds the rule broken.
  bool broken = false;

  _RuleJob(this._body);

  /// Starts the body the way an engine would.
  void launch() => start();

  /// Cancels the job the way a rule does.
  void breakRule() => cancelWith(_rule(), rejectable: false);

  @override
  JobContextBase createContext() => _RuleContext(this);

  @override
  Future<void> execute(covariant _RuleContext ctx) => _body(ctx);
}

/// The context that goes with [_RuleJob].
final class _RuleContext extends JobContextBase {
  final _RuleJob _job;

  _RuleContext(this._job) : super(_job);

  @override
  void check() {
    if (_job.broken) {
      _job.breakRule();
    }
    super.check();
  }
}

/// The error of a call that failed on its own.
final class _CallFailed implements Exception {
  const _CallFailed();
}

/// The error of a remover that throws, with the number of its call.
final class _RemoverFailed implements Exception {
  final int call;

  const _RemoverFailed(this.call);
}

/// A job whose context counts the calls of the removers it hands out, the
/// way an engine that wraps [JobContextBase.addCancelCallback] would.
final class _CountingJob extends JobBase<void> implements ChildJob<void> {
  final Future<void> Function(JobContext ctx) _body;

  /// Whether a remover throws once it has let go of its callback.
  final bool throwOnRemove;

  late final _CountingContext context;

  _CountingJob(this._body, {this.throwOnRemove = false});

  /// Starts the body the way an engine would.
  void launch() => start();

  @override
  JobContextBase createContext() =>
      context = _CountingContext(this, throwOnRemove: throwOnRemove);

  @override
  Future<void> execute(covariant _CountingContext ctx) => _body(ctx);
}

/// The context that goes with [_CountingJob].
final class _CountingContext extends JobContextBase {
  /// Whether a remover throws once it has let go of its callback.
  final bool throwOnRemove;

  /// How many times a remover this context handed out was called.
  int removals = 0;

  _CountingContext(super.job, {required this.throwOnRemove});

  @override
  void Function() addCancelCallback(void Function() callback) {
    final remove = super.addCancelCallback(callback);
    return () {
      removals++;
      remove();
      if (throwOnRemove) throw _RemoverFailed(removals);
    };
  }
}

void main() {
  test('the callback hears a cancellation while the action runs, and join '
      'waits for the action', () {
    fakeAsync((async) {
      final log = <String>[];
      Object? thrown;
      final job = Job<void>((ctx) async {
        try {
          await ctx.join(() async {
            log.add('action started');
            await delay(10);
            log.add('action ended');
          }, onCancel: () => log.add('stop'));
        } on Cancelled catch (error) {
          thrown = error;
          rethrow;
        }
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['action started', 'stop', 'action ended']);
      expect(thrown, isA<Cancelled>());
      expect(job.outcome, isA<Cancelled>());
    });
  });

  test('a job already cancelled throws and never calls the callback', () {
    fakeAsync((async) {
      final log = <String>[];
      Object? thrown;
      final job = Job<void>((ctx) async {
        try {
          await ctx.abandonable(() => delay(10));
        } on Cancelled {
          // Walked past on purpose: the job stays cancelled.
        }
        try {
          await ctx.join(() async {
            log.add('action');
          }, onCancel: () => log.add('stop'));
        } on Cancelled catch (error) {
          thrown = error;
          rethrow;
        }
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, isEmpty);
      expect(thrown, isA<Cancelled>());
    });
  });

  test('a cancellation the checkpoint of join takes never calls the '
      'callback', () {
    fakeAsync((async) {
      final log = <String>[];
      late final _RuleJob job;
      job = _RuleJob((ctx) async {
        await ctx.abandonable(() => delay(5));
        job.broken = true;
        await ctx.join(() async {
          log.add('action');
        }, onCancel: () => log.add('stop'));
      })..launch();
      async.flushTimers();
      expect(log, isEmpty);
      expect(
        (job.outcome! as Cancelled).reason,
        isA<TestCancelReason>().having((r) => r.name, 'name', 'rule'),
      );
    });
  });

  group('a cancellation after the action came back never calls the '
      'callback', () {
    test('after a value', () {
      fakeAsync((async) {
        final log = <String>[];
        final job = Job<void>((ctx) async {
          await ctx.join(() => delay(5), onCancel: () => log.add('stop'));
          await ctx.abandonable(() => delay(50));
        });
        async.elapse(const Duration(milliseconds: 20));
        job.cancel().ignore();
        async.flushTimers();
        expect(log, isEmpty);
        expect(job.outcome, isA<Cancelled>());
      });
    });

    test('after an error', () {
      fakeAsync((async) {
        final log = <String>[];
        final job = Job<void>((ctx) async {
          try {
            await ctx.join(() async {
              await delay(5);
              throw const _CallFailed();
            }, onCancel: () => log.add('stop'));
          } on _CallFailed {
            log.add('caught');
          }
          await ctx.abandonable(() => delay(50));
        });
        async.elapse(const Duration(milliseconds: 20));
        job.cancel().ignore();
        async.flushTimers();
        expect(log, ['caught']);
        expect(job.outcome, isA<Cancelled>());
      });
    });

    test('after a value the action returns at once, before join goes on', () {
      fakeAsync((async) {
        final log = <String>[];
        late final Job<void> job;
        job = Job<void>((ctx) async {
          final pending = ctx.join<int>(
            () => 7,
            onCancel: () => log.add('stop'),
          );
          // The action is over; join has not gone on yet.
          job.cancel().ignore();
          await pending;
        });
        async.flushMicrotasks();
        expect(log, isEmpty);
        expect(job.outcome, isA<Cancelled>());
      });
    });

    test('but a future lets it go only once join has its value', () {
      fakeAsync((async) {
        final log = <String>[];
        final completer = Completer<int>();
        final job = Job<void>((ctx) async {
          await ctx.join<int>(
            () => completer.future,
            onCancel: () => log.add('stop'),
          );
        });
        async.flushMicrotasks();
        // The future is completed, but join hears it in a later turn: the
        // call is still the action's until then.
        completer.complete(7);
        job.cancel().ignore();
        async.flushMicrotasks();
        expect(log, ['stop']);
        expect(job.outcome, isA<Cancelled>());
      });
    });

    test('nor after a future that a sync completer completes', () {
      fakeAsync((async) {
        final log = <String>[];
        final completer = Completer<int>.sync();
        final job = Job<void>((ctx) async {
          await ctx.join<int>(
            () => completer.future,
            onCancel: () => log.add('stop'),
          );
          await ctx.abandonable(() => delay(50));
        });
        async.flushMicrotasks();
        // A sync completer hands join the value inside `complete`.
        completer.complete(7);
        job.cancel().ignore();
        async.flushTimers();
        expect(log, isEmpty);
        expect(job.outcome, isA<Cancelled>());
      });
    });

    test('after a synchronous throw of the action', () {
      fakeAsync((async) {
        final log = <String>[];
        final job = Job<void>((ctx) async {
          try {
            await ctx.join<void>(
              () => throw const _CallFailed(),
              onCancel: () => log.add('stop'),
            );
          } on _CallFailed {
            log.add('caught');
          }
          await ctx.abandonable(() => delay(50));
        });
        async.elapse(const Duration(milliseconds: 20));
        job.cancel().ignore();
        async.flushTimers();
        expect(log, ['caught']);
        expect(job.outcome, isA<Cancelled>());
      });
    });
  });

  test('the callback hears a cancellation the action makes synchronously at '
      'its start', () {
    fakeAsync((async) {
      final log = <String>[];
      Object? thrown;
      final job = Job<void>((ctx) async {
        try {
          await ctx.join(() {
            ctx.job.cancel().ignore();
            log.add('action');
            return delay(5);
          }, onCancel: () => log.add('stop'));
        } on Cancelled catch (error) {
          thrown = error;
          rethrow;
        }
      });
      async.flushTimers();
      expect(log, ['stop', 'action']);
      expect(thrown, isA<Cancelled>());
      expect(job.outcome, isA<Cancelled>());
    });
  });

  test('an error of the callback goes to onError and the rest go on', () {
    fakeAsync((async) {
      final log = <String>[];
      final errors = <Object>[];
      // Answering: where the error goes after the observer is the business
      // of the error rules, not of this test.
      final job = Job<void>(observer: ErrorObserver.answering(errors), (
        ctx,
      ) async {
        ctx.onCancel(() => log.add('before'));
        final call = ctx.join(() async {
          await delay(10);
          log.add('action ended');
        }, onCancel: () => throw StateError('the callback failed'));
        ctx.onCancel(() => log.add('after'));
        await call;
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['before', 'after', 'action ended']);
      expect(errors, [isA<StateError>()]);
      expect(job.outcome, isA<Cancelled>());
    });
  });

  test('the callback keeps its place among the callbacks of onCancel', () {
    fakeAsync((async) {
      final log = <String>[];
      final job = Job<void>((ctx) async {
        ctx.onCancel(() => log.add('before'));
        final call = ctx.join(() => delay(10), onCancel: () => log.add('join'));
        ctx.onCancel(() => log.add('after'));
        await call;
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['before', 'join', 'after']);
    });
  });

  group('inside uncancellable', () {
    test('a held cancellation never calls the callback', () {
      fakeAsync((async) {
        final log = <String>[];
        final job = Job<void>((ctx) async {
          await ctx.uncancellable(() async {
            await ctx.join(() => delay(10), onCancel: () => log.add('stop'));
            await delay(10);
          });
        });
        async.elapse(const Duration(milliseconds: 5));
        job.cancel().ignore();
        async.flushTimers();
        expect(log, isEmpty);
        expect(job.outcome, isA<Cancelled>());
      });
    });

    test('a rule calls it at once', () {
      fakeAsync((async) {
        final log = <String>[];
        final job = ProbeJob<void>((ctx) async {
          await ctx.uncancellable(() async {
            await ctx.join(() async {
              await delay(10);
              log.add('action ended');
            }, onCancel: () => log.add('stop'));
          });
        })..launch();
        async.elapse(const Duration(milliseconds: 5));
        job.cancelBy(_rule(), rejectable: false);
        async.flushTimers();
        expect(log, ['stop', 'action ended']);
        expect(job.outcome, isA<Cancelled>());
      });
    });
  });

  test('an engine finishing the job by hand never calls the callback', () {
    fakeAsync((async) {
      final log = <String>[];
      final job = ProbeJob<void>((ctx) async {
        await ctx.join(() async {
          await delay(10);
          log.add('action ended');
        }, onCancel: () => log.add('stop'));
      })..launch();
      async.elapse(const Duration(milliseconds: 5));
      job.drop(const Done(null));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['action ended']);
      expect(job.outcome, isA<Done<void>>());
    });
  });

  test('join from unattended work after the body ended hears a cancellation '
      'while its action runs', () {
    fakeAsync((async) {
      final log = <String>[];
      final job = Job<void>((ctx) async {
        ctx
          ..onDispose(() => delay(40))
          ..unattended(() async {
            try {
              await ctx.join(() async {
                await delay(10);
                log.add('action ended');
              }, onCancel: () => log.add('stop'));
            } on Cancelled {
              log.add('cancelled');
            }
          });
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['stop', 'action ended', 'cancelled']);
    });
  });

  test('join from unattended work after the body ended lets go of the '
      'callback as its action ends', () {
    fakeAsync((async) {
      final log = <String>[];
      final job = Job<void>((ctx) async {
        ctx
          ..onDispose(() => delay(40))
          ..unattended(() async {
            await ctx.join(() async {
              await delay(10);
              log.add('action ended');
            }, onCancel: () => log.add('stop'));
            log.add('returned');
          });
      });
      // The action ended at 10 ms; the job still runs its cleanup.
      async.elapse(const Duration(milliseconds: 20));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['action ended', 'returned']);
    });
  });

  for (final kind in ['a value', 'a future', 'a throw']) {
    test('join calls the remover once after $kind', () {
      fakeAsync((async) {
        final job = _CountingJob((ctx) async {
          try {
            await ctx.join<int>(
              () => switch (kind) {
                'a value' => 7,
                'a future' => Future.value(7),
                _ => throw const _CallFailed(),
              },
              onCancel: () {},
            );
          } on _CallFailed {
            // The throw is the point of the case.
          }
        })..launch();
        async.flushMicrotasks();
        expect(job.context.removals, 1);
        expect(job.outcome, isA<Done<void>>());
      });
    });
  }

  test('join calls a remover that throws once, and throws its error', () {
    fakeAsync((async) {
      final errors = <Object>[];
      final job = _CountingJob((ctx) async {
        try {
          await ctx.join<int>(() => 7, onCancel: () {});
        } on _RemoverFailed catch (error) {
          errors.add(error);
        }
      }, throwOnRemove: true)..launch();
      async.flushMicrotasks();
      expect(job.context.removals, 1);
      expect(errors, [isA<_RemoverFailed>().having((e) => e.call, 'call', 1)]);
    });
  });

  test('two calls with one callback each keep their own registration', () {
    fakeAsync((async) {
      final log = <String>[];
      void stop() => log.add('stop');
      final job = Job<void>((ctx) async {
        final short = ctx.join(() => delay(5), onCancel: stop);
        final long = ctx.join(() => delay(20), onCancel: stop);
        await short;
        await long;
      });
      async.elapse(const Duration(milliseconds: 10));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['stop']);
      expect(job.outcome, isA<Cancelled>());
    });
  });

  test('with discard, a cancellation calls the callback and discards the '
      'value', () {
    fakeAsync((async) {
      final log = <String>[];
      final job = Job<void>((ctx) async {
        await ctx.join(
          () async {
            await delay(10);
            return 'socket';
          },
          discard: (value) => log.add('discarded $value'),
          onCancel: () => log.add('stop'),
        );
        log.add('body went on');
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['stop', 'discarded socket']);
      expect(job.outcome, isA<Cancelled>());
    });
  });

  test('a callback that cancels the job again is not called twice', () {
    fakeAsync((async) {
      final log = <String>[];
      late final Job<void> job;
      job = Job<void>((ctx) async {
        await ctx.join(
          () => delay(10),
          onCancel: () {
            log.add('stop');
            job.cancel().ignore();
          },
        );
      });
      async.elapse(const Duration(milliseconds: 5));
      job.cancel().ignore();
      async.flushTimers();
      expect(log, ['stop']);
      expect(job.outcome, isA<Cancelled>());
    });
  });
}
