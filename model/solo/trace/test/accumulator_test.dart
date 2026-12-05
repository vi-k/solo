import 'dart:convert';

import 'package:solo_trace/solo_trace.dart';
import 'package:test/test.dart';

import 'calls.dart';

typedef Event = Map<String, Object?>;

List<Event> eventsOf(Map<String, Object?> log) =>
    (log['events']! as List).cast<Event>();

Map<String, Object?> snapOf(Event e) => e['snap']! as Map<String, Object?>;

Map<String, Map<String, Object?>> recordsOf(Map<String, Object?> snap) =>
    (snap['jobs']! as Map).cast<String, Map<String, Object?>>();

Map<String, Map<String, Object?>> accsOf(Map<String, Object?> log) =>
    (log['accs']! as Map).cast<String, Map<String, Object?>>();

List<Object?> queueOf(Map<String, Object?> snap, Object? core) =>
    ((snap['queues']! as Map)[core]! as List).cast<Object?>();

/// The snapshot of the last event before [at] that has one.
Map<String, Object?>? lastSnap(List<Event> events, int at) {
  for (var n = at - 1; n >= 0; n--) {
    if (events[n].containsKey('snap')) return snapOf(events[n]);
  }
  return null;
}

/// The groups of every accumulator of [log]: the jobs its `add` made.
Map<Object?, Set<Object?>> groupsOf(Map<String, Object?> log) {
  final groups = {for (final acc in accsOf(log).keys) acc: <Object?>{}};
  for (final MapEntry(:key, :value) in groupAccs(log).entries) {
    groups[value]!.add(key);
  }
  return groups;
}

void main() {
  // Scenarios with an accumulator out of seeds 1..300: some shapes are rare.
  final wide = <Map<String, Object?>>[];

  setUpAll(() {
    for (var seed = 1; seed <= 300; seed++) {
      final log = runSeed(seed);
      if (accsOf(log).isNotEmpty) wide.add(log);
    }
  });

  test('a scenario has one accumulator at most, as the log names it', () {
    const times = {'none', 'debounce', 'throttle', 'late'};
    final seen = <String, Set<Object?>>{};
    for (final log in wide) {
      final accs = accsOf(log);
      expect(accs.keys, ['a1']);
      final acc = accs['a1']!;
      final cores = [for (final c in log['cores']! as List) (c as Map)['id']];
      expect(cores, contains(acc['core']));
      expect([...log['keys']! as List, 'nokey'], contains(acc['key']));
      expect(times, contains(acc['time']));
      expect({'join', 'replace', 'adjacent'}, contains(acc['pol']));
      expect(acc['cn'], isA<bool>());
      for (final field in ['core', 'key', 'time', 'pol', 'cn']) {
        (seen[field] ??= {}).add(acc[field]);
      }
      for (final e in eventsOf(log)) {
        if (e['do'] != 'elapse') continue;
        expect(acc['time'], isNot('none'), reason: '${log['name']}');
        expect([10, 20, 30, 40, 50, 60], contains(e['ms']));
      }
    }
    expect(seen['time'], times);
    expect(seen['pol'], {'join', 'replace', 'adjacent'});
    expect(seen['cn'], {true, false});
    expect(seen['key'], contains('nokey'));
    expect(seen['key']!.length, greaterThan(1));
    expect(seen['core'], {'L', 'P'});
    expect(wide.length, greaterThan(100));
  });

  test('add after close is refused', () {
    final outcomes = <Object?, int>{};
    for (final log in wide) {
      String? closed;
      final events = eventsOf(log);
      final rets = retsOf(log);
      var seen = 0;
      for (final call in callsOf(log)) {
        final e = call.event;
        // Every close before the add, a nested one too.
        for (final before in events.sublist(seen, call.at + 1)) {
          if (before['do'] != 'close') continue;
          // A close that cancels wins over a drain, before it or after.
          closed = closed == 'cancel' ? 'cancel' : before['mode']! as String;
        }
        seen = call.at + 1;
        if (e['do'] != 'add') continue;
        final ret = call.ret;
        if (ret == null) continue;
        outcomes[ret['got']] = (outcomes[ret['got']] ?? 0) + 1;
        // The jobs made before the call, nested calls too: a refused group
        // takes the next name.
        var made = 1;
        for (final (n, before) in events.take(call.at).indexed) {
          if (before['do'] == 'enqueue') made++;
          if (before['do'] == 'add' &&
              (rets[n]?['got'] ?? 'merge') != 'merge') {
            made++;
          }
        }
        final where = '${log['name']} event ${call.at + 1}';
        if (closed == null) {
          expect(ret['got'], isNot('refused'), reason: where);
          continue;
        }
        expect(ret['got'], 'refused', reason: where);
        expect(ret['job'], 'j$made', reason: where);
        expect(call.shown, ['line refused', 'fin j$made'], reason: where);
        final snap = call.after;
        final record = recordsOf(snap)[ret['job']]!;
        expect(record, {
          'st': 'done',
          'out': 'cancelled',
          'why': 'closed',
          'started': false,
          'taken': false,
        }, reason: where);
        expect(
          snap['cl'],
          isIn(
            closed == 'drain'
                ? ['draining', 'closed']
                : ['cancelling', 'closed'],
          ),
          reason: where,
        );
      }
    }
    expect(outcomes.keys.toSet(), {'new', 'merge', 'refused'});
  });

  test('a merge names the waiting group', () {
    final pols = <Object?>{};
    for (final log in wide) {
      final acc = accsOf(log)['a1']!;
      final groups = groupAccs(log).keys.toSet();
      for (final call in callsOf(log)) {
        final e = call.event;
        final ret = call.ret;
        if (e['do'] != 'add' || ret == null) continue;
        final where = '${log['name']} event ${call.at + 1}';
        if (ret['got'] != 'merge') continue;
        expect(ret.containsKey('job'), isFalse, reason: where);
        final group = ret['group'];
        expect(groups, contains(group), reason: where);
        // A call nested in its windows may take the group after the merge.
        if (call.nests) continue;
        final after = call.after;
        expect(recordsOf(after)[group]!['st'], 'queued', reason: where);
        // Only a call of the test has the state before it in a snapshot.
        if (e.containsKey('in')) continue;
        final before = call.before;
        final queue = queueOf(before, acc['core']);
        expect(recordsOf(before)[group]!['st'], 'queued', reason: where);
        final made = groups.where(recordsOf(before).containsKey).toSet();
        if (acc['pol'] == 'adjacent') {
          expect(queue.last, group, reason: where);
        } else {
          expect(queue.lastWhere(made.contains), group, reason: where);
        }
        if (acc['pol'] == 'replace') {
          expect(queueOf(after, acc['core']), [
            ...queue.where((j) => j != group),
            group,
          ], reason: where);
        } else {
          expect(queueOf(after, acc['core']), queue, reason: where);
        }
        pols.add(acc['pol']);
      }
    }
    expect(pols, {'join', 'replace', 'adjacent'});
  });

  test('keep of an accumulator names the accumulator and every running '
      'group', () {
    var named = 0;
    var outer = 0;
    for (final log in wide) {
      final groups = groupsOf(log);
      final all = {for (final g in groups.values) ...g};
      for (final call in callsOf(log)) {
        final e = call.event;
        if (e['do'] != 'keep' || call.ret == null) continue;
        final where = '${log['name']} event ${call.at + 1}';
        if (e.containsKey('job')) {
          // The target of a keep of a job is never a group.
          expect(all, isNot(contains(e['job'])), reason: where);
          continue;
        }
        expect(e['acc'], 'a1', reason: where);
        final jobs = (e['jobs']! as List).cast<Object?>();
        expect(jobs.toSet(), hasLength(jobs.length), reason: where);
        expect(groups['a1'], containsAll(jobs), reason: where);
        named += jobs.length;
        for (final job in jobs) {
          final record = recordsOf(call.after)[job]!;
          if (record['st'] == 'running') {
            expect(record['taken'], true, reason: where);
          } else {
            expect(record['why'], 'rules', reason: where);
            expect(record['started'], true, reason: where);
          }
        }
        if (e.containsKey('in')) continue;
        outer++;
        final before = recordsOf(call.before);
        expect(jobs.toSet(), {
          for (final g in groups['a1']!)
            if (before[g]?['st'] == 'running') g,
        }, reason: where);
      }
    }
    expect(named, greaterThan(0));
    expect(outer, greaterThan(0));
  });

  test('the window of a group names the group out of the queue', () {
    var windows = 0;
    var inside = 0;
    for (final log in wide) {
      final events = eventsOf(log);
      final acc = accsOf(log)['a1']!;
      final groups = groupsOf(log)['a1']!;
      final calls = {for (final call in callsOf(log)) call.at: call};
      for (final (n, e) in events.indexed) {
        if (e['do'] != 'window' || !groups.contains(e['job'])) continue;
        final where = '${log['name']} event ${n + 1}';
        final job = e['job'];
        windows++;
        expect(e['core'], acc['core'], reason: where);
        final before = lastSnap(events, n)!;
        expect(recordsOf(before)[job]!['st'], 'queued', reason: where);
        expect(queueOf(before, acc['core']), contains(job), reason: where);
        final next = events[n + 1];
        if (next.containsKey('in')) {
          final call = calls[n + 1];
          if (call?.ret == null) continue;
          inside++;
          final snap = call!.after;
          expect(recordsOf(snap)[job]!['st'], isIn(['window', 'done']));
          for (final queue in (snap['queues']! as Map).values) {
            expect(queue, isNot(contains(job)), reason: where);
          }
        } else if (e['answer'] == true && next['do'] != 'error') {
          expect(next, {'do': 'start', 'job': job}, reason: where);
        }
      }
    }
    expect(windows, greaterThan(0));
    expect(inside, greaterThan(0));
  });

  test('seeds 1..20 with an accumulator give the same log twice', () {
    var accs = 0;
    var adds = 0;
    var elapses = 0;
    for (var seed = 1; seed <= 20; seed++) {
      final log = runSeed(seed);
      expect(jsonEncode(log), jsonEncode(runSeed(seed)), reason: 'seed $seed');
      if (accsOf(log).isEmpty) continue;
      accs++;
      for (final e in eventsOf(log)) {
        if (e['do'] == 'add') adds++;
        if (e['do'] == 'elapse') elapses++;
      }
    }
    expect(accs, greaterThan(0));
    expect(adds, greaterThan(0));
    expect(elapses, greaterThan(0));
  });
}
