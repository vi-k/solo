/// The calls of the first level of a log, with their windows and their
/// `ret`, for the tests of the generator.
library;

typedef Event = Map<String, Object?>;

/// The windows of a call: foreign code the call ran before its return.
const callWindows = {'line', 'fin', 'heard'};

/// The calls that return: every call of the test but `end`.
const returning = {'enqueue', 'add', 'cancel', 'keep', 'cancelAll', 'close'};

/// A call of the first level: of the test, or nested in the window or the
/// line of a pass.
final class Call {
  Call(this.at, this.event, this.before);

  /// The index of its event in the log.
  final int at;
  final Event event;

  /// The snapshot of the last `ret` or `quiet` before the call: what the
  /// code is when the call comes only for a call of the test, made between
  /// two flushes, and not for one from a callback of a pass.
  final Map<String, Object?> before;

  final windows = <Event>[];

  /// The `ret` of the call; null when the log ends inside it.
  Event? ret;

  /// The index of [ret] in the log.
  int? retAt;

  /// The windows, a line by its kind, the others by their job.
  List<String> get shown => [
    for (final w in windows)
      w['do'] == 'line' ? 'line ${w['kind']}' : '${w['do']} ${w['job']}',
  ];

  /// The snapshot of its `ret`.
  Map<String, Object?> get after => ret!['snap']! as Map<String, Object?>;
}

/// The calls of the first level of [log] in their order.
List<Call> callsOf(Map<String, Object?> log) {
  final events = (log['events']! as List).cast<Event>();
  final out = <Call>[];
  Call? open;
  Map<String, Object?> last = const {'cl': 'open', 'queues': {}, 'jobs': {}};
  for (final (n, e) in events.indexed) {
    final kind = e['do'];
    final nested = callWindows.contains(e['in']);
    if (open != null && !nested) {
      if (callWindows.contains(kind)) open.windows.add(e);
      if (kind == 'ret') {
        open
          ..ret = e
          ..retAt = n;
        open = null;
      }
    } else if (returning.contains(kind) && !nested) {
      open = Call(n, e, last);
      out.add(open);
    }
    if (e['snap'] case final Map<String, Object?> snap) last = snap;
  }
  return out;
}

/// The call of the first level whose event is at [at] in [log].
Call callAt(Map<String, Object?> log, int at) =>
    callsOf(log).firstWhere((call) => call.at == at);

/// The groups of [log] in the order `add` made them, each with its
/// accumulator.
Map<Object?, Object?> groupAccs(Map<String, Object?> log) => {
  for (final call in callsOf(log))
    if (call.event['do'] == 'add' && call.ret?['got'] == 'new')
      call.ret!['job']: call.event['acc'],
};

/// What every job of [log] was made with: its core, its key and
/// `cancellable`, a group with those of its accumulator.
Map<Object?, ({Object? core, Object? key, bool cn})> madeOf(
  Map<String, Object?> log,
) {
  final accs = (log['accs']! as Map).cast<String, Map<String, Object?>>();
  final out = <Object?, ({Object? core, Object? key, bool cn})>{};
  for (final call in callsOf(log)) {
    final e = call.event;
    if (e['do'] == 'enqueue') {
      out[e['job']] = (core: e['core'], key: e['key'], cn: e['cn']! as bool);
    } else if (e['do'] == 'add' && call.ret?['got'] != 'merge') {
      final acc = accs[e['acc']]!;
      if (call.ret case final ret?) {
        out[ret['job']] = (
          core: acc['core'],
          key: acc['key'],
          cn: acc['cn']! as bool,
        );
      }
    }
  }
  return out;
}
