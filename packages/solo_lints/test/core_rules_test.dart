// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:solo_lints/solo_lints.dart';
import 'package:solo_lints/src/context.dart' show heldConditionsRead;
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/recording_registry.dart';
import 'support/rule_base.dart';

/// What [SoloLintsPlugin] registers: the rules of the core here are those a
/// user of solo_lints gets, with what solo_lints tells them about solo.
RecordingRegistry _registered() {
  final registry = RecordingRegistry();
  SoloLintsPlugin().register(registry);
  return registry;
}

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(BareAwaitOnSoloTest);
    defineReflectiveTests(DiscardedOutcomeOnSoloTest);
    defineReflectiveTests(CtxInCleanupOnSoloTest);
    defineReflectiveTests(CatchWithoutCheckOnSoloTest);
    defineReflectiveTests(OutcomeAfterAwaitOnSoloTest);
  });
}

/// The wait of an action that returns the outcome of either queue.
const _either =
    'await [[ctx.join(() {\n'
    '      if (mine) return sync(5).done;\n'
    '      return other.sync(6).done;\n'
    '    })]]';

/// `bare_await`: `await_own_queue` reports the waits for the own queue and
/// the own lane.
@reflectiveTest
class BareAwaitOnSoloTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('bare_await');

  // A chain of conditions held in final variables, each picking between the
  // two before it, is asked about once per variable: taken apart anew at each
  // name, the conditions read would grow by half at every level. Task 39 of
  // the tracker.
  Future<void> test_chain_of_held_conditions() async {
    const depth = 24;
    final code = StringBuffer('''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> run(List<bool> flags, Future<void> f0, Future<void> f1) =>
      enqueue<int, void>((ctx) async {
''');
    for (var i = 2; i <= depth; i++) {
      code.writeln('        final f$i = flags[$i] ? f${i - 1} : f${i - 2};');
    }
    code.write('''
        await f$depth;
      });
}
''');
    final before = heldConditionsRead;
    await assertAt(code.toString(), ['await']);
    expect(heldConditionsRead - before, lessThan(8 * depth));
  }

  // A condition waited for, held in a final variable, handed back by a
  // cleanup or picking an action: await_own_queue reports a branch of it,
  // so this rule keeps quiet. Task 34 of the tracker.
  Future<void> test_own_queue_in_a_condition() => assertAt('''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  var flag = false;

  Job<void> save(int n) => enqueue<int, void>((ctx) async {});

  Job<void> run() => enqueue<int, void>((ctx) async {
    await (flag ? save(1).done : save(2).done);
    final task = flag ? save(3).done : save(4).done;
    await task;
    ctx.onDispose(() => flag ? save(5).done : save(6).done);
    await ctx.join(flag ? () => save(7).done : () => save(8).done);
  });
}
''', []);

  Future<void> test_own_queue() => assertAt(_ownQueue, []);

  // A future of a job queued before the body is no wait for the own queue:
  // the group holding it with work of another kind is a bare wait. Task 23
  // of the tracker.
  Future<void> test_group_with_a_job_queued_before() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> run(Future<int> remote) {
    final early = sync(1).value;
    return enqueue<int, void>((ctx) async {
      final both = Future.wait([early, remote]);
      await both;
    });
  }
}
''',
    ['[[await]] both'],
  );

  // A group with a job of the own queue in a body queued on another
  // controller waits for no own queue: bare_await reports it, also under a
  // second name. Task 23 of the tracker, round 2 of its review.
  Future<void> test_group_in_a_body_of_another_controller() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  late final Syncer other;

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> run(Future<int> remote) => other.enqueue<int, void>((ctx) async {
    final both = Future.wait([sync(1).value, remote]);
    final b = both;
    await b;
    await Future.wait([sync(2).value, remote]);
  });
}
''',
    ['[[await]] b', '[[await]] Future.wait'],
  );

  // An element of a group under `if` or `for` is an element too. Task 23 of
  // the tracker, round 3 of its review.
  Future<void> test_group_with_if_and_for_in_a_body_of_another_controller() =>
      assertAt(
        '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  late final Syncer other;

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> run(Future<int> remote, bool flag) =>
      other.enqueue<int, void>((ctx) async {
        final both = Future.wait([if (flag) sync(1).value, remote]);
        final alias = both;
        await alias;
        await Future.wait([for (var i = 0; i < 2; i++) sync(i).value, remote]);
      });
}
''',
        ['[[await]] alias', '[[await]] Future.wait'],
      );

  // A group held in a variable of the parent and waited for in its child is
  // taken apart too: the child is in the parent's job, and await_own_queue
  // reports the future of the own queue in the group. Tasks 23 and 24 of the
  // tracker.
  Future<void> test_group_held_by_the_parent() => assertAt('''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> run() => enqueue<int, void>((ctx) async {
    final future = sync(1).value;
    final group = Future.wait([sync(2).value]);
    await ctx.run(ctx.child<void>((child) async {
      await sync(3).value;
      await future;
      await group;
    }));
  });
}
''', []);

  // Only the wait for the other lane is left: it is no deadlock, and the
  // cancellation of the job does not reach it.
  Future<void> test_lanes() => assertAt(_lanes, ['[[await]] reload()']);

  // A body queued in a lane of another controller is not this one's:
  // await_own_queue does not report it, so bare_await does.
  Future<void> test_close_from_a_lane_of_another_controller() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  late final Feed other;

  Job<void> relay() => other._likes.enqueue<int, void>((ctx) async {
    await close();
  });
}
''',
    ['[[await]] close()'],
  );

  // A wait for the own queue of a Solo is left to await_own_queue only where
  // it reports it, from a body queued here: from a body of another
  // controller or of a core job, bare_await reports it. Task 30 of the
  // tracker; 0.2.0 left it alone in any body. A body given to enqueue here
  // that types its context as a JobContext is queued here: task 35.
  Future<void> test_own_queue_from_bodies_not_queued_here() =>
      assertAt(_ownQueueElsewhere, ['[[await]] close()', '[[await]] close()']);

  // From a body of another controller a job of the own queue is reported
  // however it is waited: through its value, and through a done held in a
  // variable.
  Future<void> test_own_job_waited_from_another_controller() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {});

  Job<void> relay() => other.enqueue<int, void>((ctx) async {
    await save().value;
    final outcome = save().done;
    await outcome;
  });
}
''',
    ['[[await]] save().value', '[[await]] outcome'],
  );

  // A lane the controller does not declare by lane(...) is not seen as its
  // own, even waited from a body queued in it: bare_await reports both waits.
  Future<void> test_injected_lane() =>
      assertAt(_injectedLane, ['[[await]] close()', '[[await]] _audit']);

  // A lane the Solo does not declare is not seen as its own: the close
  // awaited from a body queued in it is reported as in a SoloLanes, and so
  // is the job of the lane. Task 30 of the tracker; 0.2.0 left the close
  // alone.
  Future<void> test_injected_lane_of_a_solo() => assertAt(
    _injectedLaneOfASolo,
    ['[[await]] close()', '[[await]] foreign'],
  );

  // A lane declared by super.lane(...) is the controller's own as one
  // declared by lane(...): the wait for it is left to await_own_queue.
  Future<void> test_lane_declared_on_super() => assertAt('''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = super.lane('likes');
  }

  late final SoloLane<int> _likes;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''', []);

  // A field a second constructor takes from outside may hold another
  // controller's lane, though one constructor declares it: bare_await reports
  // the wait, as 0.2.0 does.
  Future<void> test_lane_also_taken_by_a_constructor() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  Feed.shared(this._likes) : super(0);

  late SoloLane<int> _likes;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['[[await]] _likes'],
  );

  // A method that queues in one lane on one path and in another on a second
  // has no lane that is seen: the wait is reported as any other.
  Future<void> test_method_queueing_in_two_lanes() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = lane('likes');
  }

  late final SoloLane<int> _reload;
  late final SoloLane<int> _likes;

  Job<void> pick(bool first) {
    if (first) {
      return _likes.enqueue<int, void>((ctx) async {});
    }
    return _reload.enqueue<int, void>((ctx) async {});
  }

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await pick(true).done;
  });
}
''',
    ['[[await]] pick(true)'],
  );

  // A field with an initializer is written by it, so a declaration in a
  // constructor does not make it the controller's own lane.
  Future<void> test_lane_field_with_an_initializer() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  static late final SoloLane<int> shared;

  SoloLane<int> _likes = shared;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['[[await]] _likes'],
  );

  // The same for a field a constructor sets in its initializer list.
  Future<void> test_lane_also_set_by_an_initializer() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  Feed.shared(SoloLane<int> lane) : _likes = lane, super(0);

  late SoloLane<int> _likes;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['[[await]] _likes'],
  );

  // The same for a field a setter writes.
  Future<void> test_lane_also_set_by_a_setter() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late SoloLane<int> _likes;

  set likes(SoloLane<int> value) {
    _likes = value;
  }

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['[[await]] _likes'],
  );

  // A getter is no lane field: which lane it gives is not seen.
  Future<void> test_lane_from_a_getter() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  SoloLane<int> get current => _likes;

  Job<void> likeTwice() => current.enqueue<int, void>((ctx) async {
    await current.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['[[await]] current'],
  );

  // A pool declared by pool(...) in the constructor body is the controller's
  // own as a lane is, typed SoloPool or SoloQueueOwner: the waits for the
  // pool a body runs in are left to await_own_queue, the waits for another
  // pool or a lane are reported.
  // A lane body that does not name its context leaves the wait for its own
  // lane to await_own_queue too. Task 23 of the tracker.
  Future<void> test_lane_body_without_a_name_for_its_context() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = lane('likes');
  }

  late final SoloLane<int> _reload;
  late final SoloLane<int> _likes;

  Job<void> reload() => _reload.enqueue<int, void>((ctx) async {});

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((_) async {
    await reload().done;
    await like().done;
  });
}
''',
    ['[[await]] reload()'],
  );

  Future<void> test_pools() => assertAt(_pools, [
    '[[await]] _saves',
    '[[await]] reload()',
    '[[await]] _likes',
  ]);

  Future<void> test_lane_of_a_job_from_a_parameter() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  Job<void> after(SoloJob<void> job) => _likes.enqueue<int, void>((ctx) async {
    await job.done;
  });
}
''',
    ['[[await]] job.done'],
  );

  // The close of a SoloStream mixed into a Solo is the controller's own.
  Future<void> test_close_of_a_solo_stream() => assertAt(_soloStream, []);

  // A method of this controller that hands on a job of another controller
  // brings no wait for this queue: the plugin on top does not report it, and
  // a plain await of it stays this rule's.
  Future<void> test_job_of_another_controller() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Storage extends Solo<int> {
  Storage() : super(0);

  SoloJob<void> save() => enqueue<int, void>((ctx) async {});
}

final class Syncer extends Solo<int> {
  Syncer(this._storage) : super(0);

  final Storage _storage;

  SoloJob<void> saveThere() => _storage.save();

  Job<void> run() => enqueue<int, void>((ctx) async {
    await saveThere().value;
  });
}
''',
    ['[[await]] saveThere()'],
  );
}

/// A wait for a job of the controller's own queue.
const _ownQueue = '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> logout() => enqueue<int, void>((ctx) async {
    await close();
  });
}
''';

/// A close of a `Solo` with `SoloStream` awaited from its body.
const _soloStream = '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> with SoloStream<int> {
  Desk() : super(0);

  Job<void> logout() => enqueue<int, void>((ctx) async {
    await close();
  });
}
''';

/// Waits for the own queue of a `Solo` from bodies it does not queue, one
/// given to another controller and one of a core job, and from one it does:
/// given to `enqueue` here, while it takes a `JobContext`.
const _ownQueueElsewhere = '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> relay() => other.enqueue<int, void>((ctx) async {
    await close();
  });

  Job<void> later() => Job<void>((ctx) async {
    await close();
  });

  Job<void> plain() => enqueue<int, void>((JobContext ctx) async {
    await close();
  });
}
''';

/// Waits from a body of the lane `_likes`: for a job of the other lane, then
/// for jobs of its own lane through a method and directly, then for `close`.
const _lanes = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = lane('likes');
  }

  late final SoloLane<int> _reload;
  late final SoloLane<int> _likes;

  Job<void> reload() => _reload.enqueue<int, void>((ctx) async {});

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await reload().done;
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
    await close();
  });
}
''';

/// Waits from a body of the pool `_likes`, for jobs of its own pool, of the
/// pool `_saves` and of the lane `_reload`, and from a body of the pool
/// `_audit`, typed `SoloQueueOwner`, for its own pool and for `_likes`.
const _pools = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = pool('likes', concurrency: 4);
    _saves = pool('saves', concurrency: 2);
    _audit = pool('audit', concurrency: 2);
  }

  late final SoloLane<int> _reload;
  late final SoloPool<int> _likes;
  late final SoloPool<int> _saves;
  late final SoloQueueOwner<int> _audit;

  Job<void> reload() => _reload.enqueue<int, void>((ctx) async {});

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
    await _saves.enqueue<int, void>((ctx) async {}).done;
    await reload().done;
  });

  Job<void> record() => _audit.enqueue<int, void>((ctx) async {
    await _audit.enqueue<int, void>((ctx) async {}).done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''';

/// A `SoloLanes` with a lane it takes rather than declares, waited from a
/// body queued in that lane.
const _injectedLane = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed(this._audit) : super(0) {
    _likes = lane('likes');
  }

  final SoloLane<int> _audit;
  late final SoloLane<int> _likes;

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> record() => _audit.enqueue<int, void>((ctx) async {
    await close();
    await _audit.enqueue<int, void>((ctx) async {}).done;
  });
}
''';

/// A `Solo` with an injected lane, waited from a body queued in it.
const _injectedLaneOfASolo = '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk(this.foreign) : super(0);

  final SoloLane<int> foreign;

  Job<void> record() => foreign.enqueue<int, void>((ctx) async {
    await close();
    await foreign.enqueue<int, void>((ctx) async {}).done;
  });
}
''';

/// `discarded_outcome`: `await_own_queue` reports the waits for the own queue
/// and the own lane.
@reflectiveTest
class DiscardedOutcomeOnSoloTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('discarded_outcome');

  // A wait for the own queue never ends, so the advice there is no wait;
  // where nobody waits for the action, or the job is of another controller,
  // awaiting `value` ends. Task 36 of the tracker.
  Future<void> test_no_wait_advised_in_the_own_queue() async {
    const code = '''
import 'dart:async';

import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {});

  Job<void> dropped() => enqueue<int, void>((ctx) async {
    save().done;
    unawaited(ctx.join(() => save().done));
    other.save().done;
    save().done.whenComplete(() {});
    save().done.then((o) => o);
    ctx.join(() => save().done);
    ctx.join(() => other.save().done);
    unawaited(
      ctx.join(() async {
        ctx.onDispose(() async {
          save().done; // The job waits for this cleanup. Task 42.
        });
      }),
    );
  });
}
''';
    const noWait = "Don't read 'done'";
    const value = "await 'value'";
    await assertDiagnostics(code, [
      for (final (at, advice) in [
        ('save().done;', noWait),
        ('save().done));', value),
        ('other.save().done;', value),
        ('save().done; // The', noWait),
      ])
        lint(
          code.indexOf(at) + at.indexOf('done'),
          4,
          correctionContains: advice,
        ),
      // Round 1 of its review: the outcome goes on through `whenComplete`
      // and `then`, and a dropped call hands it back.
      for (final (at, advice) in [
        ('save().done.whenComplete(() {})', noWait),
        ('save().done.then((o) => o)', noWait),
        ('ctx.join(() => save().done);', noWait),
        ('ctx.join(() => other.save().done);', value),
      ])
        lint(
          code.indexOf(at),
          at.replaceAll(';', '').length,
          correctionContains: advice,
        ),
    ]);
  }

  // A job that names its expected errors: ignore_failure_hides_bugs reports
  // `ignoreFailure()` on it, so the advice leaves the call out, the wait too
  // in the own queue. A held job and a predicate that may be null are not
  // followed by that rule, and keep the call in the advice. Task 48 of the
  // tracker.
  Future<void> test_no_ignore_failure_advised_on_expected_errors() async {
    const code = '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  bool Function(Object)? maybe;

  Job<void> save() => enqueue<int, void>(
    (ctx) async {},
    isExpectedError: (e) => e is FormatException,
  );

  Job<void> plain() => enqueue<int, void>((ctx) async {}, isExpectedError: maybe);

  Job<void> dropped() => enqueue<int, void>((ctx) async {
    save().done;
    other.save().done;
    plain().done;
    final held = other.save();
    held.done;
    ctx.join(() => other.save().done);
  });

  void outside() {
    other.save().done;
  }
}
''';
    const noWait = "Don't read 'done', so that the failure goes its route; a";
    const kept = "or don't read 'done'";
    const call = "or call 'ignoreFailure()'";
    await assertDiagnostics(code, [
      for (final (at, advice) in [
        ('save().done;\n    other', noWait),
        ('other.save().done;\n    plain', kept),
        ('plain().done;', call),
        ('held.done;', call),
        ('other.save().done;\n  }', kept),
      ])
        lint(
          code.indexOf(at) + at.indexOf('done'),
          4,
          correctionContains: advice,
        ),
      lint(
        code.indexOf('ctx.join(() => other.save().done)'),
        'ctx.join(() => other.save().done)'.length,
        correctionContains: kept,
      ),
    ]);
  }

  // A job made in another part of the library is followed as
  // ignore_failure_hides_bugs follows it. Round 1 of the review of task 48.
  Future<void> test_no_ignore_failure_advised_from_a_part() async {
    newFile('$testPackageLibPath/desk.dart', '''
part of 'test.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>(
    (ctx) async {},
    isExpectedError: (e) => e is FormatException,
  );
}
''');
    const code = '''
import 'package:solo/solo.dart';

part 'desk.dart';

void drop(Desk desk) {
  desk.save().done;
}
''';
    await assertDiagnostics(code, [
      lint(
        code.indexOf('done;'),
        4,
        correctionContains: "or don't read 'done'",
      ),
    ]);
  }

  // A condition waited for, held in a final variable, handed back by a
  // cleanup or picking an action: await_own_queue reports a branch of it,
  // so this rule keeps quiet. Task 34 of the tracker.
  Future<void> test_own_queue_in_a_condition() => assertAt('''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  var flag = false;

  Job<void> save(int n) => enqueue<int, void>((ctx) async {});

  Job<void> run() => enqueue<int, void>((ctx) async {
    await (flag ? save(1).done : save(2).done);
    final task = flag ? save(3).done : save(4).done;
    await task;
    ctx.onDispose(() => flag ? save(5).done : save(6).done);
    await ctx.join(flag ? () => save(7).done : () => save(8).done);
  });
}
''', []);

  // An action given to `join` by its name runs where the job of the `join`
  // does: await_own_queue reports the wait in it on this controller, `kept`
  // and `arrow`, and the outcome is not reported twice. A function nothing
  // waits for, `later`, and an action in a body of another controller,
  // `theirs`, keep the outcome reported. Tasks 23 and 27 of the tracker,
  // round 4 of the review of 23.
  Future<void> test_named_action_of_join() => assertAt(
    '''
import 'dart:async';
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> kept() => enqueue<int, void>((ctx) async {
    final finish = () async {
      await sync(1).done;
    };
    await ctx.join(finish);
  });

  Job<void> arrow() => enqueue<int, void>((ctx) async {
    Future<void> finish() async => await sync(2).done;
    await ctx.join(finish);
  });

  Job<void> later() => enqueue<int, void>((ctx) async {
    Future<void> later() async => await sync(3).done;
    unawaited(later());
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    Future<void> finish() async => await sync(4).done;
    await ctx.join(finish);
  });
}
''',
    ['sync(3).[[done]]', 'sync(4).[[done]]'],
  );

  // An action written right in `join`, `abandonable` or `uncancellable`
  // that returns the done of the own queue: await_own_queue reports the
  // deadlock, and the outcome is not reported again; on another controller it
  // is. Task 23 of the tracker, round 5 of its review.
  Future<void> test_action_written_in_place() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> joined() => enqueue<int, void>((ctx) async {
    await ctx.join<void>(() => sync(1).done);
  });

  Job<void> abandoned() => enqueue<int, void>((ctx) async {
    await ctx.abandonable<void>(() async => await sync(2).done);
  });

  Job<void> kept() => enqueue<int, void>((ctx) async {
    await ctx.uncancellable<void>(() {
      final f = sync(3).done;
      return f;
    });
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    await ctx.join<void>(() => sync(4).done);
  });
}
''',
    ['sync(4).[[done]]'],
  );

  // The same with the type of the action inferred: the call gives the
  // outcome of `done` back, and it is not reported either. Task 23 of the
  // tracker, round 6 of its review.
  Future<void> test_action_written_in_place_inferred() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> joined() => enqueue<int, void>((ctx) async {
    await ctx.join(() => sync(1).done);
  });

  Job<void> abandoned() => enqueue<int, void>((ctx) async {
    await ctx.abandonable(() async => await sync(2).done);
  });

  Job<void> kept() => enqueue<int, void>((ctx) async {
    ctx.uncancellable(() => sync(3).done);
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    await ctx.join(() => sync(4).done);
  });

  Job<void> either(bool mine) => enqueue<int, void>((ctx) async {
    await ctx.join(() {
      if (mine) return sync(5).done;
      return other.sync(6).done;
    });
  });
}
''',
    [
      // Nobody waits for it, so it keeps no queue: the outcome is dropped.
      '[[ctx.uncancellable(() => sync(3).done)]]',
      'await [[ctx.join(() => sync(4).done)]]',
      _either,
    ],
  );

  // The outcome a cleanup returns is not reported where await_own_queue
  // reports the wait; on another controller it is. Task 26 of the tracker.
  Future<void> test_cleanup_returns_the_outcome() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> run() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() => sync(1).done);
    await ctx.join(() async => 0, dispose: (_) => sync(2).done);
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    ctx.onDispose(() => sync(3).done);
  });
}
''',
    ['onDispose(() => sync(3).[[done]])'],
  );

  // A job of this controller made in a body queued on another one, waited
  // for in that body, in a child of it and in a callback of each: no
  // deadlock, and the outcome dropped is reported. In a body queued here
  // await_own_queue reports the same waits. Task 30 of the tracker.
  Future<void> test_own_job_from_a_body_on_another_controller() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {});

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    final made = save();
    await made.done;
    final outcome = save().done;
    await outcome;
    await ctx.run(ctx.child((child) async {
      await save().done;
    }));
    await ctx.each<int>(Stream.value(1), (child, _) async {
      await save().done;
    }).value;
  });

  Job<void> mine() => enqueue<int, void>((ctx) async {
    final made = save();
    await made.done;
    final outcome = save().done;
    await outcome;
    await ctx.run(ctx.child((child) async {
      await save().done;
    }));
    await ctx.each<int>(Stream.value(1), (child, _) async {
      await save().done;
    }).value;
  });
}
''',
    [
      'await made.[[done]]',
      'await [[outcome]]',
      'await save().[[done]]',
      'await save().[[done]]',
    ],
  );

  // An action in parentheses hands back the outcome the same: the wait is
  // await_own_queue's on this controller, and dropped on another. Task 29 of
  // the tracker.
  Future<void> test_parenthesized_action_handed_back() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Job<void> joined() => enqueue<int, void>((ctx) async {
    await ctx.join((() => sync(1).done));
    await ctx.abandonable(((() async => await sync(2).done)));
    await ctx.join((() async {
      await sync(3).done;
    }));
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    await ctx.join((() => sync(4).done));
  });
}
''',
    ['await [[ctx.join((() => sync(4).done))]]'],
  );

  // The outcome such a call hands back is not reported where a body returns
  // it, nor where an action of another waiting call written right there
  // returns it; on another controller it is. Task 23 of the tracker, round 7
  // of its review.
  Future<void> test_action_handed_back_returned_and_nested() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => item.toString()));

  Future<void> step(SoloContext<int, int> c) =>
      c.join<Outcome<String>>(() => sync(1).done);

  Job<void> run() => enqueue<int, void>(step);

  Job<void> nested() => enqueue<int, void>((ctx) async {
    await ctx.uncancellable(() => ctx.join(() => sync(2).done));
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    await ctx.uncancellable(() => ctx.join(() => sync(3).done));
  });
}
''',
    ['await [[ctx.uncancellable(() => ctx.join(() => sync(3).done))]]'],
  );

  // The wait for the other lane is no deadlock, and its outcome is dropped.
  Future<void> test_lanes() =>
      assertAt(_outcomesOfLanes, ['reload().[[done]]']);

  // A lane the controller does not declare by lane(...) is not seen as its
  // own: the outcome is dropped.
  Future<void> test_injected_lane() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed(this._audit) : super(0);

  final SoloLane<int> _audit;

  Job<void> record() => _audit.enqueue<int, void>((ctx) async {
    await _audit.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['{}).[[done]]'],
  );

  // A pool declared in the constructor body is the controller's own: an
  // awaited done of the pool the body runs in is left to await_own_queue,
  // one of another pool is a dropped outcome.
  Future<void> test_pools() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = pool('likes', concurrency: 4);
    _saves = pool('saves', concurrency: 2);
  }

  late final SoloPool<int> _likes;
  late final SoloPool<int> _saves;

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
    await _saves.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['_saves.enqueue<int, void>((ctx) async {}).[[done]]'],
  );

  // Not awaited, the outcome is dropped and nothing waits for itself.
  Future<void> test_own_lane_not_awaited() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    like().done;
  });
}
''',
    ['like().[[done]]'],
  );

  // bare_await and await_own_queue name this wait already.
  Future<void> test_own_queue_in_a_body() => assertAt('''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> logout() => enqueue<int, void>((ctx) async {
    await save().done;
  });
}
''', []);

  // The same in a body written as a method.
  Future<void> test_own_queue_in_a_method_body() => assertAt('''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Future<void> _logout(SoloContext<int, int> ctx) async {
    await save().done;
  }

  Job<void> logout() => enqueue<int, void>(_logout);
}
''', []);

  // An outcome of the own queue that nothing awaits ends with no deadlock,
  // and it is dropped: await_own_queue does not report it, so
  // discarded_outcome does. Task 30 of the tracker; 0.2.0 left it alone.
  Future<void> test_own_queue_not_awaited() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> logout() => enqueue<int, void>((ctx) async {
    save().done;
  });
}
''',
    ['save().[[done]]'],
  );

  // Bodies await_own_queue does not see queued here: one given to another
  // controller and one of a core job. The outcome they drop is reported. Task
  // 30 of the tracker; 0.2.0 left it alone. The body given to enqueue here
  // that takes a JobContext is queued here, and its wait is await_own_queue's:
  // task 35.
  Future<void> test_own_queue_from_bodies_not_queued_here() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> relay() => other.enqueue<int, void>((ctx) async {
    await save().done;
  });

  Job<void> later() => Job<void>((ctx) async {
    await save().done;
  });

  Job<void> plain() => enqueue<int, void>((JobContext ctx) async {
    await save().done;
  });
}
''',
    ['await save().[[done]]', 'await save().[[done]]'],
  );

  // A local function with a context of its own named `_`, given to another
  // controller from a body that names its context, drops the outcome: the
  // nearest context counts, not the one of the body around. Task 23 of the
  // tracker.
  Future<void> test_local_body_without_a_name_in_a_named_body() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> relay() => enqueue<int, void>((ctx) async {
    Future<void> local(SoloContext<int, int> _) async {
      save().done;
    }

    other.enqueue<int, void>(local);
  });
}
''',
    ['save().[[done]]'],
  );

  // A body that does not name its context, and a done a body returns: the
  // rule keeps quiet only where await_own_queue reports the deadlock, and
  // reports the outcome dropped elsewhere. Task 23 of the tracker.
  Future<void> test_unnamed_context_and_returned_done() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> logout() => enqueue<int, void>((_) async {
    await save().done;
  });

  Job<void> leave() => enqueue<int, void>((ctx) async => await save().done);

  Job<void> quit() => enqueue<int, void>((ctx) async => save().done);

  Future<void> _close(SoloContext<int, int> _) async {
    await save().done;
  }

  Job<void> shut() => enqueue<int, void>(_close);

  Job<void> drop() => enqueue<int, void>((_) async {
    save().done;
  });

  Job<void> relay() => other.enqueue<int, void>((_) async {
    await save().done;
  });

  Job<void> pass() =>
      other.enqueue<int, void>((ctx) async => await save().done);

  Job<void> plain() => enqueue<int, void>((JobContext _) async {
    await save().done;
  });
}
''',
    ['    save().[[done]]', 'await save().[[done]]', 'await save().[[done]]'],
  );
}

/// Waits from a body of the lane `_likes`: for a job of the other lane, then
/// for jobs of its own lane through a method and directly.
const _outcomesOfLanes = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = lane('likes');
  }

  late final SoloLane<int> _reload;
  late final SoloLane<int> _likes;

  Job<void> reload() => _reload.enqueue<int, void>((ctx) async {});

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await reload().done;
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''';

/// `ctx_in_cleanup`: the checkpoints a `SoloContext` adds throw in cleanup
/// too.
@reflectiveTest
class CtxInCleanupOnSoloTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('ctx_in_cleanup');

  // A state a context of the user's own also writes counts where it is
  // written, and where solo has no setter to write it through.
  Future<void> test_state_written() => assertAt(
    '''
$_mutable
Future<void> body(MutableContext ctx) async {
  ctx.onDispose(() {
    ctx.state++;
    ctx.state += 2;
    ctx.state = 3;
    --ctx.state;
    ctx..state = 4;
  });
}
''',
    [
      '[[ctx.state]]++',
      '[[ctx.state]] += 2',
      '[[ctx.state]] = 3',
      '--[[ctx.state]]',
      '[[..state]] = 4',
    ],
  );

  Future<void> test_solo_members() => assertAt(
    '''
$_counter
  Job<void> count() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() {
      ctx.emit(ctx.state + 1);
      ctx.stateAs<int>();
    });
  });
}
''',
    ['ctx.emit(ctx.state + 1)', 'ctx.state', 'ctx.stateAs<int>()'],
  );

  // A state a context of the user's own declares again is the state still.
  Future<void> test_state_declared_again() => assertAt(
    '''
import 'package:solo/solo.dart';

abstract interface class DeskContext implements SoloContext<int, int> {
  @override
  int get state;
}

Future<void> count(DeskContext ctx) async {
  ctx.onDispose(() => print(ctx.state));
}
''',
    ['ctx.state'],
  );

  // The answer of 0.2.0: an emit declared again outside solo is not seen.
  Future<void> test_emit_declared_again() => assertAt('''
import 'package:solo/solo.dart';

abstract interface class DeskContext implements SoloContext<int, int> {
  @override
  void emit(int next);
}

Future<void> count(DeskContext ctx) async {
  ctx.onDispose(() => ctx.emit(1));
}
''', []);

  // Neither another getter of the context nor a state of the user's own on
  // the context of a core job throws.
  Future<void> test_other_getters() => assertAt('''
import 'package:solo/solo.dart';

extension on JobContext {
  int get state => 1;
}

final class Counter extends Solo<int> {
  Counter() : super(0);

  Job<void> count() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() => print(ctx.job));
  });

  Job<void> plain() => Job<void>((ctx) async {
    ctx.onDispose(() => print(ctx.state));
  });
}
''', []);

  // emit torn off writes nothing yet.
  Future<void> test_emit_torn_off() => assertAt('''
$_counter
  Job<void> count() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() => print(ctx.emit));
  });
}
''', []);
}

const _mutable = '''
import 'package:solo/solo.dart';

abstract interface class MutableContext implements SoloContext<int, int> {
  set state(int next);
}
''';

const _counter = '''
import 'package:solo/solo.dart';

final class Counter extends Solo<int> {
  Counter() : super(0);
''';

/// `catch_without_check`: the checkpoints a `SoloContext` adds ask the job
/// too.
@reflectiveTest
class CatchWithoutCheckOnSoloTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest =>
      _registered().rule('catch_without_check');

  // A state a context of the user's own also writes is a checkpoint where it
  // is written.
  Future<void> test_state_written() => assertAt(
    '''
$_mutable
Future<void> body(MutableContext ctx) async {
  try {
    ctx.state++;
  } on Object {
    print('step');
  }
  try {
    ctx.state += 2;
  } on Exception {
    print('add');
  }
  try {
    ctx.state = 3;
  } catch (_) {
    print('set');
  }
}
''',
    ['on [[Object]]', 'on [[Exception]]', '[[catch]] (_)'],
  );

  Future<void> test_first_statements_that_ask() => assertAt('''
$_camera
  Job<void> open() => enqueue<Object, void>((ctx) async {
    try {
      await ctx.join(hw.open);
    } on Object {
      if (ctx.job.isCancelled) rethrow;
      await hw.reset();
    }
    try {
      await ctx.join(hw.open);
    } on Object catch (error) {
      ctx.emit(error);
      await hw.reset();
    }
    try {
      await ctx.join(hw.open);
    } on Object {
      await ctx.join(hw.reset);
    }
    try {
      await ctx.join(hw.open);
    } on Object {
      final state = ctx.state;
      ctx.log(state);
    }
    try {
      await ctx.join(hw.open);
    } on Object {
      rethrow;
    }
  });
}
''', []);

  // A state or a write in the block throws the cancellation as a wait does.
  Future<void> test_checkpoints_in_the_block() => assertAt(
    '''
$_camera
  Job<void> open() => enqueue<Object, void>((ctx) async {
    try {
      ctx.emit(1);
    } on Object {
      print('emit');
    }
    try {
      print(ctx.state);
    } on Object {
      print('state');
    }
  });
}
''',
    [
      "on [[Object]] {\n      print('emit",
      "on [[Object]] {\n      print('state",
    ],
  );

  // A state read in a cascade or with `?.` in the block throws the
  // cancellation too, and a catch that reads the state to write it first
  // asks the job. Task 23 of the tracker.
  Future<void> test_state_through_a_cascade_and_at_the_head() => assertAt(
    '''
$_mutable
Future<int> commit() async => 1;

Future<void> body(MutableContext ctx) async {
  try {
    ctx..state;
  } on Object {
    print('cascade');
  }
  try {
    await ctx.join(commit);
  } on Object {
    ctx.state++;
  }
}

Future<void> maybe(MutableContext? ctx) async {
  try {
    print(ctx?.state);
  } on Object {
    print('maybe');
  }
}
''',
    [
      "on [[Object]] {\n    print('cascade",
      "on [[Object]] {\n    print('maybe",
    ],
  );
}

const _hardware = '''
abstract interface class Hardware {
  Future<void> open();

  Future<void> setZoom(int zoom);

  Future<void> reset();
}

late final Hardware hw;

final class DeviceError implements Exception {}
''';

const _camera =
    '''
import 'package:solo/solo.dart';

$_hardware
final class Camera extends Solo<Object> {
  Camera() : super(0);
''';

/// `outcome_after_await`: a job of solo runs once it is queued.
@reflectiveTest
class OutcomeAfterAwaitOnSoloTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest =>
      _registered().rule('outcome_after_await');

  Future<void> test_solo_job_not_queued_yet() => assertAt('''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Future<void> save() async {
    final step = job<int, int>((ctx) => ctx.join(commit));
    await commit();
    step.ignoreFailure();
    enqueueJob(step);
  }
}
''', []);

  Future<void> test_lane_job_not_queued_yet() => assertAt('''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  Future<void> like() async {
    final step = _likes.job<int, int>((ctx) => ctx.join(commit));
    await commit();
    step.ignoreFailure();
    _likes.enqueueJob(step);
  }
}
''', []);

  // job of a pool makes a job without queueing it, as job of a lane does.
  Future<void> test_pool_job_not_queued_yet() => assertAt('''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = pool('likes', concurrency: 4);
  }

  late final SoloPool<int> _likes;

  Future<void> like() async {
    final step = _likes.job<int, int>((ctx) => ctx.join(commit));
    await commit();
    step.ignoreFailure();
    _likes.enqueueJob(step);
  }
}
''', []);

  Future<void> test_enqueued_job() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Future<void> save() async {
    final step = enqueue<int, int>((ctx) => ctx.join(commit));
    await commit();
    print(await step.value);
  }
}
''',
    ['step.[[value]])'],
  );

  // A child of ctx.child runs only once it is started, as in the core; the
  // answer of 0.2.0 took it for a job the queue starts. Task 22 of the
  // tracker.
  Future<void> test_solo_child_not_started_yet() => assertAt('''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    final child = ctx.child<int>((ctx) => ctx.join(commit));
    await ctx.join(commit);
    child.ignoreFailure();
    ctx.start(child);
  });
}
''', []);

  // A child of a SoloContext handed to ctx.start starts there: the waits
  // after the call count. Task 33 of the tracker.
  Future<void> test_solo_child_started_by_the_context() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    final child = ctx.child<int>((ctx) => ctx.join(commit));
    ctx.start(child);
    await ctx.join(commit);
    child.ignoreFailure();
  });

  Job<void> run() => enqueue<int, void>((ctx) async {
    final child = ctx.child<int>((ctx) => ctx.join(commit));
    await ctx.run(child);
    await ctx.join(commit);
    child.ignoreFailure();
  });
}
''',
    ['child.[[ignoreFailure]]()'],
  );

  // Only child of SoloContext is taken for a job not started yet: each of
  // the context starts its job at once. Task 22 of the tracker.
  Future<void> test_solo_each_started() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    final each = ctx.each<int>(Stream.value(1), (ctx, _) => ctx.join(commit));
    await ctx.join(commit);
    each.ignoreFailure();
  });
}
''',
    ['each.[[ignoreFailure]]()'],
  );

  // A method of a controller named child is not child of SoloContext: the
  // job it queues is started by the queue. Task 22 of the tracker.
  Future<void> test_controller_method_named_child() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  SoloJob<int> child() => enqueue<int, int>((ctx) => ctx.join(commit));

  Future<void> save() async {
    final step = child();
    await commit();
    step.ignoreFailure();
  }
}
''',
    ['step.[[ignoreFailure]]()'],
  );

  // A call typed by a type parameter bounded by SoloJob makes a job the
  // queue starts, as a call typed SoloJob does. Task 23 of the tracker.
  Future<void> test_type_parameter_bounded_by_solo_job() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

Future<void> run<T extends SoloJob<int>, C extends ChildJob<int>>(
  T Function() queued,
  C Function() deferred,
) async {
  final sent = queued();
  await commit();
  sent.ignoreFailure();
  final child = deferred();
  await commit();
  child.ignoreFailure();
}
''',
    ['sent.[[ignoreFailure]]'],
  );
}
