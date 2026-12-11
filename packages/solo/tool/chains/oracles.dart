// The oracles of the chains heard at the hooks of the controller and between
// two events, each tagged with its label: [S1] to [S14] as the plan of stage
// one numbers them, [S0] for a run that broke the chains themselves.

import 'package:solo/solo.dart';

import 'world.dart';

extension WorldOracles on World {
  // [S1] A root starts only when nobody runs in its place, while its start
  // rule holds, and not after `close(cancel)`.
  void startedChecks(Tracked t) {
    if (!t.isRoot) return;
    for (final o in jobs) {
      if (o != t && o.isRoot && o.started && !o.job.isFinished) {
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
    // the job's own rules, and in the queue `close(cancel)` and
    // `clear(force: true)`.
    final reason = t.markReason;
    final spec = t.spec;
    if (spec != null &&
        !spec.cancellable &&
        t.held &&
        reason != null &&
        reason is! RulesCancelReason) {
      final allowed =
          !t.started &&
          (t.markedDuring!.startsWith('close(cancel') ||
              t.markedDuring == 'clear(force: true)');
      if (!allowed) {
        violate(
          'S13',
          '${t.name} (cancellable: false) accepted ${reason.name} '
              'during ${t.markedDuring}',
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

  void checkBetweenEvents(bool external) {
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
