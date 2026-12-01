/// Writes logs of the real solo queue, one JSON file a scenario.
///
/// Run from `model/solo/trace`:
///
///     dart run bin/generate.dart --seeds LIST [--size push|full] --out DIR
///     dart run bin/generate.dart --targeted NAME|all --out DIR
///     dart run bin/generate.dart --targeted-mutants
///
/// `--seeds` writes `DIR/seed-N.json` for every seed of LIST: numbers and
/// ranges `A..B` separated by commas, such as `1001..1019,1021..1061`.
/// `--targeted` writes `DIR/NAME.json`, for every targeted scenario with
/// `all`. `--targeted-mutants` prints every targeted scenario with the
/// mutation it is written for, as a JSON object. The exit code is 0 once
/// every log is written, a log that ends with `error` included; 64 for a
/// wrong command line.
library;

import 'dart:convert';
import 'dart:io';

import 'package:solo_trace/solo_trace.dart';

const _usage = '''
usage: dart run bin/generate.dart --seeds LIST [--size push|full] --out DIR
       dart run bin/generate.dart --targeted NAME|all --out DIR
       dart run bin/generate.dart --targeted-mutants''';

void main(List<String> args) {
  try {
    _run(_options(args));
  } on FormatException catch (e) {
    stderr
      ..writeln('generate: ${e.message}')
      ..writeln(_usage);
    exitCode = 64;
  }
}

Map<String, String?> _options(List<String> args) {
  const valued = {'--seeds', '--size', '--out', '--targeted'};
  const flags = {'--targeted-mutants'};
  final options = <String, String?>{};
  for (var n = 0; n < args.length; n++) {
    final arg = args[n];
    if (options.containsKey(arg)) {
      throw FormatException('$arg given twice');
    }
    if (flags.contains(arg)) {
      options[arg] = null;
    } else if (valued.contains(arg)) {
      if (n + 1 == args.length) throw FormatException('$arg needs a value');
      options[arg] = args[++n];
    } else {
      throw FormatException('unknown argument $arg');
    }
  }
  return options;
}

void _run(Map<String, String?> options) {
  final modes = [
    for (final mode in ['--seeds', '--targeted', '--targeted-mutants'])
      if (options.containsKey(mode)) mode,
  ];
  if (modes.length != 1) {
    throw const FormatException(
      'one of --seeds, --targeted and --targeted-mutants',
    );
  }
  final mode = modes.single;
  if (options.containsKey('--size') && mode != '--seeds') {
    throw const FormatException('--size goes with --seeds only');
  }
  if (mode == '--targeted-mutants') {
    if (options.length != 1) {
      throw const FormatException('--targeted-mutants takes nothing else');
    }
    stdout.writeln(jsonEncode(targetedMutant));
    return;
  }
  final outPath = options['--out'];
  if (outPath == null) throw const FormatException('--out DIR is missing');
  final out = Directory(outPath);
  if (mode == '--seeds') {
    final seeds = parseSeeds(options['--seeds']!);
    final size = switch (options['--size']) {
      null || 'push' => ScenarioSize.push,
      'full' => ScenarioSize.full,
      final other => throw FormatException('unknown size $other'),
    };
    out.createSync(recursive: true);
    for (final seed in seeds) {
      _write(out, 'seed-$seed', runSeed(seed, size: size));
    }
    return;
  }
  final name = options['--targeted']!;
  final names = name == 'all' ? targetedNames : [name];
  for (final n in names) {
    if (!targetedNames.contains(n)) {
      throw FormatException('unknown targeted scenario $n');
    }
  }
  out.createSync(recursive: true);
  for (final n in names) {
    _write(out, n, runTargeted(n));
  }
}

void _write(Directory out, String name, Map<String, Object?> log) {
  File('${out.path}/$name.json').writeAsStringSync(encodeLog(log));
}

/// The seeds of LIST: numbers and ranges `A..B`, separated by commas, in
/// that order; a seed named twice is an error.
List<int> parseSeeds(String list) {
  final seeds = <int>[];
  for (final part in list.split(',')) {
    final bounds = part.split('..');
    final numbers = [
      for (final b in bounds)
        if (int.tryParse(b) case final n? when n >= 0 && '$n' == b)
          n
        else
          throw FormatException('$part is not a seed or a range A..B'),
    ];
    if (numbers.length > 2) {
      throw FormatException('$part is not a seed or a range A..B');
    }
    if (numbers.last < numbers.first) {
      throw FormatException('$part is an empty range');
    }
    for (var seed = numbers.first; seed <= numbers.last; seed++) {
      seeds.add(seed);
    }
  }
  if (seeds.toSet().length != seeds.length) {
    throw FormatException('$list names a seed twice');
  }
  return seeds;
}
