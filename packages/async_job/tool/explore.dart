// The entry of the explorer of event orders on the core: see
// tool/explore/explorer.dart.
//
//   dart run tool/explore.dart [--bound NAME]... [--tier push|full]
//       [--list-tier push|full] [--stop-first]
//       [--steps N] [--depth N] [--jobs N] [--events N] [--disrupt N]
//       [--preempt N] [--branches N] [--with WORDS] [--no-hand] [--no-deepen]
//       [--path 1,0,2 --events K]
//
// A line per bound, `bound NAME: paths N, violations V, T s`; a violation is
// `VIOLATION [Cn] bound NAME events<=K path 1,0,2: what`, then the shortened
// log; `--path` with `--events K` replays it. Exit 0 when clean, 1 on a
// violation, 2 on nondeterminism or bad arguments.

import 'dart:io';

import 'explore/config.dart';
import 'explore/explorer.dart';

void main(List<String> args) {
  try {
    exitCode = _main(args);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 2;
  }
}

int _main(List<String> args) {
  final names = <String>[];
  final rest = <String>[];
  var stopFirst = false;
  for (var i = 0; i < args.length; i++) {
    String value() {
      if (i + 1 >= args.length) {
        throw FormatException('${args[i]} needs a value');
      }
      return args[++i];
    }

    switch (args[i]) {
      case '--bound':
        names.add(value());
      case '--tier':
        names.addAll(_tier(value()));
      case '--list-tier':
        _tier(value()).forEach(stdout.writeln);
        return 0;
      case '--stop-first':
        stopFirst = true;
      default:
        rest.add(args[i]);
    }
  }
  if (names.isNotEmpty && rest.isNotEmpty) {
    throw FormatException('a named bound takes no other arguments: $rest');
  }
  if (names.isEmpty) {
    final config = Config.parse(rest);
    if (config.path != null) return _replay(config);
    names.add('custom');
    return _run({'custom': config}, stopFirst);
  }
  return _run({for (final n in names) n: Config.bound(n)}, stopFirst);
}

List<String> _tier(String name) => switch (name) {
  'push' => pushBounds,
  'full' => fullBounds,
  _ => throw FormatException('unknown tier $name'),
};

int _run(Map<String, Config> configs, bool stopFirst) {
  var code = 0;
  for (final MapEntry(key: name, value: config) in configs.entries) {
    final watch = Stopwatch()..start();
    final r = explore(
      config,
      bound: name,
      stopFirst: stopFirst,
      out: stdout.writeln,
    );
    final seconds = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    stdout.writeln(
      'bound $name: paths ${r.paths}, violations ${r.violations.length}, '
      '$seconds s',
    );
    if (r.nondeterministic) return 2;
    if (r.violations.isNotEmpty) {
      code = 1;
      if (stopFirst) return code;
    }
  }
  return code;
}

int _replay(Config config) {
  final v = replay(config, stdout.writeln);
  if (v == null) {
    stdout.writeln('no violation on this path');
    return 0;
  }
  stdout.writeln('VIOLATION $v');
  return 1;
}
