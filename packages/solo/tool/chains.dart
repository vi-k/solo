// Random chains of job bodies on a real `Solo`, with the invariants of the
// controller checked at its hooks, between the events and at the end.
//
//     dart run tool/chains.dart --tier push
//     dart run tool/chains.dart --seed-base 0 --count 1000 --stop-first
//     dart run tool/chains.dart --seed 123
//
// Prints `seed-base N` first, then a violation as `VIOLATION [Sn] seed N:`
// with the cut-down chain and its journal, and `scenarios N, violations V,
// T s` last. Exits 0 when nothing broke, 1 on a violation, 2 on a wrong
// argument.

import 'dart:io';

import 'chains/runner.dart';

/// The seeds of the push tier from zero: together with the pinned seeds of
/// `tool/chains/seeds.txt` within half a minute of an executable.
const pushCount = 400000;

/// How long the full tier runs, from a seed made of the date.
const fullMinutes = 20;

void main(List<String> args) {
  try {
    exit(_main(args));
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exit(2);
  }
}

int _main(List<String> args) {
  String? tier;
  String? listTier;
  int? seedBase;
  int? count;
  int? minutes;
  int? seed;
  var stopFirst = false;
  for (var i = 0; i < args.length; i++) {
    String next() {
      if (i + 1 >= args.length) {
        throw FormatException('${args[i]} needs a value');
      }
      return args[++i];
    }

    int number() {
      final name = args[i];
      final value = int.tryParse(next());
      if (value == null) throw FormatException('$name needs a number');
      return value;
    }

    switch (args[i]) {
      case '--tier':
        tier = next();
      case '--list-tier':
        listTier = next();
      case '--seed-base':
        seedBase = number();
      case '--count':
        count = number();
      case '--minutes':
        minutes = number();
      case '--seed':
        seed = number();
      case '--stop-first':
        stopFirst = true;
      default:
        throw FormatException('unknown argument ${args[i]}');
    }
  }
  final pinned = _pinned();
  if (listTier != null) {
    switch (listTier) {
      case 'push':
        print('0..${pushCount - 1}');
      case 'full':
        break;
      default:
        throw FormatException('unknown tier $listTier');
    }
    for (final s in pinned) {
      print('$s');
    }
    return 0;
  }
  var extra = <int>[];
  Duration? budget;
  switch (tier) {
    case null:
      break;
    case 'push':
      seedBase ??= 0;
      count ??= pushCount;
      extra = pinned;
    case 'full':
      final now = DateTime.now();
      seedBase ??= (now.year * 10000 + now.month * 100 + now.day) * 1000000;
      minutes ??= fullMinutes;
      extra = pinned;
    default:
      throw FormatException('unknown tier $tier');
  }
  if (seed != null) {
    seedBase = seed;
    count = 1;
  }
  if (minutes != null) budget = Duration(minutes: minutes);
  seedBase ??= 0;
  count ??= 1000;
  print('seed-base $seedBase');
  final watch = Stopwatch()..start();
  final r = runChains(
    seedBase: seedBase,
    count: count,
    extraSeeds: extra,
    budget: budget,
    stopFirst: stopFirst,
    out: print,
  );
  final s = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
  print('scenarios ${r.scenarios}, violations ${r.violations.length}, $s s');
  return r.violations.isEmpty ? 0 : 1;
}

/// The seeds of `tool/chains/seeds.txt`: one at the start of a line, a `#`
/// line a comment.
List<int> _pinned() {
  final file = File('tool/chains/seeds.txt');
  if (!file.existsSync()) return const [];
  return [
    for (final line in file.readAsLinesSync())
      if (line.trim().isNotEmpty && !line.startsWith('#'))
        int.parse(line.trim().split(RegExp(r'\s+')).first),
  ];
}
