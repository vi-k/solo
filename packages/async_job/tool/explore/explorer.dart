// Exhaustive exploration of event orders on the real core, bounded.
//
// Every choice -- the shape of the bodies, which event comes next, whether an
// event cuts in between two microtasks -- goes through `Path.choose`. A path
// is the list of choices; the explorer replays each path from scratch (Dart
// has no snapshots) and walks them all in depth-first order, the way CHESS and
// Coyote do. The microtasks and timers of the run go to a zone of its own and
// run one at a time, in the FIFO order Dart keeps; a deadline's timer runs
// only when the path chooses the event that makes it run out.

import 'dart:async';

import 'package:async_job/engine.dart';

import 'config.dart';
import 'path.dart';
import 'scenario.dart';
import 'sched.dart';

/// A violation an oracle reported on a path.
final class Violation {
  Violation(this.label, this.events, this.path, this.text);

  /// The oracle, as `C4`.
  final String label;

  /// The bound of events the path was walked at.
  final int events;

  /// The choices of the path.
  final List<int> path;

  /// What the oracle said, without its label.
  final String text;

  static final _tagged = RegExp(r'^\[(C\d+)\] (.*)$', dotAll: true);

  /// A violation from a message of the run, `[C4] what went wrong`.
  factory Violation.of(String message, int events, List<int> path) {
    final m = _tagged.firstMatch(message);
    return m == null
        ? Violation('C0', events, path, message)
        : Violation(m[1]!, events, path, m[2]!);
  }

  @override
  String toString() => '[$label] events<=$events path ${path.join(',')}: $text';
}

/// What a bound gave.
final class ExploreResult {
  ExploreResult(this.bound, this.paths, this.violations, this.nondeterministic);

  /// The name of the bound.
  final String bound;

  /// The paths walked at the last bound of events.
  final int paths;

  /// One violation of each kind, in the order they were found.
  final List<Violation> violations;

  /// Whether a replayed path gave other widths or another log.
  final bool nondeterministic;
}

/// Microtasks and timers that reached the zone around the runs instead of the
/// zone of a run: work of the core that the run would never play out.
int _escaped = 0;

/// Walks every path of [config] and checks the oracles after each.
///
/// [stopFirst] ends the walk at the first violation. [out] hears the report:
/// a line per bound of events, a block per violation. The filter
/// `Job.isCancellationError` a bound with `answer` sets is put back.
ExploreResult explore(
  Config config, {
  required String bound,
  bool stopFirst = false,
  void Function(String line)? out,
}) {
  final filter = Job.isCancellationError;
  _escaped = 0;
  try {
    return runZoned(
      () => _walk(config, bound, stopFirst || config.stopFirst, out ?? (_) {}),
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) => _escaped++,
        createTimer: (self, parent, zone, duration, f) {
          _escaped++;
          return NoTimer();
        },
      ),
    );
  } finally {
    Job.isCancellationError = filter;
  }
}

/// Plays the one path of [config] and reports what happened on it.
///
/// Returns the violation the path shows, or null; throws [FormatException] when
/// the path asks for a choice that is not there.
Violation? replay(Config config, void Function(String line) out) {
  final filter = Job.isCancellationError;
  _escaped = 0;
  try {
    return runZoned(
      () => _replay(config, out),
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) => _escaped++,
        createTimer: (self, parent, zone, duration, f) {
          _escaped++;
          return NoTimer();
        },
      ),
    );
  } finally {
    Job.isCancellationError = filter;
  }
}

void _filter(Config cfg) {
  // Failures of a job that has accepted a cancellation that this filter names
  // are its cancellation's, and nobody answers for them.
  if (cfg.answer) Job.isCancellationError = (e) => e is StopError;
}

Violation? _replay(Config cfg, void Function(String line) out) {
  _filter(cfg);
  final choices = cfg.path!;
  final run = Run1(
    cfg,
    Path(choices, List.filled(choices.length, 0)),
    cfg.events,
  );
  String? message;
  try {
    run.run();
  } on Violated catch (v) {
    message = v.message;
  } on Object catch (e) {
    message = '[C0] the run threw $e';
  }
  if (message == null && _escaped > 0) {
    message =
        '[C12] $_escaped microtasks or timers escaped the zone of the run';
  }
  out(run.log.map((l) => '  $l').join('\n'));
  out('  => ${run.summary()}');
  if (run.path.invalid case final why?) {
    throw FormatException('no such path: $why');
  }
  return message == null ? null : Violation.of(message, cfg.events, choices);
}

ExploreResult _walk(
  Config cfg,
  String name,
  bool stopFirst,
  void Function(String line) out,
) {
  _filter(cfg);
  final levels = cfg.deepen
      ? [for (var e = 1; e <= cfg.events; e++) e]
      : [cfg.events];
  final found = <Violation>[];
  final kinds = <String>{};
  var paths = 0;
  for (final level in levels) {
    paths = 0;
    Path? path = Path(const [], const []);
    while (path != null) {
      final run = Run1(cfg, path, level);
      paths++;
      String? message;
      try {
        run.run();
      } on Violated catch (v) {
        message = v.message;
      } on Nondeterminism catch (e) {
        out('NONDETERMINISM bound $name events<=$level path $paths: $e');
        return ExploreResult(name, paths, found, true);
      } on Object catch (e) {
        message = '[C0] the run threw $e';
      }
      if (message == null && _escaped > 0) {
        message =
            '[C12] $_escaped microtasks or timers escaped the zone of the run';
      }
      _escaped = 0;
      if (message != null) {
        final v = Violation.of(message, level, run.path.choices);
        final kind = '${v.label} ${v.text.replaceAll(RegExp(r'\d+'), '#')}';
        if (kinds.add(kind)) {
          found.add(v);
          out(
            'VIOLATION [${v.label}] bound $name events<=${v.events} '
            'path ${v.path.join(',')}: ${v.text}',
          );
          out(run.log.map((l) => '  $l').join('\n'));
          out('  => ${run.summary()}');
          if (stopFirst) return ExploreResult(name, paths, found, false);
        }
      }
      // Every 997th path is run again: the same choices must give the same
      // log and the same outcomes.
      if (paths % 997 == 0) {
        final again = Run1(cfg, Path(run.path.choices, run.path.widths), level);
        try {
          again.run();
        } on Nondeterminism catch (e) {
          out('NONDETERMINISM bound $name on replay of path $paths: $e');
          return ExploreResult(name, paths, found, true);
        } on Object {
          // compared below
        }
        _escaped = 0;
        if (again.log.join('|') != run.log.join('|') ||
            again.summary() != run.summary()) {
          out('NONDETERMINISM bound $name on replay of path $paths');
          return ExploreResult(name, paths, found, true);
        }
      }
      path = run.path.next();
    }
  }
  return ExploreResult(name, paths, found, false);
}
