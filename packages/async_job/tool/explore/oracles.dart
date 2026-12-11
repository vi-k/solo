// The oracles of the explorer, each tagged with its number: [C1] to [C20]
// as the records of 2026-11-26 number them, [C21] to [C26] of the words of
// stage one, [C0] for a run that broke the explorer itself.

import 'dart:async';
import 'dart:collection';

import 'package:async_job/engine.dart';

import 'oracles.dart';
import 'scenario.dart';

extension RunOracles on Run1 {
  void finishedHook(Job<Object?> job) {
    final rec = byJob[job]!
      ..finishes += 1
      ..finishOrder = clock++
      ..outcomeAtFinish ??= job.outcome
      ..finishedClosed = ruleClosed;
    rec.markedAtFinish = rec.job.marked;
    if (rec.timer case final t? when t.active) {
      note('C14', '$rec finished with its deadline still armed');
    }
    if (!rec.hand) {
      for (final r in rec.res) {
        // A value the body waited for is released before the job ends; one
        // that arrived for a call nobody waits for any more is released on
        // arrival, which may come after.
        if (r.kind == 'disc') {
          // Released unless the job ends Done: a value the body holds; one
          // that never reached it is released on arrival.
          if (r.registered && r.disposed != (job.outcome is Done ? 0 : 1)) {
            note(
              'C18',
              '$rec finished ${job.outcome} with discard of resource ${r.id} '
                  'run ${r.disposed} times',
            );
          }
          continue;
        }
        final gone = r.kind == 'hold' ? r.arrived : r.registered;
        if (gone && r.disposed != 1) {
          note('C6', '$rec finished before resource ${r.id} was disposed');
        }
      }
    }
  }

  void endChecks() {
    if (sched.periodic > 0) note('C14', 'a periodic timer was made');
    for (final t in sched.timers) {
      if (t.owner == null) note('C14', 'a timer nobody owns was made');
      if (t.active) note('C14', '$t is still armed at the end');
    }
    for (final rec in recs) {
      final job = rec.job;
      final o = job.outcome;
      if (!job.isFinished) {
        if (!rec.turnedAway) note('C1', '$rec never finished');
        continue;
      }
      if (rec.finishes != 1) {
        note('C1', '$rec: onFinish ran ${rec.finishes} times');
      }
      if (!identical(o, rec.outcomeAtFinish)) {
        note(
          'C1',
          '$rec: outcome changed after onFinish: ${rec.outcomeAtFinish} '
              '-> $o',
        );
      }
      if (rec.accepted && o is! Cancelled) {
        note('C2', '$rec accepted a cancellation and ended $o');
      }
      if (o case Failed(:final error) when !envelopes.contains(error)) {
        final heard = rec.errors.where((e) => identical(e, error)).length;
        if (heard != 1) {
          note('C3', '$rec: onError heard its failure $heard times');
        }
      }
      if (!rec.hand && !rec.accepted) {
        // The outcome is the body's: work it handed over, its cleanup and the
        // groups it ran change nothing about it.
        if (rec.bodyReturned) {
          if (o is! Done || o.value != 'v${rec.id}') {
            note('C13', '$rec: the body returned and the job ended $o');
          }
        } else if (rec.bodyFailure case final f?) {
          if (o is! Failed || !identical(o.error, f)) {
            note('C13', '$rec: the body threw $f and the job ended $o');
          }
        }
      }
      if (rec.timer case final t? when t.firedLive && !rec.hand) {
        if (o is! Cancelled) note('C14', '$rec ran out of time and ended $o');
      }
      if (rec.cancelledLive && !rec.hand && o is! Cancelled) {
        note('C2', '$rec was cancelled while its body ran and ended $o');
      }
      if (rec.handFirst) {
        final handed = rec.handed!;
        if (rec.markBefore) {
          if (o is! Cancelled) {
            note(
              'C4',
              '$rec was marked cancelled, finished by hand with $handed, '
                  'ended $o',
            );
          }
        } else {
          final ok = switch (handed) {
            Done(:final value) => o is Done && o.value == value,
            Failed(:final error) => o is Failed && identical(o.error, error),
            Cancelled() => o is Cancelled,
          };
          if (!ok) note('C4', '$rec finished by hand with $handed, ended $o');
        }
      }
      // A child the domain turned away with a refusal of its own ends with
      // the parent's cancellation caused by that very refusal, and `run`
      // throws the refusal itself; its body never starts.
      if (rec.refusal case final r?) {
        final caused =
            o is Cancelled &&
            o.reason is ParentCancelReason &&
            identical((o.reason as ParentCancelReason).cause, r);
        if (!caused) note('C24', '$rec, turned away with $r, ended $o');
        if (!identical(rec.runThrew, r)) {
          note('C24', 'run of $rec threw ${rec.runThrew}, not $r');
        }
        if (rec.ran) note('C24', '$rec was turned away and its body ran');
      }
      // A child let in after its parent ended does not start its body: it
      // ends with the error of a start that came too late, or turned away.
      if (rec.overAtAsk) {
        if (rec.ran) {
          note('C26', '$rec was let in after its parent ended and ran');
        } else if (o is! Cancelled && !(o is Failed && o.error is StateError)) {
          note('C26', '$rec was let in after its parent ended and ended $o');
        }
      }
      final p = rec.parent;
      if (p != null && !p.hand && !rec.turnedAway && p.job.isFinished) {
        if (p.finishOrder < rec.finishOrder) {
          note('C5', '$p finished before its child $rec');
        }
      }
      for (final r in rec.res) {
        final times = r.kind == 'disc' && r.registered && o is Done ? 0 : 1;
        if (r.arrived && !rec.hand && r.disposed != times) {
          note('C6', 'resource ${r.id} of $rec disposed ${r.disposed} times');
        }
        if (r.handExpect case final n? when r.disposed != n) {
          note(
            'C7',
            'resource ${r.id} of $rec, on the stack when an engine finished '
                'it by hand, disposed ${r.disposed} times, not $n',
          );
        }
        if (r.keptByHand && r.disposed != 0) {
          note(
            'C7',
            'resource ${r.id} of $rec was disposed of after a finish by '
                'hand',
          );
        }
      }
    }
    groups.forEach(groupChecks);
    if (cfg.answer) answerChecks();
    // Every failure of a body, of its work and of what they waited for
    // reaches `onError` of the job it happened in, once, finished by hand or
    // not; a parent that rethrows it hears it once more, as its own.
    for (final (e, owner) in ours) {
      for (final rec in recs) {
        final n = rec.errors.where((x) => identical(x, e)).length;
        if (n > 1) note('C16', '$rec: onError heard $e $n times');
      }
      if (!owner.errors.any((x) => identical(x, e))) {
        note('C16', '$e of $owner never reached its onError');
      }
    }
    // Nothing in the scenario catches, and nobody answers: a failure that is
    // the outcome of a job is observed through that job -- by its parent, or
    // through the root's `done` -- and every other one reaches the zone,
    // once.
    for (final (e, owner) in ours) {
      final n =
          sched.zoneErrors.where((x) => identical(x, e)).length +
          answers.where((x) => identical(x.$2, e)).length;
      final outcome = recs.any((r) {
        final o = r.job.outcome;
        return o is Failed && carries(o.error, e);
      });
      // A failure the filter names in a job that has accepted a
      // cancellation is the cancellation's: nobody answers for it. `onError`
      // says so, or says `later` when the cancellation came after it.
      final stopped =
          e is StopError && owner.job.outcome is Cancelled ||
          told.any(
            (t) =>
                identical(t.$1, owner) &&
                identical(t.$2, e) &&
                t.$3 == JobErrorAnswer.cancellation,
          );
      if (n > 1 || n == 0 && !outcome && !stopped) {
        note('C17', '$e of $owner reached the zone $n times');
      }
    }
    for (final e in sched.zoneErrors) {
      final mine =
          e is GateError ||
          e is BodyError ||
          e is WorkError ||
          e is HandError ||
          e is StopError ||
          e is RuleError ||
          e is ParallelWaitError;
      // A body that goes on after an engine finished its job by hand meets
      // the finished context at its next call, and so does work handed over
      // with `unattended` that outlives its job or calls in while the stack
      // unwinds: that failure reaches the zone, and nothing else of the core
      // may.
      final late =
          e is StateError &&
          ((anyHand || anyWork) &&
                  e.message.contains('has already finished, cannot') ||
              anyWork &&
                  e.message.contains('is cleaning up after its body, cannot'));
      if (!mine && !late) note('C10', 'zone heard $e');
    }
  }

  // Each failure `onError` was told goes to the answer the job asks for:
  // `answered` means it is asked, `later` that it may be, and nothing else
  // is. A shaky envelope is walked once for the answers and once more for
  // `onError`, and a failure the second walk misses is answered unannounced.
  void answerChecks() {
    for (final rec in recs) {
      final failures = <Object>[];
      for (final (r, e, _) in told) {
        if (identical(r, rec) && !failures.any((f) => identical(f, e))) {
          failures.add(e);
        }
      }
      for (final (r, e) in answers) {
        if (identical(r, rec) && !failures.any((f) => identical(f, e))) {
          failures.add(e);
        }
      }
      for (final f in failures) {
        if (f is Cancelled) continue;
        var a = 0;
        var l = 0;
        for (final (r, e, answer) in told) {
          if (!identical(r, rec) || !identical(e, f)) continue;
          if (answer == JobErrorAnswer.answered) a++;
          if (answer == JobErrorAnswer.later) l++;
        }
        final u = answers
            .where((x) => identical(x.$1, rec) && identical(x.$2, f))
            .length;
        if (u < a) note('C20', '$rec: $f told answered $a times, answered $u');
        if (!shaky.contains(f) && u > a + l) {
          note(
            'C20',
            '$rec: $f answered $u times, told answered $a and later $l',
          );
        }
      }
    }
  }

  bool carries(Object error, Object e) {
    if (identical(error, e)) return true;
    if (error is! ParallelWaitError || !envelopes.contains(error)) return false;
    final inner = error is Shaky
        ? [...error.first, ...error.second]
        : error.errors as Errors;
    return inner.any((x) => identical(x?.error, e));
  }

  void groupChecks(Group group) {
    final involved = [
      group.owner,
      for (final b in group.branches) ...subtree(b),
    ];
    if (involved.any((r) => r.hand)) return;
    if (group.branches.any((b) => b.turnedAway)) return;
    final values = group.values;
    final thrown = group.thrown;
    if (values == null && thrown == null) {
      if (group.owner.job.isFinished) {
        note('C15', '$group neither returned nor threw');
      }
      return;
    }
    if (values != null) {
      if (values.length != group.branches.length) {
        note('C15', '$group returned ${values.length} values');
        return;
      }
      for (final (i, b) in group.branches.indexed) {
        final o = b.job.outcome;
        if (values[i] != 'v${b.id}') {
          note('C15', '$group handed ${values[i]} for $b');
        }
        // "Once the group has handed the list over, the decision is final.
        // Every branch ends Done with the value it gave."
        if (o is! Done || o.value != values[i]) {
          note('C15', '$group handed the list over and $b ended $o');
        }
      }
      return;
    }
    if (!group.finishedAtThrow) {
      note('C15', '$group threw before its branches ended');
    }
    for (final open in group.openAtThrow) {
      note('C15', '$group threw with $open still open');
    }
    final failures = <Object>[
      // A branch that accepted a cancellation before its body failed ends
      // Cancelled, and the failure goes to `onError`, as for a child of
      // `run`: no failure of the group.
      for (final b in group.branches)
        if (b.job.outcome case Failed(:final error)) error,
    ];
    for (final b in group.branches) {
      if (b.job.outcome is Done) {
        note('C15', '$group failed and its branch $b ended ${b.job.outcome}');
      }
    }
    if (failures.isEmpty) {
      // Every branch ended Done and the checkpoint of the commit refused: a
      // rule of the owner's domain, or a cancellation.
      final refused = thrown is RuleError && thrown.job == group.owner.id;
      if (thrown is! Cancelled && !refused) {
        note('C15', '$group threw $thrown with no failure');
      }
    } else if (!failures.any((f) => identical(f, thrown))) {
      note('C15', '$group threw $thrown, not one of the failures $failures');
    }
  }
}

class Obs extends JobObserver {
  Obs(this.run);
  final Run1 run;

  @override
  void onFinish(Job<Object?> job) => run.finishedHook(job);

  @override
  void onError(
    Job<Object?> job,
    Object error,
    StackTrace stackTrace, {
    required JobErrorAnswer answer,
  }) {
    if (run.byJob[job] case final rec?) {
      rec.errors.add(error);
      run.told.add((rec, error, answer));
      // The filter names StopError, and only for a job that has accepted a
      // cancellation: the answer `onError` is told goes by that.
      if (run.cfg.answer &&
          !rec.hand &&
          (answer == JobErrorAnswer.answered ||
              answer == JobErrorAnswer.cancellation)) {
        final named = error is StopError && job.isCancelled;
        if (named != (answer == JobErrorAnswer.cancellation)) {
          run.note(
            'C20',
            '$rec: onError told ${answer.name} of $error '
                '(cancelled: ${job.isCancelled})',
          );
        }
      }
    }
    if (error is AssertionError || error is UnsupportedError) {
      run.note('C11', 'onError heard $error');
    }
  }
}

final class AnsweringObs extends Obs with JobAnswerer {
  AnsweringObs(super.run);

  @override
  void onUnanswered(Job<Object?> job, Object error, StackTrace stackTrace) {
    if (run.byJob[job] case final rec?) run.answers.add((rec, error));
  }
}
