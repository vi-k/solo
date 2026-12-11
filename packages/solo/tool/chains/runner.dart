// Runs scenarios of the chains seed by seed, cuts a failing one down to the
// events that still break it, and prints it with its journal.

import 'dart:async';

import 'package:fake_async/fake_async.dart';

import 'oracles.dart';
import 'scenario.dart';
import 'world.dart';

/// A violation the chains found: its oracle, its seed and what it says.
final class ChainViolation {
  ChainViolation(this.label, this.seed, this.text);
  final String label;
  final int seed;
  final String text;
}

/// What a run of the chains found.
final class ChainsResult {
  ChainsResult(this.scenarios, this.violations);
  final int scenarios;
  final List<ChainViolation> violations;
}

/// Runs [s] and returns the world it leaves.
World run(Scenario s) {
  late final World w;
  fakeAsync((async) {
    // Inside the fake zone: a controller schedules microtasks of its own,
    // and in the real zone of a loop that never yields they would keep
    // every world of the run alive.
    w = World(lanes: s.lanes)..clock = () => async.elapsed;
    runZonedGuarded(
      () {
        for (final e in s.events) {
          w.apply(e, s);
          async.elapse(e is Tick ? const Duration(seconds: 1) : Duration.zero);
          w.checkBetweenEvents(e is External);
        }
        w.event = 'drain';
        void settle() {
          for (var open = true; open;) {
            open = false;
            if (w.gates.any((g) => !g.closed)) {
              open = true;
              w.apply(Resolve(0, ok: true), s);
              async.elapse(Duration.zero);
              w.checkBetweenEvents(false);
            }
          }
        }

        settle();
        if (!w.ctl.isClosed) {
          w.apply(Close(drain: false), s);
          async.elapse(Duration.zero);
        }
        settle();
        async.flushTimers();
        for (final t in w.jobs) {
          if (!t.job.isFinished) w.violate('S5', '${t.name} never ended');
          // A value that arrived after its call was walked away from is
          // released on arrival, once.
          for (final id in t.arrived) {
            if (t.disposed[id] != 1) {
              w.violate(
                'S5',
                'g$id of ${t.name} disposed ${t.disposed[id] ?? 0} times',
              );
            }
          }
        }
        if (!w.closeReturned) w.violate('S9', 'close never returned');
        w.checkUnanswered();
      },
      (error, stack) {
        // [S8] The zone hears only the error of a gate whose call the body
        // walked away from: every failure of a job is answered in
        // `onUnanswered`, and a cancellation never comes.
        if (w.gateErrors.contains(error)) {
          w.log('zone: $error');
        } else {
          w.violate('S8', 'zone: $error');
        }
      },
    );
  });
  return w;
}

/// Drops events one at a time while the scenario still breaks the oracle
/// [label]. Another oracle's violation does not count: the cut would drift
/// to it and report a seed under an oracle it did not first break.
Scenario shrink(Scenario s, String label) {
  var events = s.events;
  for (var changed = true; changed;) {
    changed = false;
    for (var i = 0; i < events.length; i++) {
      final fewer = [...events]..removeAt(i);
      final w = run(Scenario(s.specs, fewer, lanes: s.lanes));
      if (w.violations.any((v) => _labelOf(v) == label)) {
        events = fewer;
        changed = true;
        break;
      }
    }
  }
  return Scenario(s.specs, events, lanes: s.lanes);
}

final _label = RegExp(r'^\[(S\d+)\] ');

String _labelOf(String violation) =>
    _label.firstMatch(violation)?.group(1) ?? 'S0';

/// Runs the scenarios of [count] seeds from [seedBase], then those of
/// [extraSeeds], or as many from [seedBase] as [budget] allows when it is
/// given. A violation is cut down and told to [out].
ChainsResult runChains({
  required int seedBase,
  required int count,
  Iterable<int> extraSeeds = const [],
  Duration? budget,
  bool stopFirst = false,
  void Function(String line)? out,
}) {
  final violations = <ChainViolation>[];
  final watch = Stopwatch()..start();
  var scenarios = 0;
  Iterable<int> seeds() sync* {
    if (budget == null) {
      for (var i = 0; i < count; i++) {
        yield seedBase + i;
      }
    } else {
      for (var seed = seedBase; watch.elapsed < budget; seed++) {
        yield seed;
      }
    }
    yield* extraSeeds;
  }

  for (final seed in seeds()) {
    final s = generate(seed);
    scenarios++;
    final world = run(s);
    if (world.violations.isEmpty) continue;
    // The oracle the seed broke first, on the whole scenario.
    final label = _labelOf(world.violations.first);
    final small = shrink(s, label);
    final w = run(small);
    final first = w.violations.firstWhere(
      (v) => _labelOf(v) == label,
      orElse: () => world.violations.first,
    );
    final text = first.replaceFirst(_label, '');
    violations.add(ChainViolation(label, seed, text));
    if (out != null) {
      out('VIOLATION [$label] seed $seed: $text');
      for (final line in '$small'.split('\n')) {
        out('  $line');
      }
      out('  journal:');
      for (final line in w.journal) {
        out('    $line');
      }
    }
    if (stopFirst) break;
  }
  return ChainsResult(scenarios, violations);
}
