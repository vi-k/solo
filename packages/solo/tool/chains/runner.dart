// Runs scenarios of the chains seed by seed, cuts a failing one down to the
// events that still break it, and prints it with its journal.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:solo/solo.dart';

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
  final w = World(lanes: s.lanes);
  fakeAsync((async) {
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
      },
      (error, stack) {
        // [S8] Only the errors of the bodies and the gates, and
        // cancellations, reach the zone.
        final text = '$error';
        if (error is Cancelled ||
            text.contains(' failed') ||
            text.contains(' broke')) {
          w.log('zone: $error');
        } else {
          w.violate('S8', 'zone: $error');
        }
      },
    );
  });
  return w;
}

/// Drops events one at a time while the scenario still violates something.
Scenario shrink(Scenario s) {
  var events = s.events;
  for (var changed = true; changed;) {
    changed = false;
    for (var i = 0; i < events.length; i++) {
      final fewer = [...events]..removeAt(i);
      if (run(Scenario(s.specs, fewer, lanes: s.lanes)).violations.isNotEmpty) {
        events = fewer;
        changed = true;
        break;
      }
    }
  }
  return Scenario(s.specs, events, lanes: s.lanes);
}

final _label = RegExp(r'^\[(S\d+)\] ');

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
    final small = shrink(s);
    final w = run(small);
    final first = w.violations.isEmpty
        ? world.violations.first
        : w.violations.first;
    final label = _label.firstMatch(first)?.group(1) ?? 'S0';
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
