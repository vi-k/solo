// The world of a run of the chains: the controller, the jobs it was given
// and the gates their bodies wait on, and the events of a scenario played on
// them. The oracles of the calls live where the call is made; those of the
// hooks and of the state between events, in oracles.dart.

import 'dart:async';

import 'package:solo/solo.dart';

import 'oracles.dart';
import 'scenario.dart';

final class Gate {
  Gate(this.id, this.owner, {required this.resource});
  final int id;
  final Tracked owner;
  final bool resource;
  final completer = Completer<int>();
  bool closed = false;
}

final class Tracked {
  Tracked(this.name, this.spec, this.parent);
  final String name;

  /// Null for a child.
  final Spec? spec;
  final Tracked? parent;
  late final Job<int> job;
  SoloContext<int, int>? ctx;
  final children = <Tracked>[];
  int finishes = 0;
  bool started = false;
  bool bodyEnded = false;

  /// Whether the controller held it: queued, or handed back by a policy.
  bool held = false;
  CancelReason? markReason;
  String? markedDuring;
  int inSection = 0;
  final arrived = <int>{};
  final disposed = <int, int>{};
  final heard = <Object>[];

  /// Its body started.
  bool ran = false;

  /// The states it wrote with `ifFailed` or `ifCancelled`: a write of its own
  /// once its body was over, or before it began.
  final corrections = <int>[];

  /// It lost the right to correct the state: its rules turned down a state
  /// it did not write, or gave it up.
  bool revoked = false;

  bool get isRoot => parent == null;
}

final class Ctl extends Solo<int> {
  Ctl(this.w) : super(0);
  final World w;

  SoloJob<int> make(Tracked t) {
    final s = t.spec!;
    return job<int, int>(
      w.body(s.script, t),
      key: s.key,
      cancellable: s.cancellable,
      canStart: s.startBan == null ? null : (st) => st != s.startBan,
      keepWhile: s.keepBan == null ? null : (st) => st != s.keepBan,
      ifFailed: s.ifFailed == null ? null : (st, e, _) => s.ifFailed!,
      ifCancelled: s.ifCancelled == null ? null : (st, c) => s.ifCancelled!,
      describe: () => t.name,
    );
  }

  SoloJob<int> put(SoloJob<int> job, Policy policy) =>
      enqueueJob(job, policy: policy);

  SoloQueue get q => queue;
  SoloJob<Object?>? get cur => current;
  void setExternal(int v) => externalSetState(v);

  @override
  void onStart(Job<Object?> job) => w.started(job);

  @override
  void onFinish(Job<Object?> job) => w.finished(job);

  @override
  void onError(
    Job<Object?> job,
    Object error,
    StackTrace stackTrace, {
    required JobErrorAnswer answer,
  }) => w.byJob[job]?.heard.add(error);

  @override
  void onUnanswered(Job<Object?> job, Object error, StackTrace stackTrace) {}

  @override
  void onChange(SoloTransition<int> transition) => w.changed(transition);
}

final class World {
  World() {
    ctl = Ctl(this);
  }
  late final Ctl ctl;
  final jobs = <Tracked>[];
  final byJob = Map<Job<Object?>, Tracked>.identity();
  final gates = <Gate>[];
  final journal = <String>[];
  final violations = <String>[];
  String event = 'start';
  Set<Tracked>? queuedAtClose;
  bool? closeDrains;
  bool closeReturned = false;

  void log(String line) => journal.add(line);
  void violate(String label, String what) {
    violations.add('[$label] $what');
    log('!! [$label] $what');
  }

  Tracked track(String name, Spec? spec, Tracked? parent) {
    final t = Tracked(name, spec, parent);
    jobs.add(t);
    parent?.children.add(t);
    return t;
  }

  void watch(Tracked t) {
    byJob[t.job] = t;
    t.job.whenCancelled((c) {
      t.markReason = c.reason;
      if (c.reason is RulesCancelReason) t.revoked = true;
      t.markedDuring = event;
      log('${t.name} accepts ${c.reason.name}');
    });
  }

  Gate open(Tracked owner, {bool resource = false}) {
    final g = Gate(gates.length, owner, resource: resource);
    gates.add(g);
    log('${owner.name} waits on g${g.id}${resource ? ' (resource)' : ''}');
    return g;
  }

  Future<int> Function(SoloContext<int, int>) body(Script s, Tracked me) =>
      (ctx) async {
        me
          ..ctx = ctx
          ..ran = true;
        try {
          var k = 0;
          for (final step in s.steps) {
            switch (step) {
              case Wait():
                await ctx.join(() => open(me).completer.future);
              case Hold():
                final g = open(me, resource: true);
                await ctx.join(
                  () => g.completer.future,
                  dispose: (_) {
                    me.disposed[g.id] = (me.disposed[g.id] ?? 0) + 1;
                    log('${me.name} disposes g${g.id}');
                  },
                );
              case Shield():
                await ctx.uncancellable(() async {
                  me.inSection++;
                  try {
                    return await open(me).completer.future;
                  } finally {
                    me.inSection--;
                  }
                });
              case Emit(:final value):
                ctx.emit(value);
                log('${me.name} emits $value');
              case Child(:final script):
                final t = track('${me.name}.${k++}', null, me);
                t.job = ctx.child<int>(body(script, t), describe: () => t.name);
                watch(t);
                try {
                  await ctx.run(t.job as SoloJob<int>);
                } on Cancelled {
                  // The child's own cancellation; a cancellation of this job
                  // is what the next member throws.
                  ctx.check();
                }
            }
          }
          if (s.fails) throw StateError('${me.name} failed');
          return 1;
        } finally {
          me.bodyEnded = true;
        }
      };

  // ------------------------------------------------------------ the hooks

  void started(Job<Object?> job) {
    final t = byJob[job];
    if (t == null) return;
    t.started = true;
    log('${t.name} starts');
    startedChecks(t);
  }

  void finished(Job<Object?> job) {
    final t = byJob[job];
    if (t == null) return;
    t.finishes++;
    log('${t.name} ends ${job.outcome}');
    finishedChecks(t);
  }

  void changed(SoloTransition<int> transition) {
    final by = transition.job == null ? null : byJob[transition.job!];
    if (by != null && by.isRoot && (by.bodyEnded || !by.ran)) {
      by.corrections.add(transition.current);
    }
    // A state another job or the outside wrote that the rules of a running
    // job turn down takes away its right to correct the state.
    for (final t in jobs) {
      if (t.isRoot &&
          !identical(t, by) &&
          t.started &&
          !t.job.isFinished &&
          t.spec!.keepBan == transition.current) {
        t.revoked = true;
      }
    }
  }

  // ----------------------------------------------------------- the events

  List<Tracked> get live => [
    for (final t in jobs)
      if (!t.job.isFinished) t,
  ];

  void apply(Event e, Scenario s) {
    event = '$e';
    log('> $e');
    switch (e) {
      case Enqueue(spec: final i):
        final spec = s.specs[i];
        final t = track('j${jobs.length}', spec, null);
        t.job = ctl.make(t);
        watch(t);
        final closed = ctl.isClosed;
        final back = ctl.put(t.job as SoloJob<int>, spec.policy);
        final handedBack = !identical(back, t.job);
        t.held = !handedBack && !t.job.isFinished;
        if (closed && !handedBack) {
          if (!_closedOut(t.job.outcome)) {
            violate(
              'S9',
              '${t.name} enqueued after close ended ${t.job.outcome}',
            );
          }
        }
      case Resolve(:final pick, :final ok):
        final open = [
          for (final g in gates)
            if (!g.closed) g,
        ];
        if (open.isEmpty) return;
        final g = open[pick % open.length]..closed = true;
        log('  g${g.id} ${ok ? 'gives a value' : 'breaks'}');
        if (ok) {
          if (g.resource) g.owner.arrived.add(g.id);
          g.completer.complete(g.id);
        } else {
          g.completer.completeError(Exception('g${g.id} broke'));
        }
      case CancelJob(:final pick):
        if (jobs.isEmpty) return;
        final t = jobs[pick % jobs.length];
        log('  cancel ${t.name}');
        t.job.cancel().then((_) {
          if (!t.job.isFinished) {
            violate('S10', 'cancel() of ${t.name} returned early');
          }
        });
      case CancelAll(:final force):
        final then = [...jobs];
        ctl.cancelAll(force: force).then((_) {
          for (final t in then) {
            if (t.isRoot &&
                t.held &&
                t.started &&
                !t.job.isFinished &&
                t.spec!.cancellable &&
                t.markReason == null &&
                t.inSection == 0 &&
                !t.bodyEnded) {
              violate('S10', 'cancelAll returned while ${t.name} runs on');
            }
          }
        });
      case Clear(:final force):
        ctl.q.clear(force: force);
      case External(:final value):
        // Invariant 8: the state of a controller that has closed is final.
        final over = ctl.isFinished;
        try {
          ctl.setExternal(value);
          if (over) {
            violate('S12', 'externalSetState went through after closing');
          }
          // ignore: avoid_catching_errors, the refusal the oracle checks for
        } on StateError {
          if (!over) violate('S12', 'externalSetState refused before the end');
        }
      case Close(:final drain):
        // A second close changes nothing, except a cancel after a drain:
        // the drain gives way, and the close goes on as a cancel.
        final again = ctl.isClosed;
        final givesWay =
            again && !drain && (closeDrains ?? false) && !ctl.isFinished;
        if (!again || givesWay) {
          queuedAtClose = {for (final o in ctl.q.jobs) byJob[o]!};
          closeDrains = drain;
        }
        ctl
            .close(mode: drain ? SoloCloseMode.drain : SoloCloseMode.cancel)
            .then((_) {
              closeReturned = true;
              for (final t in jobs) {
                if (!t.job.isFinished) {
                  violate('S9', 'close returned while ${t.name} has not ended');
                }
              }
              if (ctl.q.isNotEmpty) {
                violate('S9', 'close returned, queue not empty');
              }
              if (!ctl.isFinished) {
                violate('S9', 'close returned, not finished');
              }
            });
        if (!drain && (!again || givesWay)) {
          for (final t in queuedAtClose!) {
            if (!_closedOut(t.job.outcome)) {
              violate(
                'S9',
                '${t.name}, queued at close, ended ${t.job.outcome}',
              );
            }
          }
        }
      case Requeue(:final pick):
        final roots = [
          for (final t in jobs)
            if (t.isRoot) t,
        ];
        if (roots.isEmpty) return;
        final t = roots[pick % roots.length];
        final queued = [...ctl.q.jobs];
        final outcome = t.job.outcome;
        try {
          ctl.put(t.job as SoloJob<int>, t.spec!.policy);
          violate('S11', '${t.name} was enqueued twice');
          // ignore: avoid_catching_errors, the refusal the oracle checks for
        } on StateError {
          // A job is enqueued once.
        }
        final now = [...ctl.q.jobs];
        if (now.length != queued.length ||
            [
              for (var i = 0; i < now.length; i++) identical(now[i], queued[i]),
            ].contains(false)) {
          violate('S11', 'enqueuing ${t.name} again changed the queue');
        }
        if (!identical(t.job.outcome, outcome)) {
          violate('S11', 'enqueuing ${t.name} again ended it ${t.job.outcome}');
        }
      case Leak(:final pick):
        final ended = [
          for (final t in jobs)
            if (t.job.isFinished && t.ctx != null) t,
        ];
        if (ended.isEmpty) return;
        final t = ended[pick % ended.length];
        final before = ctl.currentState;
        try {
          t.ctx!.emit(7);
          violate('S6', 'emit from the ended ${t.name} went through');
          // ignore: avoid_catching_errors, the refusal the oracle checks for
        } on StateError {
          // Invariant 8.
        }
        if (ctl.currentState != before) {
          violate('S6', 'emit from the ended ${t.name} changed the state');
        }
    }
  }
}

bool _closedOut(Outcome<Object?>? o) =>
    o is Cancelled && o.reason is ClosedCancelReason;
