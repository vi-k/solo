import 'dart:async';
import 'dart:math';

import 'package:async_job/engine.dart' show JobBase;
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
///
/// A random scenario rarely builds the shape these mutations break: a group
/// of a pool waiting for its timer with a job of its key behind it, a drain
/// whose last waiting job is dropped, a group dropped in the interval of a
/// throttle, a close over a running job that refuses cancellation. A
/// targeted scenario builds it on purpose and runs on the code
/// as a seed does; its log is in the reference corpus, where the clean model
/// must pass it and this mutation must reject it.
const Map<String, String> targetedMutant = {
  'lineKeepsStepping': 'lineKeepsStepping',
  'noPumpOnUnlink': 'noPumpOnUnlink',
  'noPumpOnDrainDrop': 'noPumpOnDrainDrop',
  'dropStopsInterval': 'dropStopsInterval',
  'joinSealed': 'joinSealed',
  'closeIgnoresRefusal': 'closeIgnoresRefusal',
  'closeDropsAsItDrains': 'closeDropsAsItDrains',
  'cancelAllLiveQueue': 'cancelAllLiveQueue',
  'keepClearsAfterLine': 'keepClearsAfterLine',
  'restartForEnded': 'restartForEnded',
  'drainFlagAfterLine': 'drainFlagAfterLine',
  'claimVisible': 'claimVisible',
  'claimDeferOff': 'claimDeferOff',
  'letGoDropsRequests': 'letGoDropsRequests',
};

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
  final script = targetedMutant.containsKey(name) ? _scripts[name] : null;
  if (script == null) {
    throw ArgumentError.value(name, 'name', 'is not a targeted scenario');
  }
  return _Run(name, Random(0), ScenarioSize.push, null, script).go();
}

/// A call of a targeted scenario: one of the test when [from] is null,
/// otherwise one nested in the callback it names.
typedef _Call = void Function(_Run run, String? from);

/// A targeted scenario: the controller, its keys and its accumulator, the
/// calls of the test in their order, and the calls nested in a line of
/// `Solo.debug` and in a window of a call. Every argument a seed would draw
/// is written here, and the rules of a job nest nothing, so the scenario
/// draws nothing.
final class _Script {
  _Script({
    required this.cores,
    this.cap,
    this.keys = const [],
    this.acc,
    required this.calls,
    this.lines = const {},
    this.windows = const {},
  });

  final List<String> cores;
  final int? cap;
  final List<String> keys;
  final _AccSetup? acc;
  final List<_Call> calls;

  /// A call nested in the line of an empty step, by its number among those
  /// lines of the log from 1.
  final Map<int, _Call> lines;

  /// A call nested in a window of a call (`line`, `fin`, `heard`), by its
  /// number among the windows of calls of the log from 1.
  final Map<int, _Call> windows;
}

/// The scripts of [targetedMutant], by name.
final _scripts = <String, _Script>{
  // A group of the pool waits for its debounce with a job of its key behind
  // it; the empty step of the pool says its line, and a cancel there unlinks
  // the group. The pump must come back: the pool no longer knows it is in
  // its step while it says the line.
  'lineKeepsStepping': _Script(
    cores: ['P'],
    cap: 2,
    keys: ['k1'],
    acc: _keyedDebounce,
    calls: [
      _addTo(),
      _enqueueIn('P', key: 'k1'),
      _flushAll,
      _endOf('j2'),
      _flushAll,
    ],
    lines: {1: _cancelOf('j1')},
  ),
  // The same group and job, and the cancel made by the test between two
  // flushes: the pump must come back.
  'noPumpOnUnlink': _Script(
    cores: ['P'],
    cap: 2,
    keys: ['k1'],
    acc: _keyedDebounce,
    calls: [
      _addTo(),
      _enqueueIn('P', key: 'k1'),
      _flushAll,
      _cancelOf('j1'),
      _flushAll,
      _endOf('j2'),
      _flushAll,
    ],
  ),
  // A drain whose pump stands: its only waiting job is a group waiting for
  // its debounce. A cancel of the group must bring the pump back, and the
  // pump ends the drain.
  'noPumpOnDrainDrop': _Script(
    cores: ['P'],
    cap: 2,
    acc: _AccSetup('P', null, 'debounce', 50, AccumulationPolicy.join, true),
    calls: [
      _addTo(),
      _flushAll,
      _closeWith(drain: true),
      _flushAll,
      _cancelOf('j1'),
      _flushAll,
    ],
  ),
  // A throttle group starts and its interval with it; the next group waits
  // for the interval and is cancelled. The interval runs on: a third group
  // waits for it too, until an elapse ends it.
  'dropStopsInterval': _Script(
    cores: ['P'],
    cap: 2,
    acc: _AccSetup('P', null, 'throttle', 50, AccumulationPolicy.join, true),
    calls: [
      _addTo(),
      _flushAll,
      _addTo(),
      _flushAll,
      _cancelOf('j2'),
      _addTo(),
      _flushAll,
      _endOf('j1'),
      _elapseFor(60),
      _endOf('j3'),
      _flushAll,
    ],
  ),
  // A debounce group waits behind a running job until its pause passes and
  // seals it. The next event makes a group of its own: a sealed group in the
  // queue takes no event.
  'joinSealed': _Script(
    cores: ['L'],
    acc: _AccSetup('L', null, 'debounce', 50, AccumulationPolicy.join, true),
    calls: [
      _enqueueIn('L'),
      _flushAll,
      _addTo(),
      _flushAll,
      _elapseFor(60),
      _addTo(),
      _endOf('j1'),
      _flushAll,
      _endOf('j2'),
      _elapseFor(60),
      _endOf('j3'),
      _flushAll,
    ],
  ),
  // A close that cancels while a job with `cancellable: false` runs: the
  // close must not ask it, and it ends done once its body returns.
  'closeIgnoresRefusal': _Script(
    cores: ['L'],
    calls: [
      _enqueueIn('L', cancellable: false),
      _flushAll,
      _closeWith(drain: false),
      _endOf('j1'),
      _flushAll,
    ],
  ),
  // A close that cancels while two jobs wait behind a running one; a call
  // from the fin of the first sees the second already out of the queue:
  // the close drops every waiting job before it says a line.
  'closeDropsAsItDrains': _Script(
    cores: ['L'],
    calls: [
      _enqueueIn('L'),
      _flushAll,
      _enqueueIn('L'),
      _enqueueIn('L'),
      _closeWith(drain: false),
      _endOf('j1'),
      _flushAll,
    ],
    windows: {5: _cancelOf('j2')},
  ),
  // A cancelAll over two waiting jobs; a job enqueued from the line of the
  // first removal is not one the cancelAll read, and it outlives it.
  'cancelAllLiveQueue': _Script(
    cores: ['L'],
    calls: [
      _enqueueIn('L'),
      _enqueueIn('L'),
      _cancelAllWith(force: false),
      _flushAll,
      _endOf('j3'),
      _flushAll,
    ],
    windows: {3: _enqueueIn('L')},
  ),
  // A keepLatest replaces a waiting job of its key; a keepLatest of the key
  // enqueued from the line of the replacement comes after the list of the
  // replacement, and the first replacement leaves it.
  'keepClearsAfterLine': _Script(
    cores: ['L'],
    keys: ['k1'],
    calls: [
      _enqueueIn('L'),
      _flushAll,
      _enqueueIn('L', key: 'k1', policy: Policy.keepLatest),
      _enqueueIn('L', key: 'k1', policy: Policy.keepLatest),
      _endOf('j1'),
      _flushAll,
      _endOf('j4'),
      _flushAll,
    ],
    windows: {3: _enqueueIn('L', key: 'k1', policy: Policy.keepLatest)},
  ),
  // A restart over a running root of its key; a cancel of the new job from
  // its line ends it before the restart asks the root, and the root is not
  // asked.
  'restartForEnded': _Script(
    cores: ['L'],
    keys: ['k1'],
    calls: [
      _enqueueIn('L', key: 'k1', policy: Policy.restart),
      _flushAll,
      _enqueueIn('L', key: 'k1', policy: Policy.restart),
      _endOf('j1'),
      _flushAll,
    ],
    windows: {2: _cancelOf('j2')},
  ),
  // A close that drains while a job runs and another waits; a close that
  // cancels from the line of the drain finds the controller draining, and
  // cancels the waiting job.
  'drainFlagAfterLine': _Script(
    cores: ['L'],
    calls: [
      _enqueueIn('L'),
      _flushAll,
      _enqueueIn('L'),
      _closeWith(drain: true),
      _endOf('j1'),
      _flushAll,
    ],
    windows: {3: _closeWith(drain: false)},
  ),
  // A cancelAll takes a running droppable job of its key and removes a
  // waiting one; a droppable job of the key from the line of the removal
  // finds the key held by the taken job, and is dropped as a duplicate.
  'claimVisible': _Script(
    cores: ['L'],
    keys: ['k1'],
    calls: [
      _enqueueIn('L', key: 'k1', policy: Policy.droppable),
      _flushAll,
      _enqueueIn('L'),
      _cancelAllWith(force: false),
      _endOf('j1'),
      _flushAll,
    ],
    windows: {3: _enqueueIn('L', key: 'k1', policy: Policy.droppable)},
  ),
  // A keepLatest takes the waiting job of its key it replaces; a cancel of
  // that job from the line of the replacement finds it taken, and leaves
  // it to the replacement.
  'claimDeferOff': _Script(
    cores: ['L'],
    keys: ['k1'],
    calls: [
      _enqueueIn('L', key: 'k1', policy: Policy.keepLatest),
      _enqueueIn('L', key: 'k1', policy: Policy.keepLatest),
      _flushAll,
      _endOf('j2'),
      _flushAll,
    ],
    windows: {2: _cancelOf('j1')},
  ),
  // A restart over a running root of its key; from its line a cancel of the
  // root and then one of the new job. The restart lets the root go with the
  // cancel it was asked for.
  'letGoDropsRequests': _Script(
    cores: ['L'],
    keys: ['k1'],
    calls: [
      _enqueueIn('L', key: 'k1', policy: Policy.restart),
      _flushAll,
      _enqueueIn('L', key: 'k1', policy: Policy.restart),
      _endOf('j1'),
      _flushAll,
    ],
    windows: {2: _both(_cancelOf('j1'), _cancelOf('j2'))},
  ),
};

/// An accumulator of the pool with the key `k1` and a debounce.
final _keyedDebounce = _AccSetup(
  'P',
  'k1',
  'debounce',
  50,
  AccumulationPolicy.join,
  true,
);

_Call _enqueueIn(
  String core, {
  String? key,
  Policy policy = Policy.sequential,
  bool cancellable = true,
  bool first = false,
  bool answer = true,
}) =>
    (run, from) => run._guard(
      'enqueue',
      () => run._enqueueWith(
        from,
        core: core,
        policy: policy,
        key: key,
        cancellable: cancellable,
        first: first,
        answer: answer,
      ),
    );

_Call _addTo({bool answer = true}) =>
    (run, from) => run._guard('add', () => run._add(from, () => answer));

_Call _cancelOf(String job) =>
    (run, from) =>
        run._guard('cancel', () => run._cancel(run._named(job), from));

_Call _endOf(String job) =>
    (run, from) => run._guard('end', () => run._end(run._named(job), from));

_Call _cancelAllWith({required bool force}) =>
    (run, from) => run._guard('cancelAll', () => run._cancelAll(force, from));

/// Two calls nested in one callback, [first] and then [second].
_Call _both(_Call first, _Call second) => (run, from) {
  first(run, from);
  second(run, from);
};

_Call _closeWith({required bool drain}) =>
    (run, from) => run._guard('close', () => run._close(drain, from));

void _flushAll(_Run run, String? from) => run._guard('flush', run._flush);

_Call _elapseFor(int ms) =>
    (run, from) => run._guard('elapse', () => run._elapse(ms));

/// The line of `Solo.debug` that a step of a core took nothing after.
const _emptyStep = ': queue has no ready jobs';

/// The policies by their names in the log.
const _pols = {
  Policy.sequential: 'seq',
  Policy.droppable: 'drop',
  Policy.keepLatest: 'keep',
  Policy.restart: 'restart',
};

/// The accumulation policies by their names in the log.
const _apols = {
  AccumulationPolicy.join: 'join',
  AccumulationPolicy.replace: 'replace',
  AccumulationPolicy.adjacent: 'adjacent',
};

/// The name of the one accumulator a scenario may have.
const _acc = 'a1';

enum _Move { enqueue, add, cancel, keep, end, cancelAll, close, flush, elapse }

/// A job of the scenario: its name in the log, the core it was made for,
/// the answer its `canStart` gives, the completer its body waits for, and
/// the accumulator whose group it is, if it is one.
final class _Entry {
  _Entry(this.name, this.core, {required this.answer, this.acc});

  final String name;
  final String core;
  final bool answer;
  final String? acc;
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

  /// Told of every job that has its outcome.
  void Function(Job<Object?> job)? finished;

  /// A write of the state from outside, which asks every `keepWhile`.
  void write() => externalSetState(currentState + 1);

  @override
  void onFinish(Job<Object?> job) => finished?.call(job);
}

/// The accumulator of a scenario, as the log names it: its core, its key,
/// its timing with the duration, its policy and `cancellable`.
final class _AccSetup {
  _AccSetup(this.core, this.key, this.time, this.ms, this.policy, this.cn);

  final String core;
  final String? key;

  /// `none`, `debounce`, `throttle` or `late`, a throttle that does not
  /// start at once.
  final String time;
  final int ms;
  final AccumulationPolicy policy;
  final bool cn;

  AccumulationTiming? get timing {
    final duration = Duration(milliseconds: ms);
    return switch (time) {
      'debounce' => AccumulationTiming.debounce(duration),
      'throttle' => AccumulationTiming.throttle(duration),
      'late' => AccumulationTiming.throttle(duration, startAtOnce: false),
      _ => null,
    };
  }

  Map<String, Object?> get log => {
    'core': core,
    'key': key ?? 'nokey',
    'time': time,
    'pol': _apols[policy],
    'cn': cn,
  };
}

/// One scenario on one controller under `fakeAsync`.
///
/// Every choice comes from [random], in the order the scenario makes it,
/// and looks at the code only as its input: which jobs there are, which
/// bodies began and have not had their `end`. So a seed gives the same log
/// every time. A targeted scenario makes no choice: its [script] names
/// every call with its arguments, and [random] is never asked.
///
/// A scenario has one accumulator or none. Its groups are jobs of the
/// scenario as well, named when `add` gives back a job the log does not
/// know yet; their rules are the accumulator's, one for every group.
final class _Run {
  _Run(this.name, this.random, this.size, this.inKeepWhile, [this.script]);

  final String name;
  final Random random;
  final ScenarioSize size;
  final void Function(void Function() writeState)? inKeepWhile;

  /// The targeted scenario this run plays, or null for a seed.
  final _Script? script;

  final journal = Journal();
  late final List<String> _cores;
  late final int? _cap;
  late final List<String> _keys;
  late final FakeAsync _async;
  late final _Lanes _ctl;
  late final _AccSetup? _setup;
  SoloAccumulator<int, void>? _accumulator;

  final _jobs = <_Entry>[];
  final _byName = <String, _Entry>{};
  final _byJob = Map<Job<Object?>, _Entry>.identity();

  /// The jobs whose `keepWhile` says no: one for the time of a `keep`.
  final _doomed = <String>{};

  /// Whether the `keepWhile` of the accumulator says no: for the time of a
  /// `keep` of the accumulator.
  var _accDoomed = false;

  /// The job whose `canStart` runs.
  _Entry? _window;

  /// The names given so far: a job is `j<n>`.
  var _names = 0;

  /// The name reserved for the group of the `add` under way.
  String? _adding;

  /// The job of the `add` under way, once the code has shown it.
  SoloJob<Object?>? _addJob;

  /// Whether the `add` under way came after a close: its job is refused.
  var _addRefused = false;

  /// The lines the log has so far.
  var _lines = 0;

  /// Whether a callback of the caller's code runs: no call nests in a
  /// nested call.
  var _inCallback = false;

  /// The windows of calls the log has so far.
  var _callWindows = 0;

  Map<String, Object?> go() {
    final script = this.script;
    var calls = 0;
    if (script != null) {
      _cores = script.cores;
      _cap = script.cap;
      _keys = script.keys;
      _setup = script.acc;
    } else {
      _cores = const [
        ['L'],
        ['P'],
        ['L', 'P'],
      ][random.nextInt(3)];
      _cap = _cores.contains('P') ? 2 + random.nextInt(2) : null;
      _keys = [for (var k = 1, n = random.nextInt(3); k <= n; k++) 'k$k'];
      final half = size.calls ~/ 2;
      calls = half + 1 + random.nextInt(size.calls - half);
      _setup = random.nextBool()
          ? _AccSetup(
              _any(_cores),
              _keys.isNotEmpty && random.nextBool() ? _any(_keys) : null,
              _any(const ['none', 'debounce', 'throttle', 'late']),
              10 * (1 + random.nextInt(5)),
              _any(AccumulationPolicy.values),
              random.nextInt(8) != 0,
            )
          : null;
    }
    final debug = Solo.debug;
    Solo.debug = _line;
    try {
      runZonedGuarded(
        () => fakeAsync((async) {
          _async = async;
          _ctl = _Lanes(_cores, _cap)..finished = _finished;
          _accumulate();
          if (script != null) {
            _playScript(script);
          } else {
            _play(calls);
          }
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
      accs: {if (_setup case final setup?) _acc: setup.log},
    );
  }

  /// Makes the accumulator of the scenario, if it has one.
  void _accumulate() {
    final setup = _setup;
    if (setup == null) return;
    _accumulator = _ctl.owners[setup.core]!.accumulate<int, int, void>(
      (ctx, value) {
        // The body of a group finds its completer through its own job.
        final entry = _byJob[ctx.job];
        if (entry == null) throw StateError('a group the log does not know');
        return _body(entry);
      },
      merge: (accumulated, incoming) => accumulated + incoming,
      key: setup.key,
      policy: setup.policy,
      timing: setup.timing,
      canStart: (state) => _groupCanStart(),
      keepWhile: (state) => _groupKeepWhile(),
      cancellable: setup.cn,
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

  void _playScript(_Script script) {
    for (final call in script.calls) {
      if (journal.isOver) return;
      call(this, null);
    }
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
    // An add under way has a name reserved for its group: a call in its
    // window makes no other job, which would take the next one.
    final making = _jobs.length < size.jobs && _adding == null;
    final adding = _setup != null;
    // A group with a timing waits for its timer, which only an elapse runs.
    final timed = _setup?.timing != null;
    final options = <(_Move, int)>[
      if (making) (_Move.enqueue, _closed ? 2 : (adding ? 5 : 10)),
      if (making && adding) (_Move.add, _closed ? 2 : 5),
      if (!nested) (_Move.flush, timed ? 4 : 8),
      if (!nested && timed) (_Move.elapse, 6),
      if (_endable.isNotEmpty) (_Move.end, 10),
      if (_jobs.isNotEmpty) (_Move.cancel, nested ? 6 : 3),
      // A keep nests only in the rules: the model does not let the line
      // doom a job.
      if (from != 'said' &&
          !_ctl.isFinished &&
          (_keepable.isNotEmpty || _accKeepable))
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

  void _call(_Move move, String? from) => _guard(move.name, () {
    switch (move) {
      case _Move.enqueue:
        _enqueue(from);
      case _Move.add:
        _add(from, () => random.nextInt(4) != 0);
      case _Move.cancel:
        _cancel(_any(_jobs), from);
      case _Move.keep:
        _keep(from);
      case _Move.end:
        _end(_any(_endable), from);
      case _Move.cancelAll:
        _cancelAll(random.nextBool(), from);
      case _Move.close:
        _close(random.nextBool(), from);
      case _Move.flush:
        _flush();
      case _Move.elapse:
        _elapse(10 * (1 + random.nextInt(6)));
    }
  });

  /// Runs a call; what it throws ends the log with `error`.
  void _guard(String what, void Function() call) {
    try {
      call();
    } on Object catch (error) {
      journal.error('$what: $error');
    }
  }

  /// The job of the scenario named [name].
  _Entry _named(String name) =>
      _byName[name] ?? (throw StateError('no job $name in the scenario'));

  void _cancel(_Entry target, String? from) {
    journal.call({'do': 'cancel', 'job': target.name}, from: from);
    unawaited(target.job.cancel());
    journal.ret(_snap(), from: from);
  }

  void _end(_Entry target, String? from) {
    target.body.complete();
    journal.call({'do': 'end', 'job': target.name}, from: from);
  }

  void _cancelAll(bool force, String? from) {
    journal.call({'do': 'cancelAll', 'force': force}, from: from);
    unawaited(_ctl.cancelAll(force: force));
    journal.ret(_snap(), from: from);
  }

  void _close(bool drain, String? from) {
    _closed = true;
    journal.call({
      'do': 'close',
      'mode': drain ? 'drain' : 'cancel',
    }, from: from);
    unawaited(
      _ctl.close(mode: drain ? SoloCloseMode.drain : SoloCloseMode.cancel),
    );
    journal.ret(_snap(), from: from);
  }

  void _flush() {
    journal.run({'do': 'flush'});
    _async.flushMicrotasks();
    journal.quiet(_snap());
  }

  void _elapse(int ms) {
    journal.run({'do': 'elapse', 'ms': ms});
    _async.elapse(Duration(milliseconds: ms));
    journal.quiet(_snap());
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
    _enqueueWith(
      from,
      core: core,
      policy: policy,
      key: key,
      cancellable: cancellable,
      first: first,
      answer: random.nextInt(4) != 0,
    );
  }

  void _enqueueWith(
    String? from, {
    required String core,
    required Policy policy,
    required String? key,
    required bool cancellable,
    required bool first,
    required bool answer,
  }) {
    final entry = _Entry(_newName(), core, answer: answer);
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
    _know(entry, job);
    journal.call({
      'do': 'enqueue',
      'job': entry.name,
      'core': core,
      'key': key ?? 'nokey',
      'pol': _pols[policy],
      'cn': cancellable,
      'first': first,
    }, from: from);
    final returned = owner.enqueueJob(job, first: first, policy: policy);
    journal.ret(_snap(), answer: {'job': _nameOf(returned)}, from: from);
  }

  /// The name of the next job: `j<n>`.
  String _newName() => 'j${++_names}';

  /// [entry] is the job [job] from now on, and its cancellation is heard.
  void _know(_Entry entry, SoloJob<void> job) {
    entry.job = job;
    _jobs.add(entry);
    _byName[entry.name] = entry;
    _byJob[job] = entry;
    job.whenCancelled((_) {
      // A job dropped before its start ends first, and is no window here.
      if (job.isRunning &&
          journal.heard(entry.name, done: _done(), back: _back())) {
        _inCallWindow('heard');
      }
    });
  }

  /// An event for the accumulator. What it got is read from the job `add`
  /// gave back: one the log knows is the group the event joined, a new one
  /// a group of its own or, cancelled as closed by a controller closed
  /// before the call, the refusal; a close nested in a window of the call
  /// cancels a group it took. [answer] is what the `canStart` of a new one
  /// says, asked only for a new one.
  ///
  /// The name of a new group is reserved before the call: the code may
  /// show the group before `add` returns it, in a `fin` or in the queue of
  /// a snapshot. A merge gives the name back.
  void _add(String? from, bool Function() answer) {
    final name = _newName();
    _adding = name;
    _addJob = null;
    _addRefused = _cl != 'open';
    final SoloJob<void> returned;
    try {
      journal.call({'do': 'add', 'acc': _acc}, from: from);
      returned = _accumulator!.add(1);
    } finally {
      _adding = null;
    }
    final known = _byJob[returned];
    if (known != null) {
      if (_names == int.parse(name.substring(1))) _names--;
      journal.ret(
        _snap(),
        answer: {'got': 'merge', 'group': known.name},
        from: from,
      );
      return;
    }
    final entry = _Entry(name, _setup!.core, answer: answer(), acc: _acc);
    _know(entry, returned);
    final outcome = returned.outcome;
    final refused =
        _addRefused &&
        outcome is Cancelled &&
        outcome.reason is ClosedCancelReason;
    journal.ret(
      _snap(),
      answer: {'got': refused ? 'refused' : 'new', 'job': name},
      from: from,
    );
  }

  /// Dooms one running job or the accumulator, writes the state and lets it
  /// go: the `keepWhile` says no to this write only.
  void _keep(String? from) {
    final jobs = _keepable;
    if (_accKeepable && (jobs.isEmpty || random.nextBool())) {
      _keepAcc(from);
    } else {
      _keepJob(_any(jobs), from);
    }
  }

  /// Dooms the accumulator: every group of it that runs.
  void _keepAcc(String? from) {
    // Named before the write: the cancellation it makes must not name the
    // groups it checks.
    final groups = [
      for (final e in _jobs)
        if (e.acc != null && journal.hasStarted(e.name) && !e.job.isFinished)
          e.name,
    ];
    journal.call({'do': 'keep', 'acc': _acc, 'jobs': groups}, from: from);
    _accDoomed = true;
    try {
      _ctl.write();
    } finally {
      _accDoomed = false;
    }
    journal.ret(_snap(), from: from);
  }

  /// Dooms the running job [target].
  void _keepJob(_Entry target, String? from) {
    journal.call({
      'do': 'keep',
      'job': target.name,
      'jobs': [target.name],
    }, from: from);
    _doomed.add(target.name);
    try {
      _ctl.write();
    } finally {
      _doomed.remove(target.name);
    }
    journal.ret(_snap(), from: from);
  }

  Future<void> _body(_Entry entry) async {
    journal.start(entry.name);
    await entry.body.future;
  }

  bool _canStart(_Entry entry) {
    journal.window(
      entry.name,
      entry.core,
      answer: entry.answer,
      done: _done(),
      back: _back(),
    );
    if (_inCallback || journal.isOver) return entry.answer;
    _window = entry;
    _inCallback = true;
    try {
      if (script == null && random.nextInt(5) == 0) _nest('window');
    } finally {
      _window = null;
      _inCallback = false;
    }
    return entry.answer;
  }

  bool _keepWhile(_Entry entry) {
    _inKeepWhile(entry.name);
    return !_doomed.contains(entry.name);
  }

  /// The `keepWhile` of the accumulator, one for all its groups.
  bool _groupKeepWhile() {
    _inKeepWhile(_acc);
    return !_accDoomed;
  }

  void _inKeepWhile(String of) {
    final hook = inKeepWhile;
    if (hook != null && !journal.isOver) {
      try {
        hook(_ctl.write);
      } on Object catch (error) {
        journal.error('keepWhile of $of: $error');
      }
    }
  }

  /// The `canStart` of the accumulator, one for all its groups: the group
  /// asked is the one out of the queue of its core and not running yet.
  bool _groupCanStart() {
    final queue = _ctl.owners[_setup!.core]!.queue.jobs.toList();
    final asked = [
      for (final e in _jobs)
        if (e.acc != null &&
            !e.job.isFinished &&
            !e.job.isRunning &&
            !queue.any((job) => identical(job, e.job)))
          e,
    ];
    if (asked.length != 1) {
      journal.error(
        'canStart of $_acc finds ${[for (final e in asked) e.name]} '
        'in its window',
      );
      return false;
    }
    return _canStart(asked.single);
  }

  /// `Solo.debug`: a line of a call, and the line of a step that took
  /// nothing, said by a core of this controller, with a call nested in it.
  void _line(String message) {
    if (!message.endsWith(_emptyStep)) {
      final kind = _kindOf(message);
      if (kind != null && journal.line(kind, done: _done(), back: _back())) {
        _inCallWindow('line');
      }
      return;
    }
    final core = message.substring(0, message.length - _emptyStep.length);
    if (!_cores.contains(core)) return;
    // Every line goes to the log: one the code said after a close that
    // cancels, where the model ends the pass without a line, makes the
    // check reject the log.
    journal.said(core, done: _done(), back: _back());
    _lines++;
    if (_inCallback || journal.isOver) return;
    _inCallback = true;
    try {
      final script = this.script;
      if (script != null) {
        script.lines[_lines]?.call(this, 'said');
      } else if (random.nextInt(2) == 0) {
        _nest('said');
      }
    } finally {
      _inCallback = false;
    }
  }

  /// The kind of the line [message] of a call, or null for a line that is
  /// no window of one. A line of a job carries its `toString`, which may
  /// hold `": "` too: the kind is read from the start and the end.
  String? _kindOf(String message) {
    var line = message;
    for (final core in _cores) {
      if (line.startsWith('$core: ')) {
        line = line.substring(core.length + 2);
        break;
      }
    }
    if (line.startsWith('enqueue ')) {
      return line.endsWith(': closed') || line.contains(' duplicate of ')
          ? 'refused'
          : 'enqueue';
    }
    if (line.startsWith('remove ')) {
      return line.endsWith(': not cancellable') ? 'refusal' : 'remove';
    }
    if (line.startsWith('restart: ')) return 'restart';
    if (const {
      'close',
      'close: draining',
      'close: the drain gives way',
    }.contains(line)) {
      return 'close';
    }
    if (line.startsWith('move ') && line.endsWith(' to the tail')) {
      return 'move';
    }
    return null;
  }

  /// `onFinish` of the controller: a job has its outcome. The job of the
  /// `add` under way the log does not know yet.
  void _finished(Job<Object?> job) {
    final String name;
    try {
      name = _nameOf(job);
    } on StateError catch (error) {
      journal.error('finished: ${error.message}');
      return;
    }
    if (journal.fin(name, done: _done(), back: _back())) {
      _inCallWindow('fin');
    }
  }

  /// The log took a window of a call, of [kind]: a call may be nested in it,
  /// by the script or by chance. The nested call is whole: the log takes
  /// none of its windows, so nothing nests in it.
  void _inCallWindow(String kind) {
    _callWindows++;
    if (journal.isOver) return;
    final script = this.script;
    if (script != null) {
      script.windows[_callWindows]?.call(this, kind);
    } else if (random.nextInt(4) == 0) {
      _nest(kind);
    }
  }

  /// The jobs with `end` in the log that are over now.
  List<String> _done() => [
    for (final name in journal.ended)
      if (_byName[name]!.job.isFinished) name,
  ];

  /// The jobs with `end` in the log that are not over yet and whose body
  /// has returned: the code asks their rules no more.
  List<String> _back() => [
    for (final name in journal.ended)
      if (_returned(_byName[name]!.job)) name,
  ];

  /// Whether [job] is not over and its body has returned. Read from the
  /// flag the code asks before its rules cancel: the future of the body
  /// completes a few microtasks before the flag is set.
  static bool _returned(SoloJob<void> job) {
    final core = job as JobBase<void>;
    // ignore: invalid_use_of_protected_member
    return !core.isFinished && core.bodyEnded;
  }

  /// The bodies that began and have had no `end`.
  List<_Entry> get _endable => [
    for (final e in _jobs)
      if (journal.hasStarted(e.name) && !journal.hasEnded(e.name)) e,
  ];

  /// The running jobs a `keep` may doom: not the one in the window and not
  /// a group, which only a keep of its accumulator dooms.
  List<_Entry> get _keepable => [
    for (final e in _jobs)
      if (e.acc == null &&
          journal.hasStarted(e.name) &&
          !e.job.isFinished &&
          !identical(e, _window))
        e,
  ];

  /// Whether a `keep` may doom the accumulator: a group of it has begun.
  bool get _accKeepable =>
      _setup != null &&
      _jobs.any((e) => e.acc != null && journal.hasStarted(e.name));

  /// The name of [job]. One the log does not know is the job of the `add`
  /// under way, under its reserved name: no other job is made meanwhile.
  String _nameOf(Job<Object?> job) {
    final entry = _byJob[job];
    if (entry != null) return entry.name;
    final adding = _adding;
    if (adding != null && (_addJob == null || identical(_addJob, job))) {
      _addJob = job as SoloJob<Object?>;
      return adding;
    }
    throw StateError('a job the log does not know: $job');
  }

  String get _cl => _ctl.isFinished
      ? 'closed'
      : _ctl.isDraining
      ? 'draining'
      : _ctl.isClosed
      ? 'cancelling'
      : 'open';

  Map<String, Object?> _snap() {
    final queues = {
      for (final id in _cores)
        id: [for (final job in _ctl.owners[id]!.queue.jobs) _nameOf(job)],
    };
    final jobs = {for (final e in _jobs) e.name: _record(e.name, e.job)};
    // The group of the `add` under way: shown in a queue, or ended in a
    // `fin`. A refused one the code has not shown is out of every queue and
    // not over yet.
    if (_adding case final name?) {
      if (_addJob case final job?) {
        jobs[name] = _record(name, job);
      } else if (_addRefused) {
        jobs[name] = {
          'st': 'out',
          'out': 'none',
          'why': null,
          'started': null,
          'taken': false,
        };
      }
    }
    return {'cl': _cl, 'queues': queues, 'jobs': jobs};
  }

  Map<String, Object?> _record(String name, SoloJob<Object?> job) {
    // A job over is done even in the snapshot of its own `canStart`.
    final String st;
    if (job.isFinished) {
      st = 'done';
    } else if (identical(job, _window?.job)) {
      // In its `canStart` the code holds the job off the queue and not
      // started: the stage is read from the job, not taken on trust.
      if (job.isRunning || job.isQueued) {
        throw StateError(
          '$name is in the window but '
          '${job.isRunning ? 'running' : 'queued'}',
        );
      }
      st = 'window';
    } else if (job.isRunning) {
      st = 'running';
    } else if (job.isQueued) {
      st = 'queued';
    } else {
      // Taken out of its queue by a call that has not ended it yet.
      st = 'out';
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
        throw StateError('$name failed: $error');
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
