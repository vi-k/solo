import 'dart:convert';
import 'dart:io';

import 'package:solo_trace/solo_trace.dart';
import 'package:test/test.dart';

typedef Event = Map<String, Object?>;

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
Set<Object?> groupsOf(Map<String, Object?> log) => {
  for (final e in eventsOf(log))
    if (e['do'] == 'add' && e['got'] == 'new') e['job'],
};

/// The key of every job of [log]: its own or that of its accumulator.
Map<Object?, Object?> keysOf(Map<String, Object?> log) {
  final accs = (log['accs']! as Map).cast<String, Map<String, Object?>>();
  return {
    for (final e in eventsOf(log))
      if (e['do'] == 'enqueue')
        e['job']: e['key']
      else if (e['do'] == 'add' && e['got'] != 'merge')
        e['job']: accs[e['acc']]!['key'],
  };
}

/// The distinct names of the mutations of the model.
Set<String> mutationNames() => {
  for (final line in File('../mutations.txt').readAsLinesSync())
    if (line.trim().isNotEmpty && !line.startsWith('#'))
      line.split(RegExp(r'\s+')).first,
};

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
  final after = recordsOf(snapOf(cancel));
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
      ]),
    );
    expect(targetedNames, unorderedEquals(targetedMutant.keys));
    expect(mutationNames(), hasLength(28));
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
    expect(events[said]['checked'], isTrue);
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
    expect(events[at + 1]['do'], 'flush');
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
    expect(snapOf(events[at])['cl'], 'draining');
    expect(events[at + 1]['do'], 'flush');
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
    final after = snapOf(events[at]);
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
    final added = events.indexWhere(
      (e) => e['do'] == 'add' && e['got'] == 'new',
      at,
    );
    expect(added, greaterThan(at));
    final third = events[added]['job'];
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
}
