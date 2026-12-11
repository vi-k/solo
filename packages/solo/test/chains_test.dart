// The random chains of tool/chains run here on a few thousand seeds, so the
// usual `dart test` sees that they build and that the first seeds pass.
// Their tiers run in the `invariants` job of the gate.
@TestOn('vm')
library;

import 'package:test/test.dart';

import '../tool/chains/runner.dart';
import '../tool/chains/scenario.dart';

void main() {
  test('the first 2000 seeds pass', () {
    final r = runChains(seedBase: 0, count: 2000);
    expect(r.violations, isEmpty);
    expect(r.scenarios, 2000);
  });

  test('a seed makes the same scenario every time', () {
    expect(generate(41).toString(), generate(41).toString());
  });
}
