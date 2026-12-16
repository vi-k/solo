// A scenario of the chains: the jobs a run may enqueue, each with its
// parameters and its body, and the chain of events it plays. Made from a seed,
// the same one every time.

import 'dart:math';

import 'package:solo/solo.dart';

sealed class Step {}

/// `await ctx.join(gate)`.
final class Wait extends Step {
  @override
  String toString() => 'wait';
}

/// `await ctx.join(gate, dispose: ...)`: a resource.
final class Hold extends Step {
  @override
  String toString() => 'hold';
}

/// `await ctx.uncancellable(() => gate)`.
final class Shield extends Step {
  @override
  String toString() => 'shield';
}

/// `ctx.state`: a read, and a checkpoint of the rules.
final class Read extends Step {
  @override
  String toString() => 'read';
}

/// `await ctx.abandonable(gate, dispose: ...)`: a resource the body may walk
/// away from.
final class Aband extends Step {
  @override
  String toString() => 'aband';
}

/// `ctx.emit(value)`.
final class Emit extends Step {
  Emit(this.value);
  final int value;
  @override
  String toString() => 'emit($value)';
}

/// `await ctx.run(ctx.child(...))`; the child's own cancellation is caught.
final class Child extends Step {
  Child(this.script);
  final Script script;
  @override
  String toString() => 'run($script)';
}

/// `ctx.start(ctx.child(...))` of a child that waits on a gate, not waited
/// for: the body ends while the job waits for the child. At the root only.
final class Spawn extends Step {
  @override
  String toString() => 'spawn(wait)';
}

final class Script {
  Script(this.steps, {required this.fails});
  final List<Step> steps;
  final bool fails;
  @override
  String toString() => [...steps, if (fails) 'throw' else 'return'].join(', ');
}

/// A root job: its parameters and its body.
final class Spec {
  Spec({
    required this.key,
    required this.policy,
    required this.cancellable,
    required this.startBan,
    required this.keepBan,
    required this.ifFailed,
    required this.ifCancelled,
    required this.script,
    this.dest = 0,
    this.timeout,
  });
  final String? key;
  final Policy policy;
  final bool cancellable;

  /// `canStart: (s) => s != startBan`.
  final int? startBan;

  /// `keepWhile: (s) => s != keepBan`.
  final int? keepBan;
  final int? ifFailed;
  final int? ifCancelled;
  final Script script;

  /// Where a `SoloLanes` queues it: 0 the lane, 1 the pool.
  final int dest;

  /// Its deadline in seconds of the scenario's clock.
  final int? timeout;

  @override
  String toString() => [
    ['lane', 'pool'][dest],
    'key: $key',
    policy.name,
    if (!cancellable) 'cancellable: false',
    if (startBan != null) 'canStart != $startBan',
    if (keepBan != null) 'keepWhile != $keepBan',
    if (ifFailed != null) 'ifFailed $ifFailed',
    if (ifCancelled != null) 'ifCancelled $ifCancelled',
    if (timeout != null) 'timeout ${timeout}s',
    '{$script}',
  ].join(', ');
}

sealed class Event {}

final class Enqueue extends Event {
  Enqueue(this.spec);
  final int spec;
  @override
  String toString() => 'enqueue(s$spec)';
}

final class Resolve extends Event {
  Resolve(this.pick, {required this.ok});
  final int pick;
  final bool ok;
  @override
  String toString() => 'resolve(#$pick, ${ok ? 'value' : 'error'})';
}

final class CancelJob extends Event {
  CancelJob(this.pick);
  final int pick;
  @override
  String toString() => 'cancel(#$pick)';
}

final class CancelAll extends Event {
  CancelAll({required this.force});
  final bool force;
  @override
  String toString() => 'cancelAll(force: $force)';
}

final class Clear extends Event {
  Clear({required this.force, this.dest = 0});
  final bool force;

  /// The queue it clears in a `SoloLanes`: 0 the lane, 1 the pool.
  final int dest;
  @override
  String toString() => 'clear(force: $force, ${['lane', 'pool'][dest]})';
}

/// One second of the scenario's clock goes by.
final class Tick extends Event {
  @override
  String toString() => 'tick';
}

final class External extends Event {
  External(this.value);
  final int value;
  @override
  String toString() => 'externalSetState($value)';
}

final class Close extends Event {
  Close({required this.drain});
  final bool drain;
  @override
  String toString() => 'close(${drain ? 'drain' : 'cancel'})';
}

/// Enqueues a job that has already been enqueued.
final class Requeue extends Event {
  Requeue(this.pick);
  final int pick;
  @override
  String toString() => 'requeue(#$pick)';
}

/// Calls `emit` through the context of a job that has ended.
final class Leak extends Event {
  Leak(this.pick);
  final int pick;
  @override
  String toString() => 'leak(#$pick)';
}

final class Scenario {
  Scenario(this.specs, this.events, {this.lanes = false});
  final List<Spec> specs;
  final List<Event> events;

  /// A `SoloLanes` with a lane and a pool of two seats, not a `Solo`.
  final bool lanes;

  @override
  String toString() => [
    if (lanes) 'SoloLanes: lane l, pool p of 2' else 'Solo',
    for (final (i, spec) in specs.indexed) 's$i: $spec',
    'events: ${events.join(', ')}',
  ].join('\n');
}

Script _script(Random r, int depth) => Script([
  for (var i = 0, n = 1 + r.nextInt(3); i < n; i++)
    if (depth < 1 && r.nextDouble() < 0.2)
      Child(_script(r, depth + 1))
    else if (depth < 1 && r.nextDouble() < 0.15)
      Spawn()
    else if (r.nextDouble() < 0.25)
      Emit(r.nextInt(3))
    else
      [Wait(), Hold(), Shield(), Read(), Aband()][r.nextInt(5)],
], fails: r.nextDouble() < 0.15);

int? _maybe(Random r, double p) => r.nextDouble() < p ? r.nextInt(3) : null;

Spec _spec(Random r, {required bool lanes}) {
  final key = r.nextDouble() < 0.8 ? ['a', 'b'][r.nextInt(2)] : null;
  final cancellable = r.nextDouble() < 0.8;
  return Spec(
    key: key,
    policy: key == null ? Policy.sequential : Policy.values[r.nextInt(4)],
    cancellable: cancellable,
    dest: lanes ? r.nextInt(2) : 0,
    // `solo` turns down a deadline on a job that refuses cancellations.
    timeout: cancellable && r.nextDouble() < 0.25 ? 1 + r.nextInt(3) : null,
    startBan: _maybe(r, 0.25),
    keepBan: _maybe(r, 0.25),
    ifFailed: _maybe(r, 0.2),
    ifCancelled: _maybe(r, 0.2),
    script: _script(r, 0),
  );
}

/// The scenario of [seed].
Scenario generate(int seed) {
  final r = Random(seed);
  final lanes = r.nextBool();
  final specs = [for (var i = 0; i < 4; i++) _spec(r, lanes: lanes)];
  return Scenario(lanes: lanes, specs, [
    for (var i = 0, n = 4 + r.nextInt(12); i < n; i++)
      switch (r.nextDouble()) {
        < 0.30 => Enqueue(r.nextInt(specs.length)),
        < 0.60 => Resolve(r.nextInt(6), ok: r.nextDouble() < 0.85),
        < 0.70 => CancelJob(r.nextInt(6)),
        < 0.74 => CancelAll(force: r.nextBool()),
        < 0.78 => Clear(force: r.nextBool(), dest: lanes ? r.nextInt(2) : 0),
        < 0.84 => External(r.nextInt(3)),
        < 0.90 => Tick(),
        < 0.95 => Close(drain: r.nextBool()),
        < 0.97 => Requeue(r.nextInt(6)),
        _ => Leak(r.nextInt(6)),
      },
  ]);
}
