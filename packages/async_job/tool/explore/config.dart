// The limits of a run of the explorer, and the named bounds it is run at.

final class Config {
  int steps = 2; // steps of a body before its end
  int depth = 1; // levels of children below the root
  int jobs = 2; // jobs in all, the root included
  int events = 6; // events a path may hold
  int disrupt = 2; // of them cancels, hand finishes and deadlines
  int preempt = 0; // events that cut in between two microtasks
  int branches = 2; // branches of a group at most
  bool hand = true; // an engine may finish a job by hand
  bool aband = false; // `ctx.abandonable`
  bool free = false; // `ctx.unattended`
  bool all = false; // `ctx.runAll`
  bool timeout = false; // a job may have a deadline
  bool disc = false; // `join` with `discard` in place of `dispose`
  bool loose = false; // `ctx.uncancellable` the body does not await
  bool rule = false; // a domain whose `check()` refuses once a rule closes
  bool answer = false; // an answering observer, a filter and envelopes
  bool stopFirst = false;
  bool deepen = true; // raise the event bound one by one
  List<int>? path; // play this one path and tell what happened
  // Only for the test of the entry: a path takes the width of one choice from
  // a counter of the runs, which a replay must catch as nondeterminism.
  bool testUnsteady = false;

  /// The config of the named bound [name] of [bounds].
  static Config bound(String name) {
    final args = bounds[name];
    if (args == null) throw FormatException('unknown bound $name');
    return parse(args.split(' '));
  }

  static Config parse(List<String> args) {
    final c = Config();
    for (var i = 0; i < args.length; i++) {
      int next() => int.parse(args[++i]);
      switch (args[i]) {
        case '--steps':
          c.steps = next();
        case '--depth':
          c.depth = next();
        case '--jobs':
          c.jobs = next();
        case '--events':
          c.events = next();
        case '--disrupt':
          c.disrupt = next();
        case '--preempt':
          c.preempt = next();
        case '--branches':
          c.branches = next();
        case '--with':
          for (final w in args[++i].split(',')) {
            switch (w) {
              case 'aband':
                c.aband = true;
              case 'free':
                c.free = true;
              case 'all':
                c.all = true;
              case 'timeout':
                c.timeout = true;
              case 'disc':
                c.disc = true;
              case 'loose':
                c.loose = true;
              case 'rule':
                c.rule = true;
              case 'answer':
                c.answer = true;
              default:
                throw FormatException('unknown word $w');
            }
          }
        case '--no-hand':
          c.hand = false;
        case '--stop-first':
          c.stopFirst = true;
        case '--no-deepen':
          c.deepen = false;
        case '--path':
          c.path = [for (final x in args[++i].split(',')) int.parse(x)];
        default:
          throw FormatException('unknown argument ${args[i]}');
      }
    }
    return c;
  }

  @override
  String toString() =>
      'steps=$steps depth=$depth jobs=$jobs events=$events disrupt=$disrupt '
      'preempt=$preempt branches=$branches hand=$hand aband=$aband '
      'free=$free all=$all timeout=$timeout disc=$disc loose=$loose '
      'rule=$rule answer=$answer';
}

const _d = '--depth 1 --disrupt 2';

/// Every named bound, by the arguments it stands for. The bounds of the three
/// records of 2026-11-26, as their tables give them, and `S` and `TOS` of
/// this tool: `S` for the test of the entry, and `TOS`, `ABS`, `DIS`, `LOS`,
/// small ones of their words for the gate.
const Map<String, String> bounds = {
  'S': '--steps 1 --depth 1 --jobs 1 --events 2 --disrupt 1',
  'A': '--steps 2 --jobs 2 --events 5 $_d',
  'P': '--steps 2 --jobs 2 --events 4 --preempt 1 $_d',
  'B': '--steps 2 --depth 2 --jobs 3 --events 6 --disrupt 2 --no-deepen',
  'AB': '--with aband --steps 2 --jobs 2 --events 5 $_d',
  'TO': '--with timeout --steps 2 --jobs 2 --events 5 $_d',
  'TOS': '--with timeout --steps 1 --jobs 2 --events 4 $_d',
  'ABS': '--with aband --steps 2 --jobs 2 --events 3 $_d',
  'DIS': '--with disc --steps 2 --jobs 2 --events 3 $_d',
  'LOS': '--with loose --steps 2 --jobs 2 --events 3 $_d',
  'AL1': '--with all --steps 1 --jobs 3 --events 4 $_d',
  'FRP': '--with free --steps 1 --jobs 2 --events 3 --preempt 1 $_d',
  'ABP': '--with aband --steps 2 --jobs 2 --events 4 --preempt 1 $_d',
  'ALP': '--with all --steps 1 --jobs 3 --events 3 --preempt 1 $_d',
  'TOP': '--with timeout --steps 2 --jobs 2 --events 4 --preempt 1 $_d',
  'MIX': '--with aband,free,all,timeout --steps 1 --jobs 3 --events 3 $_d',
  'FR': '--with free --steps 2 --jobs 2 --events 3 $_d',
  'AL': '--with all --steps 2 --jobs 3 --events 2 $_d',
  'DI': '--with disc --steps 2 --jobs 2 --events 5 $_d',
  'LO': '--with loose --steps 2 --jobs 2 --events 5 $_d',
  'RU': '--with rule --steps 2 --jobs 2 --events 5 $_d',
  'AN': '--with answer --steps 2 --jobs 2 --events 3 $_d',
  'DIA': '--with disc,all --steps 1 --jobs 3 --events 4 $_d',
  'LOT': '--with loose,timeout --steps 2 --jobs 2 --events 4 $_d',
  'RUF': '--with rule,free --steps 2 --jobs 1 --events 4 $_d',
  'RUA': '--with rule,all --steps 1 --jobs 2 --events 4 --preempt 1 $_d',
  'ANF': '--with answer,free --steps 1 --jobs 3 --events 3 --preempt 1 $_d',
  'ANA': '--with answer,all --steps 1 --jobs 3 --events 3 $_d',
  'DIAP': '--with disc,all --steps 1 --jobs 3 --events 3 --preempt 1 $_d',
};

/// The bounds of the gate: together within half a minute of an executable.
const List<String> pushBounds = [
  'A',
  'TOS',
  'ABS',
  'DIS',
  'LOS',
  'RUF',
  'RUA',
  'ANF',
  'FRP',
];

/// The bounds of the weekly run: all of them but the one of the test.
final List<String> fullBounds = [
  for (final name in bounds.keys)
    if (name != 'S') name,
];
