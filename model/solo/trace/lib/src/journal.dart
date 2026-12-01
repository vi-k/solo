import 'dart:convert';

/// The log of one scenario: the calls of the test, what the pump did with
/// the caller's code inside a flush or an elapse, and a snapshot of the code
/// after every call.
///
/// The log keeps the grammar `tool/model_trace.py` checks: a call without
/// `in` only outside a flush, a nested call only in the callback it names,
/// `window`, `start` and `said` only inside a flush. An event that would
/// break it ends the log with `error` instead: it is a fact about the code
/// or the generator, not a log the model should see. After `error` the log
/// takes nothing more.
final class Journal {
  final _events = <Map<String, Object?>>[];

  /// `call`, or `flush` or `elapse` until its `quiet`.
  var _phase = 'call';

  /// The callback a nested call may come from: `window`, `said` or none.
  String? _callback;

  final _started = <String>{};
  final _ended = <String>[];
  var _over = false;

  /// Whether the log ended with `error`.
  bool get isOver => _over;

  /// Whether the body of [job] wrote its `start`.
  bool hasStarted(String job) => _started.contains(job);

  /// Whether the log has the `end` of [job].
  bool hasEnded(String job) => _ended.contains(job);

  /// The jobs whose `end` the log has, in the order of their `end`.
  List<String> get ended => List.unmodifiable(_ended);

  /// A call of the test, or one nested in the callback [from] names; the
  /// snapshot after it when the kind of call has one.
  void call(
    Map<String, Object?> event, {
    String? from,
    Map<String, Object?>? snap,
  }) {
    if (_over) return;
    final kind = event['do'];
    if (from == null && _phase != 'call') {
      error('$kind called inside a $_phase');
      return;
    }
    if (from != null && _callback != from) {
      error('$kind called from $from with no such callback open');
      return;
    }
    _events.add({...event, 'in': ?from, 'snap': ?snap});
    if (kind == 'end') _ended.add(event['job']! as String);
  }

  /// The start of a flush or an elapse: [event] is `flush` or `elapse`.
  void run(Map<String, Object?> event) {
    if (_over) return;
    call(event);
    if (!_over) _phase = event['do']! as String;
  }

  /// The end of a flush or an elapse: nothing is left to run.
  void quiet(Map<String, Object?> snap) {
    if (!_inside('quiet')) return;
    _events.add({'do': 'quiet', 'snap': snap});
    _phase = 'call';
    _callback = null;
  }

  /// The pump asks the rules of [job]; [done] are the jobs with `end` that
  /// are over by then, [back] those of the others whose body has returned.
  void window(
    String job,
    String core, {
    required bool answer,
    required List<String> done,
    required List<String> back,
  }) {
    if (!_inside('window')) return;
    _events.add({
      'do': 'window',
      'job': job,
      'core': core,
      'answer': answer,
      'done': done,
      'back': back,
    });
    _callback = 'window';
  }

  /// The body of [job] began.
  void start(String job) {
    if (!_inside('start')) return;
    _events.add({'do': 'start', 'job': job});
    _started.add(job);
    _callback = null;
  }

  /// [core] said "queue has no ready jobs"; [done] and [back] as for
  /// [window], only when the line is [checked].
  void said(
    String core, {
    required bool checked,
    List<String>? done,
    List<String>? back,
  }) {
    if (!_inside('said')) return;
    _events.add({
      'do': 'said',
      'core': core,
      'checked': checked,
      if (checked) 'done': done ?? const <String>[],
      if (checked) 'back': back ?? const <String>[],
    });
    _callback = checked ? 'said' : null;
  }

  /// Ends the log with [message].
  void error(String message) {
    if (_over) return;
    _events.add({'do': 'error', 'message': message});
    _over = true;
  }

  bool _inside(String kind) {
    if (_over) return false;
    if (_phase == 'call') {
      error('$kind outside a flush or elapse');
      return false;
    }
    return true;
  }

  /// The log in the format `tool/model_trace.py` reads.
  Map<String, Object?> log({
    required String name,
    required List<Map<String, Object?>> cores,
    required List<String> jobs,
    required List<String> keys,
    Map<String, Object?> accs = const {},
  }) => {
    'name': name,
    'cores': cores,
    'jobs': jobs,
    'keys': keys,
    'accs': accs,
    'events': List<Map<String, Object?>>.unmodifiable(_events),
  };
}

/// [log] as JSON with an event on a line: a diff of two logs shows the
/// events that differ.
String encodeLog(Map<String, Object?> log) {
  final out = StringBuffer('{\n');
  final fields = log.entries.toList();
  for (final (n, MapEntry(:key, :value)) in fields.indexed) {
    out.write('  ${jsonEncode(key)}: ');
    if (key == 'events') {
      final events = value! as List;
      out.write('[\n');
      for (final (m, event) in events.indexed) {
        out.write('    ${jsonEncode(event)}');
        out.write(m < events.length - 1 ? ',\n' : '\n');
      }
      out.write('  ]');
    } else {
      out.write(jsonEncode(value));
    }
    out.write(n < fields.length - 1 ? ',\n' : '\n');
  }
  out.write('}\n');
  return out.toString();
}
