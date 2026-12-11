// The scenario of a path: the shapes of the bodies, the events, and the run
// that plays them on the real core.

import 'dart:async';
import 'dart:math';

import 'package:async_job/engine.dart';

import 'config.dart';
import 'domain.dart';
import 'oracles.dart';
import 'path.dart';
import 'sched.dart';

final class GateError implements Exception {
  GateError(this.gate);
  final int gate;
  @override
  String toString() => 'GateError(g$gate)';
}

final class BodyError implements Exception {
  BodyError(this.job);
  final int job;
  @override
  String toString() => 'BodyError(j$job)';
}

final class WorkError implements Exception {
  WorkError(this.job);
  final int job;
  @override
  String toString() => 'WorkError(j$job)';
}

final class StopError implements Exception {
  StopError(this.gate);
  final int gate;
  @override
  String toString() => 'StopError(g$gate)';
}

final class RuleError implements Exception {
  RuleError(this.id, this.job);
  final int id;
  final int job;
  @override
  String toString() => 'RuleError#$id(j$job)';
}

typedef Errors = List<AsyncError?>;

/// An envelope whose `errors` reads [first] and [second] by turns: the core
/// walks one error more than once and promises to hold up when the walks
/// meet other failures, or the same ones in another order.
final class Shaky extends ParallelWaitError<List<Object?>, Errors> {
  Shaky(this.first, this.second) : super(const [null, null], first);
  final Errors first;
  final Errors second;
  int reads = 0;
  @override
  Errors get errors => (reads++).isEven ? first : second;
}

final class HandError implements Exception {
  HandError(this.job);
  final int job;
  @override
  String toString() => 'HandError(j$job)';
}

sealed class Step {}

final class Wait extends Step {
  @override
  String toString() => 'wait';
}

final class Hold extends Step {
  @override
  String toString() => 'hold';
}

final class Aband extends Step {
  @override
  String toString() => 'aband';
}

final class Shield extends Step {
  @override
  String toString() => 'shield';
}

final class Disc extends Step {
  @override
  String toString() => 'disc';
}

final class Loose extends Step {
  @override
  String toString() => 'loose';
}

final class Run extends Step {
  Run(this.shape);
  final Shape shape;
  @override
  String toString() => 'run$shape';
}

final class All extends Step {
  All(this.shapes);
  final List<Shape> shapes;
  @override
  String toString() => 'all(${shapes.join(' ')})';
}

final class Free extends Step {
  Free(this.shape);
  final Shape shape;
  @override
  String toString() => 'free$shape';
}

/// `join` with `onCancel`: the action hands over the future of a gate, or a
/// value at once.
final class CbJoin extends Step {
  CbJoin({required this.ready});
  final bool ready;
  @override
  String toString() => ready ? 'cbready' : 'cbjoin';
}

final class Shape {
  Shape(this.steps, this.throws, {this.timed = false});
  final List<Step> steps;
  final bool throws;
  final bool timed;
  @override
  String toString() {
    final words = [if (timed) 'timeout', ...steps, if (throws) 'throw'];
    return '[${[...words, if (!throws) 'value'].join(' ')}]';
  }
}

final class Rec {
  Rec(this.id, this.parent);
  final int id;
  final Rec? parent;
  late final XJob job;
  int finishes = 0;
  int finishOrder = -1;
  Outcome<Object?>? outcomeAtFinish;
  bool hand = false; // finished by hand at least once
  bool handFirst = false; // the first hand finish came on an unfinished job
  bool markBefore = false;
  Outcome<Object?>? handed;
  final errors = <Object>[];
  bool accepted = false;
  bool turnedAway = false; // its parent was over when it called run
  int shield = 0;
  final res = <Res>[];
  bool bodyReturned = false;
  Object? bodyFailure; // what the body threw, a cancellation aside
  FakeTimer? timer;
  Group? group; // the group this job is a branch of
  bool bodyEnded = false; // set before the body returns or throws
  bool cancelledLive = false; // cancel() came while the body ran
  int looseActive = 0; // sections the body did not await, running
  bool finishedClosed = false; // it finished after the rule closed
  int abandWaiting = 0; // `abandonable` calls the body or its work awaits
  bool ran = false; // its body started
  // How it answers a cancellation it accepts: 0 not at all, 1 a
  // `whenCancelled` listener, 2 an `onCancel` of its body that ends its
  // parent by hand.
  int cascade = 0;
  Rec? asking; // the child its `run` step is starting
  Cancelled? refusal; // the domain's own refusal it was turned away with
  Object? runThrew; // what the `run` that started it threw
  bool overAtAsk = false; // its parent ended by hand while asked about it
  bool markedAtFinish = false; // it had accepted a cancellation by its end
  @override
  String toString() => 'j$id';
}

final class Group {
  Group(this.id, this.owner, this.branches);
  final int id;
  final Rec owner;
  final List<Rec> branches;
  List<Object?>? values;
  Object? thrown;
  bool finishedAtThrow = true;
  final openAtThrow = <String>[];
  @override
  String toString() => 'group$id of $owner';
}

final class Gate {
  Gate(this.id, this.owner, this.kind);
  final int id;
  final Rec owner;
  final String kind;
  final c = Completer<Object?>();
  bool opened = false;
  bool taken = false; // the core called the action that waits for it
  // What it fails with: 0 an error of its own, 1 an envelope of two, 2 to 4
  // a `Shaky` envelope whose walks by turns swap the failures or repeat one,
  // the repeat on the even walks or on the odd ones.
  int err = 0;
  bool get quiet => kind == 'loose'; // its failure goes to nobody
  @override
  String toString() => 'g$id($kind of $owner)';
}

final class Res {
  Res(this.id, this.kind);
  final int id;
  final String kind; // hold, aband, disc, or work: taken by unattended work
  bool arrived = false;
  bool arrivedClosed = false; // it arrived after the rule closed
  // How many times it is disposed of in the end, as a finish by hand in the
  // middle of the unwinding leaves it; null when that finish says nothing.
  int? handExpect;
  int disposed = 0;
  // The call handed the value to its caller: the core has put its cleanup on
  // the stack.
  bool registered = false;
  // Registered when an engine finished the job by hand before the core began
  // to unwind its stack: `finish` unwinds nothing, so the core must not
  // dispose of it. An unwinding under way when `finish` comes goes on to the
  // end, as `doc/extending.md` says.
  bool keptByHand = false;
}

sealed class Event {}

final class Open extends Event {
  Open(this.gate, this.value);
  final Gate gate;
  final bool value;
  @override
  String toString() => 'open $gate ${value ? 'value' : 'error'}';
}

final class Cancel extends Event {
  Cancel(this.rec);
  final Rec rec;
  @override
  String toString() => 'cancel $rec';
}

final class Hand extends Event {
  Hand(this.rec, this.kind);
  final Rec rec;
  final String kind; // done, failed, cancelled
  @override
  String toString() => 'finish $rec by hand $kind';
}

final class CancelT extends Event {
  CancelT(this.rec);
  final Rec rec;
  @override
  String toString() => 'cancel $rec with a timeout reason made by hand';
}

final class CloseRule extends Event {
  @override
  String toString() => 'the rule closes';
}

final class Expire extends Event {
  Expire(this.timer);
  final FakeTimer timer;
  @override
  String toString() => '${timer.owner} runs out of time';
}

/// The runs made so far, for [Config.testUnsteady].
int unsteadyRuns = 0;

final class Violated implements Exception {
  Violated(this.message);
  final String message;
  @override
  String toString() => message;
}

final class Run1 {
  Run1(this.cfg, this.path, this.eventBound);
  final Config cfg;
  final Path path;
  final int eventBound;
  final sched = Sched();
  final recs = <Rec>[];
  final gates = <Gate>[];
  final groups = <Group>[];
  final byJob = Map<Job<Object?>, Rec>.identity();
  final log = <String>[];
  final violations = <String>[];
  // Errors of the scenario that reached the core: each must reach `onError`.
  final ours = <(Object, Rec)>[];
  late final Obs obs = cfg.answer ? AnsweringObs(this) : Obs(this);
  int clock = 0;
  int jobsMade = 1;
  late int eventsLeft = eventBound;
  late int disruptLeft = cfg.disrupt;
  late int preemptLeft = cfg.preempt;
  int resCount = 0;
  bool anyHand = false;
  bool anyWork = false;
  bool ruleClosed = false;
  int ruleErrors = 0;
  // Envelopes of errors, and the failures inside the shaky ones: those are
  // walked differently each time, and only the answer oracle speaks of them.
  final envelopes = Set<Object>.identity();
  final shaky = Set<Object>.identity();
  // What `onError` was told, and what `onUnanswered` was asked.
  final told = <(Rec, Object, JobErrorAnswer)>[];
  final answers = <(Rec, Object)>[];
  // The reasons of `TimeoutCancelReason` the scenario made by hand.
  final handMade = Set<Object>.identity();

  void violate(String label, String message) {
    violations.add('[$label] $message');
    throw Violated('[$label] $message');
  }

  // A violation found inside the core's own callbacks must not be swallowed
  // by its error routes: note it and carry on, the run stops afterwards.
  void note(String label, String message) =>
      violations.add('[$label] $message');

  Shape shape(int depth, {bool work = false}) {
    final timed = !work && cfg.timeout && path.choose(2) == 1;
    final n = path.choose((work ? cfg.workSteps ?? cfg.steps : cfg.steps) + 1);
    final steps = <Step>[];
    for (var i = 0; i < n; i++) {
      final room = depth < cfg.depth ? cfg.jobs - jobsMade : 0;
      final kinds = <String>[
        'wait',
        'hold',
        if (cfg.aband) 'aband',
        if (cfg.disc) 'disc',
        if (cfg.cancelcb) ...['cbjoin', 'cbready'],
        if (!work) ...[
          'shield',
          if (cfg.loose) 'loose',
          if (cfg.free) 'free',
          if (room > 0) 'run',
          if (cfg.all) 'all',
        ],
      ];
      switch (kinds[path.choose(kinds.length)]) {
        case 'wait':
          steps.add(Wait());
        case 'hold':
          steps.add(Hold());
        case 'aband':
          steps.add(Aband());
        case 'disc':
          steps.add(Disc());
        case 'cbjoin':
          steps.add(CbJoin(ready: false));
        case 'cbready':
          steps.add(CbJoin(ready: true));
        case 'loose':
          steps.add(Loose());
        case 'shield':
          steps.add(Shield());
        case 'free':
          steps.add(Free(shape(depth, work: true)));
        case 'run':
          jobsMade++;
          steps.add(Run(shape(depth + 1)));
        default:
          final k = path.choose(min(room, cfg.branches) + 1);
          jobsMade += k;
          steps.add(All([for (var b = 0; b < k; b++) shape(depth + 1)]));
      }
    }
    return Shape(steps, path.choose(2) == 1, timed: timed);
  }

  Rec newRec(Rec? parent, Shape s) {
    final rec = Rec(recs.length, parent);
    recs.add(rec);
    final job = XJob(
      (ctx) => body(rec, s, ctx),
      () => started(rec, s),
      () => rule(rec),
      refusal: cfg.refuse ? (ctx, core) => refusal(rec, ctx, core) : null,
      observer: obs,
      timeout: s.timed ? const Duration(seconds: 1) : null,
    );
    rec.job = job;
    byJob[job] = rec;
    job.whenCancelled((_) => rec.accepted = true);
    if (parent != null && cfg.handcascade) {
      rec.cascade = path.choose(3);
      if (rec.cascade == 1) job.whenCancelled((_) => cascadeHand(rec));
    }
    return rec;
  }

  // An engine that ends the parent by hand when the child accepts a
  // cancellation: from inside the cascade, when the parent's own
  // cancellation brought it.
  void cascadeHand(Rec rec) {
    final p = rec.parent!;
    if (p.job.isFinished) return;
    log.add('  $rec ends $p by hand');
    handFinish(p, 'done');
  }

  // The domain's answer to `childRefusal` for the child a `run` step starts:
  // the core's, a refusal of its own, or the core's after an engine ended the
  // job by hand while it answered. Any other ask gets the core's.
  Cancelled? refusal(Rec rec, XContext ctx, Cancelled? core) {
    final child = rec.asking;
    final own = ctx.own;
    if (own != null) {
      if (child != null) child.refusal ??= own;
      return own;
    }
    if (child == null || rec.job.isFinished || rec.job.marked) {
      return core;
    }
    switch (path.choose(3)) {
      case 1:
        final mine = ctx.own = Cancelled.by(
          reason: const ManualCancelReason(),
          stackTrace: StackTrace.current,
        );
        child.refusal = mine;
        log.add('  $rec refuses $child');
        return mine;
      case 2:
        log.add('  $rec ends by hand, asked about $child');
        child.overAtAsk = true;
        handFinish(rec, 'done');
        return core;
      default:
        return core;
    }
  }

  // The core arms the deadline right before `started`.
  void started(Rec rec, Shape s) {
    if (!s.timed) return;
    final t = sched.timers.isEmpty ? null : sched.timers.last;
    if (t == null || t.owner != null) {
      note('C0', '$rec has a deadline and no timer was armed for it');
      return;
    }
    t.owner = rec;
    rec.timer = t;
  }

  Gate newGate(Rec owner, String kind) {
    final g = Gate(gates.length, owner, kind);
    if (cfg.answer && !g.quiet) g.err = path.choose(5);
    gates.add(g);
    return g;
  }

  void rule(Rec rec) {
    if (!ruleClosed) return;
    final e = RuleError(ruleErrors++, rec.id);
    ours.add((e, rec));
    throw e;
  }

  // A call that hands a value to a body still running, or to work while the
  // body runs, has passed its checkpoint after the value came: a value that
  // came after the rule closed never gets there.
  void afterCall(Rec rec, bool closed, String what) {
    if (closed && !rec.bodyEnded && !rec.hand) {
      note(
        'C19',
        '$rec: $what handed over a value that came after the rule closed',
      );
    }
  }

  Object gateError(Gate g) {
    AsyncError a(Object e) => AsyncError(e, StackTrace.empty);
    final x = GateError(g.id);
    if (g.err == 0) {
      if (g.taken) ours.add((x, g.owner));
      return x;
    }
    final y = StopError(g.id);
    final Object envelope = switch (g.err) {
      1 => ParallelWaitError<List<Object?>, Errors>(
        const [null, null],
        [a(x), a(y)],
      ),
      2 => Shaky([a(x), a(y)], [a(y), a(x)]),
      // Walks that repeat a failure on one side and not on the other: the
      // matching of verdicts to failures by identity, one use each, is what
      // keeps a verdict from answering twice.
      3 => Shaky([a(y), a(x)], [a(x), a(x)]),
      _ => Shaky([a(x), a(x)], [a(y), a(x)]),
    };
    envelopes.add(envelope);
    if (g.taken) {
      if (g.err == 1) {
        ours
          ..add((x, g.owner))
          ..add((y, g.owner));
      } else {
        shaky
          ..add(x)
          ..add(y);
      }
    }
    return envelope;
  }

  // Inside a section `holdsOwnTimeout` says whether the held request is the
  // job's own deadline: not one with a `TimeoutCancelReason` made by hand.
  void checkHeldTimeout(Rec rec, String where) {
    final held = rec.job.held;
    final own =
        held != null &&
        held.reason is TimeoutCancelReason &&
        !handMade.contains(held.reason);
    if (rec.job.ownTimeoutHeld != own) {
      note(
        'C25',
        '$rec holds $held and holdsOwnTimeout says '
            '${rec.job.ownTimeoutHeld} ($where)',
      );
    }
  }

  void checkShield(Rec rec, String where) {
    if (cfg.timeout || cfg.handtimeout) checkHeldTimeout(rec, where);
    // A section the body walked away from may outlive its job, and a job
    // that ended Cancelled is cancelled for good.
    if (rec.shield > 0 &&
        !rec.hand &&
        !rec.job.isFinished &&
        rec.job.isCancelled) {
      note('C9', '$rec is marked cancelled inside uncancellable ($where)');
    }
  }

  void dispose(Res v) {
    v.disposed++;
    if (v.disposed > 1) note('C6', 'resource ${v.id} disposed twice');
  }

  Future<Res> Function() resource(Gate g, Res r) => () {
    g.taken = true;
    return g.c.future.then((_) {
      r
        ..arrived = true
        ..arrivedClosed = ruleClosed;
      return r;
    });
  };

  Future<Object?> body(Rec rec, Shape s, JobContext ctx) async {
    rec.ran = true;
    try {
      if (rec.cascade == 2) ctx.onCancel(() => cascadeHand(rec));
      await play(rec, s.steps, ctx, work: false);
      if (s.throws) {
        final e = BodyError(rec.id);
        ours.add((e, rec));
        throw e;
      }
    } on Object catch (e) {
      if (e is! Cancelled) rec.bodyFailure = e;
      rec.bodyEnded = true;
      rethrow;
    }
    rec
      ..bodyReturned = true
      ..bodyEnded = true;
    return 'v${rec.id}';
  }

  Future<void> play(
    Rec rec,
    List<Step> steps,
    JobContext ctx, {
    required bool work,
  }) async {
    for (final step in steps) {
      switch (step) {
        case Wait():
          final g = newGate(rec, 'wait');
          var closed = false;
          await ctx.join(() {
            g.taken = true;
            return g.c.future.then((v) {
              closed = ruleClosed;
              return v;
            });
          });
          afterCall(rec, closed, 'join');
        case Hold():
          final g = newGate(rec, 'hold');
          final r = Res(resCount++, work ? 'work' : 'hold');
          rec.res.add(r);
          await ctx.join<Res>(resource(g, r), dispose: dispose);
          r.registered = true;
          afterCall(rec, r.arrivedClosed, 'join');
        case Disc():
          final g = newGate(rec, 'disc');
          final r = Res(resCount++, 'disc');
          rec.res.add(r);
          await ctx.join<Res>(resource(g, r), discard: dispose);
          r.registered = true;
          afterCall(rec, r.arrivedClosed, 'join');
        case Aband():
          final g = newGate(rec, 'aband');
          final r = Res(resCount++, work ? 'work' : 'aband');
          rec.res.add(r);
          rec.abandWaiting++;
          try {
            await ctx.abandonable<Res>(resource(g, r), dispose: dispose);
          } finally {
            rec.abandWaiting--;
          }
          r.registered = true;
        case Shield():
          final g = newGate(rec, 'shield');
          await ctx.uncancellable(() async {
            g.taken = true;
            rec.shield++;
            checkShield(rec, 'enter');
            try {
              await g.c.future;
            } finally {
              checkShield(rec, 'leave');
              rec.shield--;
            }
          });
        case Loose():
          final g = newGate(rec, 'loose');
          rec.looseActive++;
          try {
            ctx
                .uncancellable(() async {
                  g.taken = true;
                  rec.shield++;
                  checkShield(rec, 'enter');
                  try {
                    await g.c.future;
                  } finally {
                    checkShield(rec, 'leave');
                    rec.shield--;
                  }
                })
                .whenComplete(() => rec.looseActive--)
                .ignore();
          } on Object {
            rec.looseActive--;
            rethrow;
          }
        case Run(:final shape):
          final child = newRec(rec, shape);
          if (rec.job.isFinished) child.turnedAway = true;
          rec.asking = child;
          try {
            await ctx.run(child.job);
          } on Object catch (e) {
            child.runThrew = e;
            rethrow;
          } finally {
            rec.asking = null;
          }
          afterCall(rec, child.finishedClosed, 'run');
        case All(:final shapes):
          final branches = [for (final s in shapes) newRec(rec, s)];
          final group = Group(groups.length, rec, branches);
          groups.add(group);
          for (final b in branches) {
            b.group = group;
            if (rec.job.isFinished) b.turnedAway = true;
          }
          // A group checks the rules once it has committed, and an empty one
          // commits at the call.
          final closedAtCall = ruleClosed;
          try {
            group.values = await ctx.runAll<Object?>([
              for (final b in branches) b.job,
            ]);
          } on Object catch (e) {
            group.thrown = e;
            atThrow(group);
            if (e is RuleError && branches.isEmpty && !closedAtCall) {
              note(
                'C19',
                '$group, empty, refused by a rule that closed after it',
              );
            }
            rethrow;
          }
          afterCall(rec, closedAtCall, 'runAll');
        case CbJoin(:final ready):
          await cbJoin(rec, ready, ctx as XContext);
        case Free(:final shape):
          anyWork = true;
          ctx.unattended(() async {
            await play(rec, shape.steps, ctx, work: true);
            if (shape.throws) {
              final e = WorkError(rec.id);
              ours.add((e, rec));
              throw e;
            }
          });
      }
    }
  }

  Future<void> cbJoin(Rec rec, bool ready, XContext ctx) async {
    final g = ready ? null : newGate(rec, 'cb');
    final w = CbWatch((w) {
      if (w.removes > 1) {
        note(
          'C21',
          '$rec: the remover of an onCancel of join was called '
              '${w.removes} times',
        );
      }
    });
    ctx.arm = w;
    final Future<Object?> f;
    try {
      f = ctx.join<Object?>(
        () {
          if (g == null) return 'r';
          g.taken = true;
          return g.c.future;
        },
        onCancel: () {
          w.heard++;
          if (w.removes > 0) w.heardAfterRemove = true;
        },
      );
    } finally {
      ctx.arm = null;
    }
    try {
      await f;
    } finally {
      cbChecks(rec, w);
    }
  }

  // `onCancel` of `join` hears a cancellation the job accepts while the call
  // waits, once, and nothing once the call is over; the remover of its
  // registration is called once.
  void cbChecks(Rec rec, CbWatch w) {
    if (!w.registered) return;
    if (w.removes == 0) {
      note('C21', '$rec: the remover of an onCancel of join was never called');
    }
    if (w.heard > 1) {
      note('C22', '$rec: onCancel of join heard ${w.heard} times');
    }
    if (w.heardAfterRemove) {
      note('C22', '$rec: onCancel of join heard after the call ended');
    }
    if (!rec.hand && w.markedAtRemove && w.heard == 0) {
      note(
        'C22',
        '$rec accepted a cancellation while join waited, and its onCancel '
            'never heard it',
      );
    }
    if (w.heard > 0 && !w.markedAtRemove) {
      note('C22', '$rec: onCancel of join heard a cancellation not accepted');
    }
  }

  // A job that has accepted a cancellation has told every `abandonable` call
  // of its body and of its work: none of them still waits once the
  // microtasks of an event are over. Accepted before it ended: an engine
  // that ends a job by hand with no cancellation accepted drops nothing, and
  // a body that throws a cancellation out after that marks the job too late
  // to tell anyone.
  void checkRaces() {
    for (final rec in recs) {
      final accepted = rec.job.isFinished ? rec.markedAtFinish : rec.job.marked;
      if (rec.abandWaiting > 0 && accepted) {
        note(
          'C23',
          '$rec is marked cancelled and an abandonable call of it still '
              'waits',
        );
      }
    }
  }

  Iterable<Rec> subtree(Rec top) => recs.where((r) {
    for (Rec? p = r; p != null; p = p.parent) {
      if (identical(p, top)) return true;
    }
    return false;
  });

  // "By the time the error arrives, everything the branches took is closed."
  void atThrow(Group group) {
    for (final b in group.branches) {
      if (!b.job.isFinished) group.finishedAtThrow = false;
      for (final r in subtree(b)) {
        for (final x in r.res) {
          if (x.kind != 'work' &&
              x.arrived &&
              x.disposed == 0 &&
              !x.keptByHand) {
            group.openAtThrow.add('resource ${x.id} of $r');
          }
        }
      }
    }
  }

  List<Event> enabled() {
    final ev = <Event>[];
    for (final g in gates) {
      if (!g.opened) {
        ev
          ..add(Open(g, true))
          ..add(Open(g, false));
      }
    }
    if (disruptLeft > 0) {
      for (final rec in recs) {
        if (rec.job.isFinished || rec.turnedAway) continue;
        ev.add(Cancel(rec));
        if (cfg.handtimeout) ev.add(CancelT(rec));
        if (cfg.hand) {
          ev
            ..add(Hand(rec, 'done'))
            ..add(Hand(rec, 'failed'))
            ..add(Hand(rec, 'cancelled'));
        }
      }
      for (final t in sched.timers) {
        if (t.active) ev.add(Expire(t));
      }
    }
    if (cfg.rule && !ruleClosed) ev.add(CloseRule());
    return ev;
  }

  void apply(Event e, {bool cut = false}) {
    log.add(cut ? '$e  <- between microtasks' : '$e');
    eventsLeft--;
    sched.zone.run(() {
      switch (e) {
        case Open(:final gate, :final value):
          gate.opened = true;
          if (value) {
            gate.c.complete('g${gate.id}');
          } else {
            gate.c.completeError(
              gate.quiet ? GateError(gate.id) : gateError(gate),
            );
          }
        case CloseRule():
          ruleClosed = true;
        case Cancel(:final rec):
          disruptLeft--;
          final job = rec.job;
          // A section the body did not wait for holds the request, and it
          // lands nowhere once the job is over.
          if (!rec.bodyEnded &&
              !job.isFinished &&
              !rec.hand &&
              rec.looseActive == 0) {
            rec.cancelledLive = true;
          }
          job.cancel().then((_) {
            if (!job.isFinished) {
              note('C8', 'cancel() of $rec returned unfinished');
            }
          });
        case Hand(:final rec, :final kind):
          disruptLeft--;
          handFinish(rec, kind);
        case CancelT(:final rec):
          disruptLeft--;
          if (!rec.bodyEnded &&
              !rec.job.isFinished &&
              !rec.hand &&
              rec.looseActive == 0) {
            rec.cancelledLive = true;
          }
          // A fresh reason: the core tells its own deadline by identity.
          // ignore: prefer_const_constructors
          final reason = TimeoutCancelReason(const Duration(seconds: 1));
          handMade.add(reason);
          rec.job.cancelBy(
            Cancelled.by(reason: reason, stackTrace: StackTrace.current),
          );
        case Expire(:final timer):
          disruptLeft--;
          final owner = timer.owner!;
          timer
            ..active = false
            ..fired = true
            // A deadline held by a section the body did not wait for is
            // lifted with the body and the children, and lands nowhere.
            ..firedLive =
                !owner.job.isFinished && !owner.hand && owner.looseActive == 0;
          timer.f();
      }
    });
  }

  // An engine ends the job by hand: an event of the path, or the answer of
  // the domain to one.
  void handFinish(Rec rec, String kind) {
    anyHand = true;
    final job = rec.job;
    final outcome = handOutcome(rec, kind);
    if (!rec.hand && !job.isFinished) {
      rec
        ..handFirst = true
        ..markBefore = job.isCancelled
        ..handed = outcome;
      final unwinding = rec.res.any((r) => r.disposed > 0);
      final g = rec.group;
      // A branch whose group has not decided stands between its two
      // passes: the second one, of `discard`, never comes. Any other
      // unwinding goes on and decides by what the body did.
      final between = g != null && g.values == null && g.thrown == null;
      for (final r in rec.res) {
        r.keptByHand = r.registered && !unwinding;
        if (unwinding && r.kind == 'disc' && r.registered && r.disposed == 0) {
          r.handExpect = between || rec.bodyReturned ? 0 : 1;
        }
      }
    }
    rec.hand = true;
    try {
      job.drop(outcome);
    } on Object catch (error) {
      note('C0', 'finish of $rec threw $error');
    }
  }

  Outcome<Object?> handOutcome(Rec rec, String kind) => switch (kind) {
    'done' => Done<Object?>('hand${rec.id}'),
    'failed' => Failed(HandError(rec.id), StackTrace.current),
    // A fresh instance: the core tells cancellations apart by identity.
    _ => Cancelled.by(
      reason: const ManualCancelReason(),
      stackTrace: StackTrace.current,
    ),
  };

  void flush() {
    while (sched.queue.isNotEmpty) {
      if (preemptLeft > 0 && eventsLeft > 0) {
        final ev = enabled();
        final c = path.choose(ev.length + 1);
        if (c > 0) {
          preemptLeft--;
          apply(ev[c - 1], cut: true);
        }
      }
      sched.step();
      if (sched.ran > 200000) violate('C0', 'livelock: 200000 microtasks');
    }
  }

  void stopIfNoted() {
    if (violations.isNotEmpty) throw Violated(violations.first);
  }

  void run() {
    if (cfg.testUnsteady) path.choose(2 + unsteadyRuns++ % 2);
    final root = shape(0);
    log.add('root $root');
    // Made inside the zone of the run: a job schedules its microtasks in the
    // zone it was created in, and one made outside would send them to the
    // real event loop, where nothing runs them while the path plays out.
    sched.zone.run(() {
      final rec = newRec(null, root);
      rec.job.done.then((_) {});
      rec.job.launch();
    });
    flush();
    stopIfNoted();
    while (eventsLeft > 0) {
      final ev = enabled();
      if (ev.isEmpty) break;
      apply(ev[path.choose(ev.length)]);
      flush();
      checkRaces();
      stopIfNoted();
    }
    for (var i = 0; i < gates.length; i++) {
      final g = gates[i];
      if (g.opened) continue;
      sched.zone.run(() {
        g.opened = true;
        g.c.complete('g${g.id}');
      });
      flush();
      stopIfNoted();
    }
    endChecks();
    stopIfNoted();
  }

  String summary() => [
    for (final rec in recs) '$rec ${rec.job.outcome}',
    for (final g in groups) '$g ${g.values ?? g.thrown}',
    'zone ${sched.zoneErrors}',
    if (cfg.answer) ...[
      'told ${[for (final t in told) '${t.$1} ${t.$2} ${t.$3.name}']}',
      'answers ${[for (final a in answers) '${a.$1} ${a.$2}']}',
    ],
  ].join('; ');
}
