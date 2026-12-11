// The random chains of tool/chains run here on a few thousand seeds, so the
// usual `dart test` sees that they build and that the first seeds pass.
// Their tiers run in the `invariants` job of the gate.
@TestOn('vm')
library;

import 'dart:async';

import 'package:test/test.dart';

import '../tool/chains/runner.dart';
import '../tool/chains/scenario.dart';

void main() {
  test('the first 2000 seeds pass', () {
    final r = runChains(seedBase: 0, count: 2000);
    expect(r.violations, isEmpty);
    expect(r.scenarios, 2000);
  });

  test('a run leaves nothing in the zone around it', () {
    // A controller made outside the fake zone schedules its microtasks in
    // the real one, and a loop of runs that never yields keeps every world
    // alive through them.
    final seed = [
      for (var i = 0; i < 100; i++) i,
    ].firstWhere((i) => generate(i).lanes);
    var scheduled = 0;
    runZoned(
      () => run(generate(seed)),
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) {
          scheduled++;
          parent.scheduleMicrotask(zone, f);
        },
      ),
    );
    expect(scheduled, 0);
  });

  test('a seed makes the same scenario every time', () {
    expect(generate(41).toString(), generate(41).toString());
  });
}
