import 'dart:convert';
import 'dart:io';

import 'package:solo_trace/solo_trace.dart';
import 'package:test/test.dart';

import 'calls.dart';

List<Event> eventsOf(Map<String, Object?> log) =>
    (log['events']! as List).cast<Event>();

Map<String, Object?> snapOf(Event e) => e['snap']! as Map<String, Object?>;

Map<String, Map<String, Object?>> recordsOf(Map<String, Object?> snap) =>
    (snap['jobs']! as Map).cast<String, Map<String, Object?>>();

Map<String, List<Object?>> queuesOf(Map<String, Object?> snap) =>
    (snap['queues']! as Map).cast<String, List<Object?>>();

/// The snapshot of the last event before [at] that has one.
Map<String, Object?> snapBefore(List<Event> events, int at) {
  for (var n = at - 1; n >= 0; n--) {
    if (events[n].containsKey('snap')) return snapOf(events[n]);
  }
  throw StateError('no snapshot before event ${at + 1}');
}

/// The index of the `quiet` that ends the flush or elapse open at [at].
int quietAfter(List<Event> events, int at) {
  final n = events.indexWhere((e) => e['do'] == 'quiet', at);
  if (n < 0) throw StateError('no quiet after event ${at + 1}');
  return n;
}

/// The groups of the accumulators of [log], in the order `add` made them.
Set<Object?> groupsOf(Map<String, Object?> log) => groupAccs(log).keys.toSet();

/// The key of every job of [log]: its own or that of its accumulator.
Map<Object?, Object?> keysOf(Map<String, Object?> log) => {
  for (final MapEntry(:key, :value) in madeOf(log).entries) key: value.key,
};

/// The distinct names of the mutations of the model.
Set<String> mutationNames() => {
  for (final line in File('../mutations.txt').readAsLinesSync())
    if (line.trim().isNotEmpty && !line.startsWith('#'))
      line.split(RegExp(r'\s+')).first,
};

/// The call of the first level of [log] that has a call nested in its
/// windows, the one nested call it has whose event is [nested], and the
/// window that call comes from.
({Call call, Event nested, Event window}) nestOf(
  Map<String, Object?> log,
  String nested,
) {
  final events = eventsOf(log);
  final call = callsOf(log).singleWhere((call) => call.nests);
  final at = events.indexWhere(
    (e) => e['do'] == nested && callWindows.contains(e['in']),
    call.at,
  );
  expect(at, greaterThan(call.at));
  final before = events
      .sublist(call.at, at)
      .lastWhere((e) => callWindows.contains(e['do']));
  expect(before['do'], events[at]['in']);
  return (call: call, nested: events[at], window: before);
}

/// The snapshot of the `ret` right after the nested call [nested] of [log].
Map<String, Map<String, Object?>> afterNested(
  Map<String, Object?> log,
  Event nested,
) {
  final events = eventsOf(log);
  final at = events.indexOf(nested);
  expect(events[at + 1]['do'], 'ret');
  return recordsOf(snapOf(events[at + 1]));
}

/// A cancel of a queued group of a pool with a job of its key queued right
/// behind it, the pump due by the cancel only: what the job behind is.
Object? unlinkedBehind(Map<String, Object?> log, int at) {
  final events = eventsOf(log);
  final cancel = events[at];
  final group = cancel['job'];
  expect(groupsOf(log), contains(group));
  final before = snapBefore(events, at);
  final queue = queuesOf(before)['P']!;
  expect(queue.first, group, reason: 'the group heads the queue of P');
  final keys = keysOf(log);
  expect(keys[group], isNot('nokey'));
  final behind = queue
      .skip(1)
      .firstWhere(
        (job) => keys[job] == keys[group],
        orElse: () => fail('no job of the key of $group queued behind it'),
      );
  final after = recordsOf(callAt(log, at).after);
  expect(after[group]!['out'], 'cancelled');
  expect(after[behind]!['st'], 'queued');
  return behind;
}

void main() {
  test('the targeted scenarios cover the narrow mutations', () {
    expect(
      targetedNames,
      containsAll([
        'lineKeepsStepping',
        'noPumpOnUnlink',
        'noPumpOnDrainDrop',
        'dropStopsInterval',
        'joinSealed',
        'closeDropsAsItDrains',
        'cancelAllLiveQueue',
        'keepClearsAfterLine',
        'restartForEnded',
        'drainFlagAfterLine',
        'claimVisible',
        'claimDeferOff',
        'letGoDropsRequests',
      ]),
    );
    expect(targetedNames, unorderedEquals(targetedMutant.keys));
    expect(mutationNames(), hasLength(36));
    expect(mutationNames(), containsAll(targetedMutant.values));
  });

  test('a targeted scenario is the same twice and runs to its end', () {
    for (final name in targetedNames) {
      final log = runTargeted(name);
      expect(log['name'], name);
      expect(jsonEncode(runTargeted(name)), jsonEncode(log), reason: name);
      final events = eventsOf(log);
      expect(events.where((e) => e['do'] == 'error'), isEmpty, reason: name);
      expect(events.last['do'], 'quiet', reason: name);
    }
  });

  test('an unknown name is refused', () {
    expect(() => runTargeted('seed-1'), throwsArgumentError);
  });

  // The line of a pool's empty step: a cancel in it unlinks a group waiting
  // for its timer with a job of its key behind it, and the pump comes back.
  test('lineKeepsStepping unlinks a candidate from the line', () {
    final log = runTargeted('lineKeepsStepping');
    final events = eventsOf(log);
    final at = events.indexWhere(
      (e) => e['do'] == 'cancel' && e['in'] == 'said',
    );
    expect(at, greaterThan(0));
    final said = events.lastIndexWhere((e) => e['do'] == 'said', at);
    expect(events[said]['core'], 'P');
    final behind = unlinkedBehind(log, at);
    final quiet = quietAfter(events, at);
    expect(events.sublist(at, quiet).where((e) => e['do'] == 'window'), [
      allOf(containsPair('job', behind), containsPair('core', 'P')),
    ]);
  });

  // The same unlink by the test, outside any pass.
  test('noPumpOnUnlink unlinks a candidate between two flushes', () {
    final log = runTargeted('noPumpOnUnlink');
    final events = eventsOf(log);
    final at = events.indexWhere(
      (e) => e['do'] == 'cancel' && !e.containsKey('in'),
    );
    expect(at, greaterThan(0));
    expect(events[at - 1]['do'], 'quiet', reason: 'the pump stands');
    final behind = unlinkedBehind(log, at);
    expect(events[callAt(log, at).retAt! + 1]['do'], 'flush');
    final quiet = quietAfter(events, at);
    expect(events.sublist(at, quiet).where((e) => e['do'] == 'window'), [
      containsPair('job', behind),
    ]);
  });

  // A drain whose pump stands with only a debounce group waiting; a cancel
  // of the group ends the drain in the next flush, with no window.
  test('noPumpOnDrainDrop drops the last waiting group of a drain', () {
    final log = runTargeted('noPumpOnDrainDrop');
    final events = eventsOf(log);
    final accs = (log['accs']! as Map).cast<String, Map<String, Object?>>();
    expect(accs.values.single['time'], 'debounce');
    final at = events.indexWhere(
      (e) => e['do'] == 'cancel' && !e.containsKey('in'),
    );
    expect(at, greaterThan(0));
    expect(events[at - 1]['do'], 'quiet', reason: 'the pump stands');
    final before = snapOf(events[at - 1]);
    expect(before['cl'], 'draining');
    final waiting = [for (final q in queuesOf(before).values) ...q];
    expect(waiting, [events[at]['job']]);
    expect(groupsOf(log), contains(events[at]['job']));
    final call = callAt(log, at);
    expect(call.after['cl'], 'draining');
    expect(events[call.retAt! + 1]['do'], 'flush');
    final quiet = quietAfter(events, at);
    expect(
      events.sublist(at, quiet).where((e) => e['do'] == 'window'),
      isEmpty,
    );
    expect(snapOf(events[quiet])['cl'], 'closed');
  });

  // A close that cancels while a job that refuses cancellation runs: the
  // close does not ask it, and it ends done.
  test('closeIgnoresRefusal closes over a running refusing job', () {
    final log = runTargeted('closeIgnoresRefusal');
    final events = eventsOf(log);
    final at = events.indexWhere(
      (e) => e['do'] == 'close' && e['mode'] == 'cancel',
    );
    expect(at, greaterThan(0));
    final refusing = {
      for (final e in events)
        if (e['do'] == 'enqueue' && e['cn'] == false) e['job'],
    };
    final before = recordsOf(snapBefore(events, at));
    final running = [
      for (final job in refusing)
        if (before[job]!['st'] == 'running') job,
    ];
    expect(running, isNotEmpty);
    final after = callAt(log, at).after;
    expect(after['cl'], 'cancelling');
    for (final job in running) {
      expect(recordsOf(after)[job]!['taken'], isFalse);
    }
    final last = snapOf(events.last);
    expect(last['cl'], 'closed');
    for (final job in running) {
      expect(recordsOf(last)[job]!['out'], 'done');
    }
  });

  // A throttle group runs and its interval with it; the next group waits for
  // the interval and is cancelled; a third one still waits for the same
  // interval, with no elapse since the start.
  test('dropStopsInterval drops a group in the interval of the last', () {
    final log = runTargeted('dropStopsInterval');
    final events = eventsOf(log);
    final accs = (log['accs']! as Map).cast<String, Map<String, Object?>>();
    expect(accs.values.single['time'], 'throttle');
    final groups = groupsOf(log);
    final started = events.indexWhere(
      (e) => e['do'] == 'start' && groups.contains(e['job']),
    );
    expect(started, greaterThan(0));
    final at = events.indexWhere(
      (e) => e['do'] == 'cancel' && !e.containsKey('in'),
      started,
    );
    expect(at, greaterThan(started));
    final dropped = events[at]['job'];
    expect(groups, contains(dropped));
    expect(recordsOf(snapBefore(events, at))[dropped]!['st'], 'queued');
    final add = callsOf(log).firstWhere(
      (call) =>
          call.at > at &&
          call.event['do'] == 'add' &&
          call.ret?['got'] == 'new',
    );
    final added = add.retAt!;
    final third = add.ret!['job'];
    expect(events[added + 1]['do'], 'flush');
    final quiet = quietAfter(events, added);
    final pass = events.sublist(added + 1, quiet);
    // No `said` is required of this pass: the pool says its line for the
    // waiting group once (`saidWaiting`), and it may have said it already.
    expect(pass.where((e) => e['do'] == 'window'), isEmpty);
    expect(recordsOf(snapOf(events[quiet]))[third]!['st'], 'queued');
    expect(
      events.sublist(started, quiet).where((e) => e['do'] == 'elapse'),
      isEmpty,
    );
  });

  // A close that cancels drops both waiting jobs before its first fin: a
  // call from the fin of the first sees the second out of the queue.
  test('closeDropsAsItDrains calls from the fin of the first dropped', () {
    final log = runTargeted('closeDropsAsItDrains');
    final nest = nestOf(log, 'cancel');
    expect(nest.call.event, containsPair('mode', 'cancel'));
    expect(nest.window, containsPair('do', 'fin'));
    final records = afterNested(log, nest.nested);
    expect(records[nest.window['job']]!['out'], 'cancelled');
    final second = records.entries.singleWhere((e) => e.value['st'] == 'out');
    expect(second.value['out'], 'none');
  });

  // A job enqueued from the line of a removal of cancelAll outlives it.
  test('cancelAllLiveQueue enqueues from the line of a removal', () {
    final log = runTargeted('cancelAllLiveQueue');
    final nest = nestOf(log, 'enqueue');
    expect(nest.call.event['do'], 'cancelAll');
    expect(nest.window, containsPair('kind', 'remove'));
    final job = nest.nested['job'];
    expect(recordsOf(nest.call.after)[job]!['st'], 'queued');
    expect(nest.call.shown.where((w) => w == 'line remove'), hasLength(2));
  });

  // A keepLatest of the key enqueued from the line of a replacement is not
  // one the replacement collected.
  test('keepClearsAfterLine enqueues a keepLatest from the line of a '
      'replacement', () {
    final log = runTargeted('keepClearsAfterLine');
    final nest = nestOf(log, 'enqueue');
    expect(nest.call.event, containsPair('pol', 'keep'));
    expect(nest.nested, containsPair('pol', 'keep'));
    expect(nest.nested['key'], nest.call.event['key']);
    expect(nest.window, containsPair('kind', 'enqueue'));
    expect(nest.call.shown, contains('line remove'));
    expect(recordsOf(nest.call.after)[nest.nested['job']]!['st'], 'queued');
  });

  // A restart whose new job is cancelled from its line asks no root.
  test('restartForEnded cancels the new job from the line of a restart', () {
    final log = runTargeted('restartForEnded');
    final nest = nestOf(log, 'cancel');
    expect(nest.call.event, containsPair('pol', 'restart'));
    expect(nest.nested['job'], nest.call.event['job']);
    expect(nest.window, containsPair('kind', 'enqueue'));
    expect(nest.call.shown, ['line enqueue']);
    final records = recordsOf(nest.call.after);
    final root = records.entries.singleWhere((e) => e.value['st'] == 'running');
    expect(root.value['taken'], isFalse);
  });

  // A close that cancels from the line of a drain cancels the waiting job.
  test('drainFlagAfterLine closes from the line of a drain', () {
    final log = runTargeted('drainFlagAfterLine');
    final nest = nestOf(log, 'close');
    expect(nest.call.event, containsPair('mode', 'drain'));
    expect(nest.nested, containsPair('mode', 'cancel'));
    expect(nest.window, containsPair('kind', 'close'));
    final after = nest.call.after;
    expect(after['cl'], 'cancelling');
    expect(
      recordsOf(after).values.where((r) => r['why'] == 'closed'),
      hasLength(1),
    );
  });

  // A droppable job of the key of a job cancelAll took, from the line of a
  // removal, finds the key free.
  test('claimVisible enqueues a droppable from the line of a removal', () {
    final log = runTargeted('claimVisible');
    final nest = nestOf(log, 'enqueue');
    expect(nest.call.event['do'], 'cancelAll');
    expect(nest.nested, containsPair('pol', 'drop'));
    expect(nest.window, containsPair('kind', 'remove'));
    final records = recordsOf(nest.call.after);
    final taken = records.entries.singleWhere((e) => e.value['taken'] == true);
    expect(keysOf(log)[taken.key], nest.nested['key']);
    expect(records[nest.nested['job']]!['st'], 'queued');
  });

  // A cancel of the job a replacement removes, from the line of the
  // replacement, is left to it.
  test('claimDeferOff cancels a replaced job from the line of the '
      'replacement', () {
    final log = runTargeted('claimDeferOff');
    final nest = nestOf(log, 'cancel');
    expect(nest.call.event, containsPair('pol', 'keep'));
    expect(nest.window, containsPair('kind', 'enqueue'));
    final job = nest.nested['job'];
    expect(afterNested(log, nest.nested)[job]!['st'], 'queued');
    expect(recordsOf(nest.call.after)[job]!['why'], 'replaced');
  });

  // A cancel of the root and then of the new job, from the line of a
  // restart: the root is let go taken.
  test('letGoDropsRequests cancels the root and the new job from the line '
      'of a restart', () {
    final log = runTargeted('letGoDropsRequests');
    final nest = nestOf(log, 'cancel');
    expect(nest.call.event, containsPair('pol', 'restart'));
    expect(nest.window, containsPair('kind', 'enqueue'));
    final root = nest.nested['job'];
    expect(root, isNot(nest.call.event['job']));
    expect(nest.call.nested.where((e) => e['do'] == 'cancel'), [
      containsPair('job', root),
      containsPair('job', nest.call.event['job']),
    ]);
    expect(recordsOf(nest.call.after)[root]!['taken'], isTrue);
  });

  // An event after the pause of a debounce group still queued behind a
  // running job makes a group of its own: the sealed group takes no event.
  test('joinSealed makes a new group after the pause of a queued one', () {
    final log = runTargeted('joinSealed');
    final adds = [
      for (final call in callsOf(log))
        if (call.event['do'] == 'add') call,
    ];
    expect(adds, hasLength(2));
    final first = adds.first.ret!['job'];
    expect(adds.last.ret, containsPair('got', 'new'));
    expect(adds.last.ret!['job'], isNot(first));
    expect(recordsOf(adds.last.after)[first]!['st'], 'queued');
    final pause = eventsOf(log).indexWhere((e) => e['do'] == 'elapse');
    expect(pause, inInclusiveRange(adds.first.at, adds.last.at));
  });
}
