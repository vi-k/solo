// The explorer of tool/explore runs here at its smallest bounds, so the
// usual `dart test` sees that it builds and walks the paths it walked when
// it was a prototype. Its tiers run in the `invariants` job of the gate.
@TestOn('vm')
library;

import 'package:async_job/async_job.dart';
import 'package:test/test.dart';

import '../tool/explore/config.dart';
import '../tool/explore/explorer.dart';

void main() {
  test('the smallest bound passes', () {
    final r = explore(Config.bound('S'), bound: 'S');
    expect(r.violations, isEmpty);
    expect(r.nondeterministic, isFalse);
    expect(r.paths, 62);
  });

  test('bound A walks the paths it walked on the prototype', () {
    final r = explore(Config.bound('A'), bound: 'A');
    expect(r.violations, isEmpty);
    expect(r.paths, 83946);
  });

  test('a bound with answer leaves the filter as it found it', () {
    final before = Job.isCancellationError;
    explore(Config.bound('ANF'), bound: 'ANF');
    expect(identical(Job.isCancellationError, before), isTrue);
  });

  test('a path replayed differently is nondeterminism, not a clean run', () {
    final r = explore(Config.bound('S')..testUnsteady = true, bound: 'S');
    expect(r.nondeterministic, isTrue);
  });
}
