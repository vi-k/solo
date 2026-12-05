import 'dart:convert';

/// The log of one scenario: the calls of the test, the windows of foreign
/// code inside a call, what the pump did with the caller's code inside a
/// flush or an elapse, and a snapshot of the code when a call returns.
///
/// The log keeps the grammar `tool/model_trace.py` checks: a call without
/// `in` only outside a flush, a call from a callback only in the callback it
/// names, a call and its `ret` as a pair, the windows of a call only inside
/// a call of the first level, `window`, `start` and `said` only inside a
/// flush and outside a call. An event that would break it ends the log with
/// `error` instead: it is a fact about the code or the generator, not a log
/// the model should see. After `error` the log takes nothing more.
///
/// The callbacks are a stack of two: the window or the line of a pass, and
/// the window of a call. A call of the first level, of the test or from the
/// callback of a pass, writes its windows; a call from a window of a call is
/// whole, and what its own code says the log does not take.
final class Journal {
  final _events = <Map<String, Object?>>[];

  /// `call`, or `flush` or `elapse` until its `quiet`.
  var _phase = 'call';

  /// The callback of the pass a call may come from: `window`, `said` or
  /// none.
  String? _pass;

  /// The call of the first level under way, until its `ret`.
  String? _call;

  /// The callback of the pass that call came from, or null for the test.
  String? _callFrom;

  /// The window of that call under way: `line`, `fin`, `heard` or none.
  String? _window;

  /// The call made in that window, until its `ret`.
  String? _inner;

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

  /// The window of the call under way that a call may come from: `line`,
  /// `fin` or `heard`; null outside a window of a call, and inside a call
  /// made in one.
  String? get callWindow => _inner == null ? _window : null;

  /// Whether a call made in a window of a call is under way: its own code
  /// says nothing to the log.
  bool get inNested => _inner != null;

  /// A call of the test, or one made in the callback [from] names: of a pass
  /// (`window`, `said`) or of a call (`line`, `fin`, `heard`). Every call but
  /// `end` stays open until its [ret].
  void call(Map<String, Object?> event, {String? from}) {
    if (_over) return;
    final kind = event['do']! as String;
    final String? problem;
    if (from == null) {
      problem = _phase != 'call'
          ? 'inside a $_phase'
          : _call != null
          ? 'inside $_call'
          : null;
    } else if (from == 'window' || from == 'said') {
      problem = _pass != from
          ? 'from $from with no such callback open'
          : _call != null
          ? 'from $from inside $_call'
          : null;
    } else {
      problem = _call == null || _window != from
          ? 'from $from with no such window open'
          : _inner != null
          ? 'from $from inside $_inner'
          : null;
    }
    if (problem != null) {
      error('$kind called $problem');
      return;
    }
    _events.add({...event, 'in': ?from});
    if (kind == 'end') {
      _ended.add(event['job']! as String);
    } else if (from == null || from == 'window' || from == 'said') {
      _call = kind;
      _callFrom = from;
      _window = null;
    } else {
      _inner = kind;
    }
  }

  /// The call under way returns: the one made in a window of a call if one
  /// is, the call of the first level otherwise. [from] is the callback the
  /// call came from, [answer] what it gave back, [snap] the code after it.
  void ret(
    Map<String, Object?> snap, {
    Map<String, Object?> answer = const {},
    String? from,
  }) {
    if (_over) return;
    final call = _inner ?? _call;
    final made = _inner != null ? _window : _callFrom;
    if (call == null) {
      error('ret with no call open');
      return;
    }
    if (from != made) {
      error(
        'ret of $call from ${from ?? 'the test'}, made from '
        '${made ?? 'the test'}',
      );
      return;
    }
    _events.add({'do': 'ret', 'in': ?from, ...answer, 'snap': snap});
    if (_inner != null) {
      _inner = null;
    } else {
      _call = null;
      _callFrom = null;
      _window = null;
    }
  }

  /// A line of `Solo.debug` in the call under way, of [kind]; [done] and
  /// [back] as for [window]. Whether the log took it: a call may be nested
  /// in it then.
  bool line(
    String kind, {
    required List<String> done,
    required List<String> back,
  }) => _callWindow({'do': 'line', 'kind': kind}, done, back);

  /// [job] finished in the call under way; whether the log took it.
  bool fin(
    String job, {
    required List<String> done,
    required List<String> back,
  }) => _callWindow({'do': 'fin', 'job': job}, done, back);

  /// The running [job] heard a cancellation in the call under way; whether
  /// the log took it.
  bool heard(
    String job, {
    required List<String> done,
    required List<String> back,
  }) => _callWindow({'do': 'heard', 'job': job}, done, back);

  /// A window of the call of the first level under way. Outside one, and in
  /// a call made in its window, there is nothing to write.
  bool _callWindow(
    Map<String, Object?> event,
    List<String> done,
    List<String> back,
  ) {
    if (_over || _call == null || _inner != null) return false;
    _events.add({...event, 'done': done, 'back': back});
    _window = event['do']! as String;
    return true;
  }

  /// The start of a flush or an elapse: [event] is `flush` or `elapse`.
  void run(Map<String, Object?> event) {
    if (_over) return;
    final kind = event['do']! as String;
    if (_phase != 'call' || _call != null) {
      error('$kind called inside ${_call ?? 'a $_phase'}');
      return;
    }
    _events.add(event);
    _phase = kind;
  }

  /// The end of a flush or an elapse: nothing is left to run.
  void quiet(Map<String, Object?> snap) {
    if (!_inside('quiet')) return;
    _events.add({'do': 'quiet', 'snap': snap});
    _phase = 'call';
    _pass = null;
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
    _pass = 'window';
  }

  /// The body of [job] began.
  void start(String job) {
    if (!_inside('start')) return;
    _events.add({'do': 'start', 'job': job});
    _started.add(job);
    _pass = null;
  }

  /// [core] said "queue has no ready jobs"; [done] and [back] as for
  /// [window].
  void said(
    String core, {
    required List<String> done,
    required List<String> back,
  }) {
    if (!_inside('said')) return;
    _events.add({'do': 'said', 'core': core, 'done': done, 'back': back});
    _pass = 'said';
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
    if (_call != null) {
      error('$kind inside $_call');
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
