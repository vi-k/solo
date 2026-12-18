// The oracles of the chains heard at the hooks of the controller and between
// two events, each tagged with its label: [S1] to [S15] as the plan of stage
// one numbers them, [S16] added by task 15 of the tracker, [S0] for a run that
// broke the chains themselves.

import 'package:async_job/engine.dart' show JobBase;
import 'package:solo/solo.dart';

import 'world.dart';

extension WorldOracles on World {
  // [S1] A root starts only when nobody runs in its place, while its start
  // rule holds, and not after `close(cancel)`.
  void startedChecks(Tracked t) {
    if (!t.isRoot) return;
    // Running beside it in its place: every root of a `Solo`, the roots of
    // its lane, or of its pool.
    final beside = [
      for (final o in jobs)
        if (o != t &&
            o.isRoot &&
            o.started &&
            !o.job.isFinished &&
            o.dest == t.dest)
          o,
    ];
    if (t.dest == 1 && ctl is LanesCtl) {
      if (beside.length >= 2) {
        violate(
          'S1',
          '${t.name} starts in a pool of 2 beside ${beside.join(', ')}',
        );
      }
      final key = t.spec!.key;
      for (final o in beside) {
        if (key != null && o.spec!.key == key) {
          violate('S1', '${t.name} starts beside ${o.name} of key $key');
        }
      }
    } else {
      for (final o in beside) {
        violate('S1', '${t.name} starts while ${o.name} still runs');
      }
    }
    final ban = t.spec!.startBan;
    if (ban != null && ctl.currentState == ban) {
      violate('S1', '${t.name} starts though canStart is false');
    }
    if (closeDrains == false) violate('S1', '${t.name} starts after close');
  }

  void finishedChecks(Tracked t) {
    final outcome = t.job.outcome;
    // [S3] A job that accepted a cancellation ends with it.
    if (t.markReason != null && outcome is! Cancelled) {
      violate('S3', '${t.name} accepted a cancellation and ended $outcome');
    }
    // [S4] Every `Failed` is heard by `onError`, once.
    if (outcome case Failed(:final error)) {
      final times = t.heard.where((e) => identical(e, error)).length;
      if (times != 1) {
        violate(
          'S4',
          '${t.name} ended $outcome, onError heard it $times times',
        );
      }
    }
    // [S5] `onFinish` once, a resource released once, a parent after its
    // children.
    for (final id in t.arrived) {
      if (t.disposed[id] != 1) {
        violate(
          'S5',
          '${t.name} ended with g$id disposed ${t.disposed[id] ?? 0} times',
        );
      }
    }
    for (final c in t.children) {
      if (!c.job.isFinished) {
        violate('S5', '${t.name} ended before its child ${c.name}');
      }
    }
    if (t.finishes > 1) {
      violate('S5', '${t.name} finished ${t.finishes} times');
    }
    // [S13] `cancellable: false` turns down every request once held, but
    // the job's own rules, and in the queue `close(cancel)`,
    // `clear(force: true)` and `cancelAll(force: true)`. Read off the
    // outcome: a job taken out of the queue ends `Cancelled` without
    // accepting anything.
    final reason = t.markReason;
    final spec = t.spec;
    if (spec != null &&
        !spec.cancellable &&
        t.held &&
        outcome is Cancelled &&
        outcome.reason is! RulesCancelReason) {
      final during = t.markedDuring ?? event;
      final allowed =
          !t.started &&
          (outcome.reason is ClosedCancelReason ||
              during.startsWith('clear(force: true') ||
              during == 'cancelAll(force: true)');
      if (!allowed) {
        violate(
          'S13',
          '${t.name} (cancellable: false) ended $outcome during $during',
        );
      }
    }
    // [S15] A deadline that runs out while the body runs ends the job
    // `Cancelled` with its reason, unless a cancellation was asked for
    // before: the first request wins. A section the body waits for holds
    // it back to its end, and the job ends with it all the same; the rules
    // of the job go through the section and may come first.
    // Nor does it run out before its time: a job ends with its deadline
    // only once its body has run that long.
    final limit = spec?.timeout;
    if (outcome is Cancelled &&
        outcome.reason is TimeoutCancelReason &&
        limit != null &&
        (!t.ran || clock() - t.bodyStartedAt < Duration(seconds: limit))) {
      violate(
        'S15',
        '${t.name} ended $outcome after '
            '${t.ran ? clock() - t.bodyStartedAt : 'no body'} of ${limit}s',
      );
    }
    // The rules may also come first at the very moment of the deadline:
    // another job's deadline, its timer made earlier, writes a state they
    // turn down before this job's own timer runs.
    if (t.deadlineHit) {
      final rules = outcome is Cancelled && outcome.reason is RulesCancelReason;
      final sameMoment =
          limit != null &&
          t.markedAt == t.bodyStartedAt + Duration(seconds: limit);
      final ok =
          outcome is Cancelled &&
          (t.askedBefore ||
              outcome.reason is TimeoutCancelReason ||
              (rules && (t.deadlineHeld || sameMoment)));
      if (!ok) {
        violate(
          'S15',
          '${t.name} ran out of time'
              '${t.askedBefore ? ' after a request' : ''} and ended $outcome',
        );
      }
    }
    // [S9] A drain runs what was queued, it does not drop it.
    if ((closeDrains ?? false) &&
        (queuedAtClose?.contains(t) ?? false) &&
        reason is ClosedCancelReason) {
      violate('S9', '${t.name}, queued before close(drain), ended $outcome');
    }
    // [S14] `ifFailed` and `ifCancelled` write the state only with the right
    // to: the body ran, the rules did not take the right away, and the
    // handler is the one of the outcome.
    if (spec != null && t.corrections.isNotEmpty) {
      final want = switch (outcome) {
        Failed() => spec.ifFailed,
        Cancelled() => spec.ifCancelled,
        _ => null,
      };
      final wrote = t.corrections.join(', ');
      if (!t.ran) {
        violate('S14', '${t.name} never ran its body and wrote $wrote');
      } else if (t.revoked) {
        violate('S14', '${t.name} lost the right to correct and wrote $wrote');
      } else if (t.corrections.length > 1 || t.corrections.single != want) {
        violate('S14', '${t.name} ended $outcome and wrote $wrote');
      }
    }
  }

  /// S8: a failure nobody observes is answered in `onUnanswered`, once: a
  /// root that ended `Failed` hears its error there exactly once, and no job
  /// hears one error twice.
  void checkUnanswered() {
    for (final t in jobs) {
      final seen = Set<Object>.identity();
      for (final e in t.unanswered) {
        if (!seen.add(e)) {
          violate('S8', '${t.name}: onUnanswered heard $e twice');
        }
      }
      final outcome = t.job.outcome;
      if (t.isRoot && outcome is Failed) {
        final n = t.unanswered.where((e) => identical(e, outcome.error)).length;
        if (n != 1) {
          violate(
            'S8',
            '${t.name} ended $outcome, onUnanswered heard it $n times',
          );
        }
      }
    }
  }

  void checkBetweenEvents(bool external) {
    // [S16] Once the body has ended, a read through the context hears the
    // refusal of the rules and cancels nothing; the oracle itself is in
    // `watch`. Every job whose body has ended while it waits for a child is
    // read here unless it is already cancelled: a cancelled job has nothing
    // left for its rules to take. `stateAs` has a check of its own: `Never`
    // is no state, so it always refuses.
    for (final t in [...jobs]) {
      final ctx = t.ctx;
      // ignore: invalid_use_of_protected_member, the end the rules go by
      if (ctx == null || !(t.job as JobBase).bodyEnded) continue;
      if (t.job.isFinished || t.job.isCancelled) continue;
      try {
        ctx.state;
      } on Cancelled {
        // Its rules turn the state down.
      } on Object catch (e) {
        violate('S16', '${t.name} read after its body threw $e');
      }
      try {
        ctx.stateAs<Never>();
      } on Cancelled {
        // The refusal of the type.
      } on Object catch (e) {
        violate('S16', '${t.name} stateAs after its body threw $e');
      }
    }
    for (final t in jobs) {
      // [S7] An uncancellable section holds a request back; only the job's
      // own rules pass through it.
      if (t.inSection > 0 &&
          t.markReason != null &&
          t.markReason is! RulesCancelReason &&
          t.markedDuring != null) {
        violate(
          'S7',
          '${t.name} accepted ${t.markReason!.name} inside uncancellable',
        );
      }
      for (final entry in t.disposed.entries) {
        if (entry.value > 1) {
          violate('S5', '${t.name} disposed g${entry.key} twice');
        }
      }
    }
    // [S2] An outside write asks the rules of the running job.
    if (external) {
      for (final t in jobs) {
        final ban = t.spec?.keepBan;
        if (t.isRoot &&
            t.started &&
            !t.bodyEnded &&
            !t.job.isFinished &&
            ban != null &&
            ctl.currentState == ban &&
            t.markReason == null) {
          violate('S2', '${t.name} runs on though keepWhile is false');
        }
      }
    }
  }
}
