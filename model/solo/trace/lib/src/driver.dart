import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:meta/meta.dart';
import 'package:solo/solo.dart';

import 'journal.dart';

/// How large a scenario of a seed grows.
enum ScenarioSize {
  /// The corpus of every push: up to 30 calls of the test and 10 jobs.
  push(calls: 30, jobs: 10),

  /// The weekly corpus: up to 60 calls and 16 jobs.
  full(calls: 60, jobs: 16);

  const ScenarioSize({required this.calls, required this.jobs});

  /// The calls of the test, nested ones not counted, the last flush
  /// included.
  final int calls;

  /// The jobs the scenario makes, nested calls included.
  final int jobs;
}

/// Every targeted scenario by its name, with the mutation of the model it
/// is written to catch.
const Map<String, String> targetedMutant = {};

/// The names of the targeted scenarios, as [runTargeted] takes them.
final List<String> targetedNames = List.unmodifiable(targetedMutant.keys);

/// The log of the random scenario of [seed].
///
/// [inKeepWhile] runs inside the `keepWhile` of every job with a function
/// that writes the state, so a test can make a nested call throw.
Map<String, Object?> runSeed(
  int seed, {
  ScenarioSize size = ScenarioSize.push,
  @visibleForTesting void Function(void Function() writeState)? inKeepWhile,
}) => _Run('seed-$seed', Random(seed), size, inKeepWhile).go();

/// The log of the targeted scenario [name], one of [targetedNames].
Map<String, Object?> runTargeted(String name) {
  if (!targetedMutant.containsKey(name)) {
    throw ArgumentError.value(name, 'name', 'is not a targeted scenario');
  }
  throw UnsupportedError('the targeted scenario $name has no script');
}

/// The line of `Solo.debug` that a step of a core took nothing after.
const _emptyStep = ': queue has no ready jobs';

/// The policies by their names in the log.
const _pols = {
  Policy.sequential: 'seq',
  Policy.droppable: 'drop',
  Policy.keepLatest: 'keep',
  Policy.restart: 'restart',
};

enum _Move { enqueue, cancel, keep, end, cancelAll, close, flush }

/// A job of the scenario: its name in the log, the core it was made for,
/// the answer its `canStart` gives and the completer its body waits for.
final class _Entry {
  _Entry(this.name, this.core, {required this.answer});

  final String name;
  final String core;
  final bool answer;
  final body = Completer<void>();
  late final SoloJob<void> job;
}

/// The controller: a lane `L`, a pool `P` or both, the lane first.
final class _Lanes extends SoloLanes<int> {
  _Lanes(List<String> cores, int? cap) : super(0) {
    for (final id in cores) {
      owners[id] = id == 'L' ? lane(id) : pool(id, concurrency: cap!);
    }
  }

  final owners = <String, SoloQueueOwner<int>>{};

  /// A write of the state from outside, which asks every `keepWhile`.
  void write() => externalSetState(currentState + 1);
}

/// One scenario on one controller under `fakeAsync`.
///
/// Every choice comes from [random], in the order the scenario makes it,
/// and looks at the code only as its input: which jobs there are, which
/// bodies began and have not had their `end`. So a seed gives the same log
/// every time.
final class _Run {
  _Run(this.name, this.random, this.size, this.inKeepWhile);

  final String name;
  final Random random;
  final ScenarioSize size;
  final void Function(void Function() writeState)? inKeepWhile;

  final journal = Journal();
  late final List<String> _cores;
  late final int? _cap;
  late final List<String> _keys;
  late final FakeAsync _async;
  late final _Lanes _ctl;

  final _jobs = <_Entry>[];
  final _byName = <String, _Entry>{};
  final _byJob = Map<Job<Object?>, _Entry>.identity();

  /// The jobs whose `keepWhile` says no: one for the time of a `keep`.
  final _doomed = <String>{};

  /// The job whose `canStart` runs.
  _Entry? _window;

  /// Whether a callback of the caller's code runs: no call nests in a
  /// nested call.
  var _inCallback = false;

  Map<String, Object?> go() {
    _cores = const [
      ['L'],
      ['P'],
      ['L', 'P'],
    ][random.nextInt(3)];
    _cap = _cores.contains('P') ? 2 + random.nextInt(2) : null;
    _keys = [for (var k = 1, n = random.nextInt(3); k <= n; k++) 'k$k'];
    final half = size.calls ~/ 2;
    final calls = half + 1 + random.nextInt(size.calls - half);
    final debug = Solo.debug;
    Solo.debug = _line;
    try {
      runZonedGuarded(
        () => fakeAsync((async) {
          _async = async;
          _ctl = _Lanes(_cores, _cap);
          _play(calls);
        }),
        (error, stackTrace) => journal.error('uncaught: $error'),
      );
    } finally {
      Solo.debug = debug;
    }
    return journal.log(
      name: name,
      cores: [
        for (final id in _cores)
          id == 'L'
              ? {'id': 'L', 'kind': 'lane'}
              : {'id': 'P', 'kind': 'pool', 'cap': _cap},
      ],
      jobs: [for (final e in _jobs) e.name],
      keys: _keys,
    );
  }

  void _play(int calls) {
    // A close or a cancelAll in the first third would leave the scenario
    // with nothing for the pump to do.
    _quietUntil = calls ~/ 3;
    for (var n = 1; n < calls && !journal.isOver; n++) {
      _made = n - 1;
      final move = _pick(null);
      if (move != null) _call(move, null);
    }
    _made = calls - 1;
    if (!journal.isOver) _call(_Move.flush, null);
  }

  /// The calls of the test made so far, nested ones not counted.
  var _made = 0;

  /// Before this many calls of the test, no close and no cancelAll.
  var _quietUntil = 0;

  /// Whether the scenario has called close: what it enqueues after that is
  /// refused, and it enqueues less.
  var _closed = false;

  /// A move of the test, or one nested in the callback [from] names; null
  /// when a nested call has nothing to do.
  ///
  /// Chosen from the history of the scenario, not from the state of the
  /// code: which jobs there are, which bodies began and had no `end`, how
  /// many calls were made and whether one was a close.
  _Move? _pick(String? from) {
    final nested = from != null;
    final early = _made < _quietUntil;
    final options = <(_Move, int)>[
      if (_jobs.length < size.jobs) (_Move.enqueue, _closed ? 2 : 10),
      if (!nested) (_Move.flush, 8),
      if (_endable.isNotEmpty) (_Move.end, 10),
      if (_jobs.isNotEmpty) (_Move.cancel, nested ? 6 : 3),
      // A keep nests only in the rules: the model does not let the line
      // doom a job.
      if (from != 'said' && !_ctl.isFinished && _keepable.isNotEmpty)
        (_Move.keep, nested ? 6 : 3),
      if (!early) (_Move.cancelAll, nested ? 2 : 1),
      if (!early) (_Move.close, nested ? 2 : 1),
    ];
    return options.isEmpty ? null : _weighted(options);
  }

  /// A call nested in the callback [from] names, if it has one to make.
  void _nest(String from) {
    final move = _pick(from);
    if (move != null) _call(move, from);
  }

  void _call(_Move move, String? from) {
    try {
      switch (move) {
        case _Move.enqueue:
          _enqueue(from);
        case _Move.cancel:
          final target = _any(_jobs);
          unawaited(target.job.cancel());
          journal.call(
            {'do': 'cancel', 'job': target.name},
            from: from,
            snap: _snap(),
          );
        case _Move.keep:
          _keep(from);
        case _Move.end:
          final target = _any(_endable);
          target.body.complete();
          journal.call({'do': 'end', 'job': target.name}, from: from);
        case _Move.cancelAll:
          final force = random.nextBool();
          unawaited(_ctl.cancelAll(force: force));
          journal.call(
            {'do': 'cancelAll', 'force': force},
            from: from,
            snap: _snap(),
          );
        case _Move.close:
          final drain = random.nextBool();
          _closed = true;
          unawaited(
            _ctl.close(
              mode: drain ? SoloCloseMode.drain : SoloCloseMode.cancel,
            ),
          );
          journal.call(
            {'do': 'close', 'mode': drain ? 'drain' : 'cancel'},
            from: from,
            snap: _snap(),
          );
        case _Move.flush:
          journal.run({'do': 'flush'});
          _async.flushMicrotasks();
          journal.quiet(_snap());
      }
    } on Object catch (error) {
      journal.error('${move.name}: $error');
    }
  }

  void _enqueue(String? from) {
    final core = _any(_cores);
    final policy = _keys.isEmpty
        ? Policy.sequential
        : _weighted([
            (Policy.sequential, 4),
            (Policy.droppable, 2),
            (Policy.keepLatest, 2),
            (Policy.restart, 2),
          ]);
    final keyed =
        policy != Policy.sequential || (_keys.isNotEmpty && random.nextBool());
    final key = keyed ? _any(_keys) : null;
    final cancellable = random.nextInt(8) != 0;
    final first = random.nextInt(5) == 0;
    final entry = _Entry(
      'j${_jobs.length + 1}',
      core,
      answer: random.nextInt(4) != 0,
    );
    final owner = _ctl.owners[core]!;
    // Made with `job()` and queued with `enqueueJob`: the log knows the job
    // it offered, and a droppable duplicate returns another one.
    final job = owner.job<int, void>(
      (ctx) => _body(entry),
      key: key,
      canStart: (state) => _canStart(entry),
      keepWhile: (state) => _keepWhile(entry),
      cancellable: cancellable,
    );
    entry.job = job;
    _jobs.add(entry);
    _byName[entry.name] = entry;
    _byJob[job] = entry;
    final returned = owner.enqueueJob(job, first: first, policy: policy);
    journal.call(
      {
        'do': 'enqueue',
        'job': entry.name,
        'core': core,
        'key': key ?? 'nokey',
        'pol': _pols[policy],
        'cn': cancellable,
        'first': first,
        'ret': _nameOf(returned),
      },
      from: from,
      snap: _snap(),
    );
  }

  /// Dooms one running job, writes the state and lets it go: its
  /// `keepWhile` says no to this write only.
  void _keep(String? from) {
    final target = _any(_keepable);
    _doomed.add(target.name);
    try {
      _ctl.write();
    } finally {
      _doomed.remove(target.name);
    }
    journal.call(
      {
        'do': 'keep',
        'job': target.name,
        'jobs': [target.name],
      },
      from: from,
      snap: _snap(),
    );
  }

  Future<void> _body(_Entry entry) async {
    journal.start(entry.name);
    await entry.body.future;
  }

  bool _canStart(_Entry entry) {
    journal.window(entry.name, entry.core, answer: entry.answer, done: _done());
    if (_inCallback || journal.isOver) return entry.answer;
    _window = entry;
    _inCallback = true;
    try {
      if (random.nextInt(5) == 0) _nest('window');
    } finally {
      _window = null;
      _inCallback = false;
    }
    return entry.answer;
  }

  bool _keepWhile(_Entry entry) {
    final hook = inKeepWhile;
    if (hook != null && !journal.isOver) {
      try {
        hook(_ctl.write);
      } on Object catch (error) {
        journal.error('keepWhile of ${entry.name}: $error');
      }
    }
    return !_doomed.contains(entry.name);
  }

  /// `Solo.debug`: the line of a step that took nothing, said by a core of
  /// this controller, and a call nested in it while the controller is open
  /// or drains.
  void _line(String message) {
    if (!message.endsWith(_emptyStep)) return;
    final core = message.substring(0, message.length - _emptyStep.length);
    if (!_cores.contains(core)) return;
    // After a close that cancels the code says the line where the model
    // ends the pass without one: the line pins nothing there.
    final checked = !_ctl.isClosed || _ctl.isDraining;
    journal.said(core, checked: checked, done: checked ? _done() : null);
    if (!checked || _inCallback || journal.isOver) return;
    _inCallback = true;
    try {
      if (random.nextInt(2) == 0) _nest('said');
    } finally {
      _inCallback = false;
    }
  }

  /// The jobs with `end` in the log that are over now.
  List<String> _done() => [
    for (final name in journal.ended)
      if (_byName[name]!.job.isFinished) name,
  ];

  /// The bodies that began and have had no `end`.
  List<_Entry> get _endable => [
    for (final e in _jobs)
      if (journal.hasStarted(e.name) && !journal.hasEnded(e.name)) e,
  ];

  /// The running jobs a `keep` may doom: not the one in the window.
  List<_Entry> get _keepable => [
    for (final e in _jobs)
      if (journal.hasStarted(e.name) &&
          !e.job.isFinished &&
          !identical(e, _window))
        e,
  ];

  String _nameOf(Job<Object?> job) {
    final entry = _byJob[job];
    if (entry == null) throw StateError('a job the log does not know: $job');
    return entry.name;
  }

  Map<String, Object?> _snap() => {
    'cl': _ctl.isFinished
        ? 'closed'
        : _ctl.isDraining
        ? 'draining'
        : _ctl.isClosed
        ? 'cancelling'
        : 'open',
    'queues': {
      for (final id in _cores)
        id: [for (final job in _ctl.owners[id]!.queue.jobs) _nameOf(job)],
    },
    'jobs': {for (final e in _jobs) e.name: _record(e)},
  };

  Map<String, Object?> _record(_Entry entry) {
    final job = entry.job;
    // A job over is done even in the snapshot of its own `canStart`.
    final String st;
    if (job.isFinished) {
      st = 'done';
    } else if (identical(entry, _window)) {
      st = 'window';
    } else if (job.isRunning) {
      st = 'running';
    } else if (job.isQueued) {
      st = 'queued';
    } else {
      throw StateError('${entry.name} has no stage');
    }
    final outcome = job.outcome;
    final cancelled = outcome is Cancelled ? outcome : null;
    final String out;
    switch (outcome) {
      case null:
        out = 'none';
      case Done():
        out = 'done';
      case Cancelled():
        out = 'cancelled';
      case Failed(:final error):
        throw StateError('${entry.name} failed: $error');
    }
    return {
      'st': st,
      'out': out,
      'why': cancelled == null ? null : _why(cancelled.reason),
      'started': cancelled?.started,
      'taken': st == 'running' && job.isCancelled,
    };
  }

  static String _why(CancelReason reason) => switch (reason) {
    RulesCancelReason() => 'rules',
    ClosedCancelReason() => 'closed',
    DuplicateCancelReason() => 'dup',
    ReplacedCancelReason() => 'replaced',
    ManualCancelReason() => 'manual',
    _ => throw StateError('a reason the log has no name for: $reason'),
  };

  T _any<T>(List<T> items) => items[random.nextInt(items.length)];

  T _weighted<T>(List<(T, int)> options) {
    final total = options.fold(0, (sum, o) => sum + o.$2);
    var at = random.nextInt(total);
    for (final (option, weight) in options) {
      if (at < weight) return option;
      at -= weight;
    }
    throw StateError('unreachable');
  }
}
