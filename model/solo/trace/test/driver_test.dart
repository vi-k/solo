import 'dart:convert';
import 'dart:io';

import 'package:solo_trace/solo_trace.dart';
import 'package:test/test.dart';

import 'calls.dart';

typedef Event = Map<String, Object?>;

/// The calls of the test: without `in` outside a flush, with it nested.
const calls = {'enqueue', 'add', 'cancel', 'keep', 'end', 'cancelAll', 'close'};

/// The events only a flush or an elapse writes.
const inner = {'window', 'start', 'said'};

List<Event> eventsOf(Map<String, Object?> log) =>
    (log['events']! as List).cast<Event>();

Map<String, Object?> snapOf(Event e) => e['snap']! as Map<String, Object?>;

Map<String, Map<String, Object?>> recordsOf(Map<String, Object?> snap) =>
    (snap['jobs']! as Map).cast<String, Map<String, Object?>>();

/// The snapshot of the first event after [at] that has one.
Map<String, Object?>? nextSnap(List<Event> events, int at) {
  for (var n = at + 1; n < events.length; n++) {
    if (events[n].containsKey('snap')) return snapOf(events[n]);
  }
  return null;
}

void main() {
  final logs = <Map<String, Object?>>[];
  // Rare shapes need more seeds than the other tests.
  final wide = <Map<String, Object?>>[];

  setUpAll(() {
    for (var seed = 1; seed <= 300; seed++) {
      wide.add(runSeed(seed));
    }
    logs.addAll(wide.take(40));
  });

  test('a seed gives the same log twice', () {
    for (var seed = 1; seed <= 20; seed++) {
      expect(jsonEncode(runSeed(seed)), jsonEncode(runSeed(seed)));
    }
  });

  test('different seeds give different logs', () {
    final seen = {for (final log in logs) jsonEncode(log['events'])};
    expect(seen, hasLength(logs.length));
  });

  test('a scenario keeps to its size', () {
    for (final (size, maxCalls, maxJobs) in [
      (ScenarioSize.push, 30, 10),
      (ScenarioSize.full, 60, 16),
    ]) {
      var jobs = 0;
      for (var seed = 1; seed <= 20; seed++) {
        final log = runSeed(seed, size: size);
        final events = eventsOf(log);
        final outer = events.where(
          (e) =>
              !e.containsKey('in') &&
              (calls.contains(e['do']) || e['do'] == 'flush'),
        );
        expect(outer.length, lessThanOrEqualTo(maxCalls));
        expect((log['jobs']! as List).length, lessThanOrEqualTo(maxJobs));
        expect((log['keys']! as List).length, lessThanOrEqualTo(2));
        final cores = (log['cores']! as List).cast<Map<String, Object?>>();
        expect(cores.map((c) => c['id']).join(), isIn(['L', 'P', 'LP']));
        for (final core in cores.where((c) => c['id'] == 'P')) {
          expect(core['cap'], anyOf(2, 3));
        }
        jobs = (log['jobs']! as List).length > jobs
            ? (log['jobs']! as List).length
            : jobs;
      }
      expect(jobs, greaterThan(maxJobs ~/ 2), reason: '$size');
    }
  });

  test('every flush and elapse ends with quiet', () {
    var flushes = 0;
    for (final log in logs) {
      final events = eventsOf(log);
      Object? open;
      for (final (n, e) in events.indexed) {
        final kind = e['do'];
        final where = '${log['name']} event ${n + 1}';
        if (kind == 'flush' || kind == 'elapse') {
          expect(open, isNull, reason: where);
          open = kind;
          flushes++;
        } else if (kind == 'quiet') {
          expect(open, isNotNull, reason: where);
          open = null;
        } else if (calls.contains(kind) && !e.containsKey('in')) {
          expect(open, isNull, reason: where);
        } else if (inner.contains(kind)) {
          expect(open, isNotNull, reason: where);
        }
      }
      if (events.last['do'] != 'error') {
        expect(open, isNull, reason: '${log['name']} ends inside a $open');
      }
    }
    expect(flushes, greaterThan(logs.length));
  });

  test('every job a snapshot names is in jobs', () {
    for (final log in logs) {
      final jobs = (log['jobs']! as List).toSet();
      final created = <Object?>{};
      final rets = retsOf(log);
      for (final (n, e) in eventsOf(log).indexed) {
        for (final field in ['job', 'group']) {
          if (e[field] != null) expect(jobs, contains(e[field]));
        }
        if (e['do'] == 'enqueue') created.add(e['job']);
        // The group of an add, new or refused, is named by its ret, and a
        // call nested in a window of the add sees it already.
        if (e['do'] == 'add' && (rets[n]?['got'] ?? 'merge') != 'merge') {
          created.add(rets[n]!['job']);
        }
        if (!e.containsKey('snap')) continue;
        final snap = snapOf(e);
        final records = recordsOf(snap);
        // A snapshot names every job enqueued so far, and no other.
        expect(records.keys.toSet(), created);
        final queued = <Object?>[];
        for (final queue in (snap['queues']! as Map).values) {
          queued.addAll(queue as List);
        }
        expect(jobs, containsAll(queued));
        expect(queued.toSet(), {
          for (final MapEntry(:key, :value) in records.entries)
            if (value['st'] == 'queued') key,
        });
      }
    }
  });

  test('a window names the answer of canStart', () {
    final answers = <Object?>{};
    for (final log in logs) {
      final events = eventsOf(log);
      for (final (n, e) in events.indexed) {
        if (e['do'] != 'window') continue;
        final job = e['job'];
        // The next event of the pass, past the calls nested in the window.
        var next = n + 1;
        while (next < events.length && events[next].containsKey('in')) {
          next++;
        }
        if (next != n + 1 || next == events.length) continue;
        final after = events[next];
        if (after['do'] == 'error') continue;
        answers.add(e['answer']);
        if (e['answer'] == true) {
          expect(after, {'do': 'start', 'job': job});
        } else {
          expect(after['do'], isNot('start'));
          final record = recordsOf(nextSnap(events, n)!)[job]!;
          expect(record['why'], 'rules');
          expect(record['started'], false);
        }
      }
    }
    expect(answers, {true, false});
  });

  test('a window and a line name the ended jobs that are finished', () {
    var named = 0;
    for (final log in logs) {
      final events = eventsOf(log);
      final ended = <Object?>{};
      var last = <String, Map<String, Object?>>{};
      for (final (n, e) in events.indexed) {
        if (e['do'] == 'end') ended.add(e['job']);
        if (e.containsKey('snap')) last = recordsOf(snapOf(e));
        if (e['do'] != 'window' && e['do'] != 'said') continue;
        final done = (e['done']! as List).toSet();
        named += done.length;
        expect(ended, containsAll(done));
        // Finished before: finished still.
        for (final job in ended) {
          if (last[job]?['st'] == 'done') expect(done, contains(job));
        }
        // Named finished: finished after.
        final after = nextSnap(events, n);
        if (after == null) continue;
        for (final job in done) {
          expect(recordsOf(after)[job]!['st'], 'done');
        }
      }
    }
    expect(named, greaterThan(0));
  });

  test('a window and a line name the ended jobs still running '
      'whose body has returned', () {
    var named = 0;
    for (final log in wide) {
      final ended = <Object?>{};
      for (final e in eventsOf(log)) {
        if (e['do'] == 'end') ended.add(e['job']);
        if (e['do'] != 'window' && e['do'] != 'said') continue;
        final back = (e['back']! as List).toSet();
        named += back.length;
        expect(ended, containsAll(back));
        expect(back.intersection((e['done']! as List).toSet()), isEmpty);
      }
    }
    expect(named, greaterThan(0));
  });

  // The first full run had the old check reject four logs: a keep from a
  // window dooms a job whose body has returned, and the code cancels
  // nothing. Those seeds draw other logs now.
  test('a keep from a window spares a job the window names in back', () {
    var spared = 0;
    for (var seed = 1; seed <= 400; seed++) {
      final log = runSeed(seed, size: ScenarioSize.full);
      final events = eventsOf(log);
      for (final call in callsOf(log)) {
        final e = call.event;
        if (e['do'] != 'keep' || e['in'] != 'window') continue;
        final back = events[call.at - 1]['back']! as List;
        final records = recordsOf(call.after);
        // A job taken before the window stays taken.
        final before = recordsOf(call.before);
        for (final job in (e['jobs']! as List).where(back.contains)) {
          if (before[job]?['taken'] == true) continue;
          expect(records[job]!['taken'], isFalse, reason: 'seed-$seed $job');
          expect(records[job]!['out'], isNot('cancelled'));
          spared++;
        }
      }
    }
    expect(spared, greaterThan(0));
  });

  test('no keep after the controller is finished', () {
    var keeps = 0;
    var closed = 0;
    for (final log in logs) {
      Object? cl = 'open';
      for (final e in eventsOf(log)) {
        if (e['do'] == 'keep') {
          expect(cl, isNot('closed'), reason: '${log['name']}');
          keeps++;
        }
        if (e.containsKey('snap')) cl = snapOf(e)['cl'];
      }
      if (cl == 'closed') closed++;
    }
    expect(keeps, greaterThan(0));
    expect(closed, greaterThan(0));
  });

  // The pump of the code ends its step at a close that cancels, as the
  // model ends the pass, so no line comes after one; the closes that count
  // are those made from the window of the rules, inside a step.
  test('no line after a close that cancels', () {
    var cancelling = 0;
    for (final log in wide) {
      Object? cl = 'open';
      for (final e in eventsOf(log)) {
        if (e['do'] == 'said') {
          expect(
            cl,
            isNot(anyOf('cancelling', 'closed')),
            reason: '${log['name']}',
          );
        }
        if (e['do'] == 'close' &&
            e['mode'] == 'cancel' &&
            e['in'] == 'window') {
          cancelling++;
        }
        if (e.containsKey('snap')) cl = snapOf(e)['cl'];
      }
    }
    expect(cancelling, greaterThan(0));
  });

  test('a refused droppable duplicate returns the older job', () {
    var duplicates = 0;
    for (final log in logs) {
      // The core and the key of every job: a group of an accumulator has
      // those of its accumulator, and a duplicate may find it.
      final accs = (log['accs']! as Map).cast<String, Map<String, Object?>>();
      final enqueued = <Object?, Map<String, Object?>>{
        for (final MapEntry(:key, :value) in groupAccs(log).entries)
          key: accs[value]!,
        for (final e in eventsOf(log))
          if (e['do'] == 'enqueue') e['job']: e,
      };
      for (final call in callsOf(log)) {
        final e = call.event;
        final ret = call.ret;
        if (ret == null || e['do'] != 'enqueue') continue;
        final records = recordsOf(call.after);
        final job = e['job'];
        if (records[job]!['why'] != 'dup') {
          expect(ret['job'], job);
          continue;
        }
        duplicates++;
        expect(e['pol'], 'drop');
        final older = enqueued[ret['job']]!;
        expect(ret['job'], isNot(job));
        expect(older['core'], e['core']);
        expect(older['key'], e['key']);
        expect(records[ret['job']]!['out'], 'none');
      }
    }
    expect(duplicates, greaterThan(0));
  });

  test('why and started come only with a cancelled outcome', () {
    final whys = <Object?>{};
    for (final log in logs) {
      for (final e in eventsOf(log)) {
        if (!e.containsKey('snap')) continue;
        for (final record in recordsOf(snapOf(e)).values) {
          if (record['out'] == 'cancelled') {
            whys.add(record['why']);
            expect(record['started'], isA<bool>());
          } else {
            expect(record['why'], isNull);
            expect(record['started'], isNull);
          }
          if (record['taken'] == true) expect(record['st'], 'running');
          if (record['st'] == 'done') expect(record['out'], isNot('none'));
        }
      }
    }
    expect(whys, {'rules', 'closed', 'dup', 'replaced', 'manual'});
  });

  test('nested calls come from the callbacks of a pass and the windows of '
      'a call', () {
    final from = <Object?>{};
    for (final log in wide) {
      // The last callback that may have a call nested in it.
      Object? callback;
      for (final (n, e) in eventsOf(log).indexed) {
        if (e['do'] == 'ret') continue;
        final where = '${log['name']} event ${n + 1}';
        if (!e.containsKey('in')) {
          if (const {'window', 'said', ...callWindows}.contains(e['do'])) {
            callback = e['do'];
          }
          continue;
        }
        from.add(e['in']);
        expect(calls, contains(e['do']), reason: where);
        expect(e['in'], callback, reason: where);
      }
    }
    expect(from, {'window', 'said', 'line', 'fin', 'heard'});
  });

  test('a call nested in a window of a call is whole', () {
    final nested = <Object?, int>{};
    for (final log in wide) {
      final events = eventsOf(log);
      for (final (n, e) in events.indexed) {
        if (e['do'] == 'ret' || !callWindows.contains(e['in'])) continue;
        final where = '${log['name']} event ${n + 1}';
        nested[e['in']] = (nested[e['in']] ?? 0) + 1;
        // No window and no call in it: its ret comes right after it, from
        // the same window; an end has none.
        final next = n + 1 < events.length ? events[n + 1] : null;
        if (e['do'] == 'end') {
          expect(next?['in'], isNot(e['in']), reason: where);
        } else if (next?['do'] != 'error') {
          expect(next?['do'], 'ret', reason: where);
          expect(next?['in'], e['in'], reason: where);
        }
      }
    }
    expect(nested.keys.toSet(), {'line', 'fin', 'heard'});
  });

  test('a nested keep comes from the rules only', () {
    final from = <Object?, int>{};
    for (final log in wide) {
      for (final e in eventsOf(log)) {
        if (e['do'] == 'ret') continue;
        if (e.containsKey('in')) from[e['in']] = (from[e['in']] ?? 0) + 1;
        if (e['in'] == 'said') expect(e['do'], isNot('keep'));
      }
    }
    expect(from['said'], greaterThan(0));
  });

  test('a nested keep never dooms the job in the window', () {
    var keeps = 0;
    for (final log in wide) {
      Object? window;
      for (final e in eventsOf(log)) {
        if (e['do'] == 'window') window = e['job'];
        if (e['do'] != 'keep' || e['in'] != 'window') continue;
        keeps++;
        expect(e['job'], isNot(window), reason: '${log['name']}');
      }
    }
    expect(keeps, greaterThan(0));
  });

  test('a call nested in a window finds its job off every queue', () {
    var inside = 0;
    for (final log in wide) {
      final events = eventsOf(log);
      for (final call in callsOf(log)) {
        if (call.event['in'] != 'window' || call.ret == null) continue;
        final where = '${log['name']} event ${call.at + 1}';
        final job = events[call.at - 1]['job'];
        inside++;
        final snap = call.after;
        expect(
          recordsOf(snap)[job]!['st'],
          isIn(['window', 'done']),
          reason: where,
        );
        for (final queue in (snap['queues']! as Map).values) {
          expect(queue, isNot(contains(job)), reason: where);
        }
      }
      for (final e in eventsOf(log)) {
        if (e['do'] != 'error') continue;
        expect(e['message'], isNot(contains('in the window')));
      }
    }
    expect(inside, greaterThan(0));
  });

  test('almost every scenario lets the pump run', () {
    final idle = wide.where(
      (log) => !eventsOf(log).any((e) => e['do'] == 'window'),
    );
    expect(idle.length, lessThanOrEqualTo(wide.length ~/ 20));
  });

  test('a throwing nested call ends the log with an error event', () {
    var thrown = 0;
    for (var seed = 1; seed <= 20; seed++) {
      final events = eventsOf(
        runSeed(seed, inKeepWhile: (writeState) => writeState()),
      );
      final errors = events.where((e) => e['do'] == 'error');
      final window = events.indexWhere(
        (e) => e['do'] == 'window' && e['answer'] == true,
      );
      if (window < 0) {
        expect(errors, isEmpty);
        continue;
      }
      thrown++;
      expect(errors, hasLength(1));
      expect(events.last['do'], 'error');
      expect(events.last['message'], contains('keepWhile'));
      // Thrown in the keepWhile of that very job, right after its window:
      // in a call from the window, its windows and returns included.
      expect(
        events.sublist(window + 1, events.length - 1),
        everyElement(
          predicate<Event>(
            (e) => e.containsKey('in') || callWindows.contains(e['do']),
          ),
        ),
      );
    }
    expect(thrown, greaterThan(0));
  });

  test('seeds 1..20 nest calls in the rules and in the line', () {
    final nested = <Object?, int>{};
    for (var seed = 1; seed <= 20; seed++) {
      for (final e in eventsOf(runSeed(seed))) {
        if (e.containsKey('in') && e['do'] != 'ret') {
          nested[e['in']] = (nested[e['in']] ?? 0) + 1;
        }
      }
    }
    expect(nested['window'], greaterThan(0));
    expect(nested['said'], greaterThan(0));
  });

  test('a keepLatest over two waiting jobs of its key removes each', () {
    var seen = 0;
    for (final log in wide) {
      final made = madeOf(log);
      for (final call in callsOf(log)) {
        final e = call.event;
        if (e['do'] != 'enqueue' || e['pol'] != 'keep') continue;
        if (e.containsKey('in') || call.ret?['job'] != e['job']) continue;
        final queue = (call.before['queues']! as Map)[e['core']] as List? ?? [];
        final same = [
          for (final job in queue)
            if (made[job]!.key == e['key']) job,
        ];
        if (same.length != 2 || !same.every((job) => made[job]!.cn)) {
          continue;
        }
        seen++;
        expect(call.shown, [
          'line enqueue',
          'line remove',
          'fin ${same[0]}',
          'line remove',
          'fin ${same[1]}',
        ], reason: '${log['name']} event ${call.at + 1}');
      }
    }
    expect(seen, greaterThan(0));
  });

  test('a restart asks its running root before its line, '
      'unless the root refuses', () {
    var asked = 0;
    var refused = 0;
    for (final log in wide) {
      final made = madeOf(log);
      for (final call in callsOf(log)) {
        final e = call.event;
        if (e['do'] != 'enqueue' || e['pol'] != 'restart') continue;
        if (e.containsKey('in') || call.ret?['job'] != e['job']) continue;
        // A call nested in its windows may take the root first, and a
        // closed controller refuses the job before it asks the root.
        if (call.nests || call.shown.contains('line refused')) continue;
        final records = recordsOf(call.before);
        final roots = [
          for (final MapEntry(:key, :value) in records.entries)
            if (value['st'] == 'running' &&
                made[key]!.core == e['core'] &&
                made[key]!.key == e['key'])
              key,
        ];
        if (roots.length != 1) continue;
        final root = roots.single;
        final where = '${log['name']} event ${call.at + 1}';
        expect(call.shown.last, 'line restart', reason: where);
        if (!made[root]!.cn) {
          refused++;
          expect(call.shown, isNot(contains('heard $root')), reason: where);
        } else if (records[root]!['taken'] == false) {
          asked++;
          final shown = call.shown;
          expect(shown[shown.length - 2], 'heard $root', reason: where);
        }
      }
    }
    expect(asked, greaterThan(0));
    expect(refused, greaterThan(0));
  });

  test('a cancelAll asks every running cancellable job', () {
    var asked = 0;
    for (final log in wide) {
      final made = madeOf(log);
      for (final call in callsOf(log)) {
        if (call.event['do'] != 'cancelAll' || call.ret == null) continue;
        if (call.event.containsKey('in')) continue;
        for (final MapEntry(:key, :value) in recordsOf(call.before).entries) {
          if (value['st'] != 'running' || value['taken'] == true) continue;
          if (!made[key]!.cn) continue;
          asked++;
          expect(
            call.shown,
            contains('heard $key'),
            reason: '${log['name']} event ${call.at + 1}',
          );
        }
      }
    }
    expect(asked, greaterThan(0));
  });

  test('a cancel of a waiting job that may not be cancelled says so', () {
    var refused = 0;
    for (final log in wide) {
      final made = madeOf(log);
      for (final call in callsOf(log)) {
        final e = call.event;
        if (e['do'] != 'cancel' || call.ret == null) continue;
        if (e.containsKey('in')) continue;
        if (made[e['job']]!.cn) continue;
        if (recordsOf(call.before)[e['job']]!['st'] != 'queued') continue;
        refused++;
        expect(call.shown, [
          'line refusal',
        ], reason: '${log['name']} event ${call.at + 1}');
      }
    }
    expect(refused, greaterThan(0));
  });

  test('a close of an open controller says its line first', () {
    final modes = <Object?>{};
    for (final log in wide) {
      for (final call in callsOf(log)) {
        if (call.event['do'] != 'close' || call.ret == null) continue;
        if (call.event.containsKey('in')) continue;
        if (call.before['cl'] != 'open') continue;
        modes.add(call.event['mode']);
        expect(
          call.shown.first,
          'line close',
          reason: '${log['name']} event ${call.at + 1}',
        );
      }
    }
    expect(modes, {'drain', 'cancel'});
  });

  test('a line comes only inside a call, of a kind the check knows', () {
    final kinds = <Object?>{};
    for (final log in wide) {
      final inside = {
        for (final call in callsOf(log))
          for (final w in call.windows) identityHashCode(w),
      };
      for (final e in eventsOf(log)) {
        if (!callWindows.contains(e['do'])) continue;
        expect(inside, contains(identityHashCode(e)), reason: '${log['name']}');
        if (e['do'] == 'line') kinds.add(e['kind']);
      }
    }
    expect(kinds, {
      'enqueue',
      'refused',
      'remove',
      'refusal',
      'restart',
      'close',
      'move',
    });
  });

  test('every call of the test but end returns with a snapshot', () {
    for (final log in logs) {
      final events = eventsOf(log);
      for (final call in callsOf(log)) {
        expect(call.event.containsKey('snap'), isFalse);
        if (call.ret == null) {
          expect(events.last['do'], 'error', reason: '${log['name']}');
          continue;
        }
        expect(call.ret!['in'], call.event['in']);
        expect(call.ret!.containsKey('snap'), isTrue);
      }
    }
  });

  test('targeted scenarios are named by the mutations they catch', () {
    expect(targetedNames, targetedMutant.keys.toList());
    expect(() => runTargeted('no-such-scenario'), throwsArgumentError);
  });

  test('the command line writes a log for every seed', () async {
    final out = await Directory.systemTemp.createTemp('solo-trace-test-');
    addTearDown(() => out.delete(recursive: true));
    final seeds = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/generate.dart',
      '--seeds',
      '3..5,9',
      '--out',
      out.path,
    ]);
    expect(seeds.exitCode, 0, reason: '${seeds.stderr}');
    final names = [for (final f in out.listSync()) f.uri.pathSegments.last]
      ..sort();
    expect(names, ['seed-3.json', 'seed-4.json', 'seed-5.json', 'seed-9.json']);
    final written = File('${out.path}/seed-4.json').readAsStringSync();
    expect(jsonDecode(written), jsonDecode(jsonEncode(runSeed(4))));

    final all = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/generate.dart',
      '--targeted',
      'all',
      '--out',
      '${out.path}/targeted',
    ]);
    expect(all.exitCode, 0, reason: '${all.stderr}');

    final mutants = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/generate.dart',
      '--targeted-mutants',
    ]);
    expect(mutants.exitCode, 0, reason: '${mutants.stderr}');
    expect(jsonDecode(mutants.stdout as String), targetedMutant);

    final bad = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/generate.dart',
      '--seeds',
      '5..3',
      '--out',
      out.path,
    ]);
    expect(bad.exitCode, isNot(0));
  });
}
