// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:solo_lints/solo_lints.dart';
import 'package:solo_lints/src/context.dart' show bodyGraphSteps;
import 'package:solo_lints/src/rules/await_own_queue.dart';
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/recording_registry.dart';
import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(BodyGraphTest);
    defineReflectiveTests(BareAwaitOnBodyGraphTest);
    defineReflectiveTests(DiscardedOutcomeOnBodyGraphTest);
  });
}

/// What [SoloLintsPlugin] registers.
RecordingRegistry _registered() {
  final registry = RecordingRegistry();
  SoloLintsPlugin().register(registry);
  return registry;
}

const _desk = '''
import 'dart:async';
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save(int n) => enqueue<int, void>((ctx) async {});

  late final Desk other;
''';

/// The forms of task 27 of the tracker, bodies and parts given by their
/// names: each pair a deadlock and the same shape without one.
const _named =
    '''
$_desk
  Job<void> child() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(1).done;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> called() => enqueue<int, void>((ctx) async {
    final body = (SoloContext<int, int> c) async => await save(2).done;
    await body(ctx);
  });

  Job<void> joined() => enqueue<int, void>((ctx) async {
    Future<void> finish() async => await save(3).done;
    await ctx.join(finish);
  });

  Job<void> queued() {
    Future<void> run(SoloContext<int, int> c) async => await save(4).done;
    return enqueue<int, void>(run);
  }

  Job<void> heldJoin() => enqueue<int, void>((ctx) async {
    Future<void> finish() async => await save(5).done;
    final pending = ctx.join(finish);
    await pending;
  });

  Job<void> groupJoin() => enqueue<int, void>((ctx) async {
    Future<void> finish() async => await save(6).done;
    await Future.wait([ctx.join(finish)]);
  });

  Job<void> unawaitedJoin() => enqueue<int, void>((ctx) async {
    Future<void> finish() async => await save(7).done;
    unawaited(ctx.join(finish));
  });

  Job<void> unawaitedGroup() => enqueue<int, void>((ctx) async {
    Future<void> finish() async => await save(8).done;
    unawaited(Future.wait([ctx.join(finish)]));
  });

  Job<void> heldCall() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(9).done;
    final call = step(ctx);
    await call;
  });

  Job<void> groupCall() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(10).done;
    await Future.wait([step(ctx)]);
  });

  Job<void> callNobodyWaits() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(11).done;
    unawaited(() async {
      await step(ctx);
    }());
  });

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    Future<void> finish() async => await save(12).done;
    await ctx.join(finish);
  });
}
''';

/// Cycles: a body that starts itself, two that start each other with a way
/// in from the queue and a future held in one of them, and a ring with no
/// way in.
const _cycles =
    '''
$_desk
  Job<void> walk(int n) {
    Future<void> step(SoloContext<int, int> c) async {
      if (n-- > 0) await c.run(c.child<void>(step));
      await save(1).done;
    }

    return enqueue<int, void>(step);
  }

  Job<void> pingPong(int n) {
    late final Future<void> Function(SoloContext<int, int>) ping;
    Future<void> pong(SoloContext<int, int> c) async {
      final held = save(2).done;
      if (n-- > 0) await c.run(c.child<void>(ping));
      await held;
    }

    ping = (c) async {
      await c.run(c.child<void>(pong));
      await save(3).done;
    };
    return enqueue<int, void>(ping);
  }

  void ring(int n) {
    late final Future<void> Function(SoloContext<int, int>) ping;
    Future<void> pong(SoloContext<int, int> c) async {
      if (n-- > 0) await c.run(c.child<void>(ping));
      await save(4).done;
    }

    ping = (c) async {
      await c.run(c.child<void>(pong));
      await save(5).done;
    };
  }
}
''';

/// [_cycles] with each pair of declarations the other way round.
const _cyclesTurned =
    '''
$_desk
  Job<void> walk(int n) {
    Future<void> step(SoloContext<int, int> c) async {
      if (n-- > 0) await c.run(c.child<void>(step));
      await save(1).done;
    }

    return enqueue<int, void>(step);
  }

  Job<void> pingPong(int n) {
    late final Future<void> Function(SoloContext<int, int>) pong;
    Future<void> ping(SoloContext<int, int> c) async {
      await c.run(c.child<void>(pong));
      await save(3).done;
    }

    pong = (c) async {
      final held = save(2).done;
      if (n-- > 0) await c.run(c.child<void>(ping));
      await held;
    };
    return enqueue<int, void>(ping);
  }

  void ring(int n) {
    late final Future<void> Function(SoloContext<int, int>) pong;
    Future<void> ping(SoloContext<int, int> c) async {
      await c.run(c.child<void>(pong));
      await save(5).done;
    }

    pong = (c) async {
      if (n-- > 0) await c.run(c.child<void>(ping));
      await save(4).done;
    };
  }
}
''';

/// Literals under a body given by its name, two levels of them; a group of
/// the parent waited for in a child, task 24 of the tracker, written right
/// there or given by its name.
const _literals =
    '''
$_desk
  Job<void> nested() {
    Future<void> step(SoloContext<int, int> c) async {
      await c.run(c.child<void>((k) async {
        await k.join(() async => await save(1).done);
      }));
      await c.join(() async {
        await save(2).done;
      });
    }

    return enqueue<int, void>(step);
  }

  Job<void> groupInChild() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(3).value]);
    await ctx.run(ctx.child<void>((child) async {
      await group;
    }));
  });

  Job<void> groupInNamedChild() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(4).value]);
    Future<void> step(SoloContext<int, int> child) async {
      await group;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> groupMadeBefore() {
    final group = Future.wait([save(5).value]);
    Future<void> step(SoloContext<int, int> child) async {
      await group;
    }

    return enqueue<int, void>(step);
  }
}
''';

/// What a function given by its name returns: the action returns the done,
/// with a declared and an inferred type, the outcome held and handed on
/// through another action.
const _returned =
    '''
$_desk
  Job<void> declared() => enqueue<int, void>((ctx) async {
    Future<void> finish() => save(1).done;
    await ctx.join(finish);
  });

  Job<void> inferred() => enqueue<int, void>((ctx) async {
    finish() => save(2).done;
    await ctx.join(finish);
  });

  Job<void> held() => enqueue<int, void>((ctx) async {
    finish() => save(3).done;
    final pending = ctx.join(finish);
    await pending;
  });

  Job<void> forwarded() => enqueue<int, void>((ctx) async {
    finish() => save(4).done;
    final forward = () => ctx.join(finish);
    await ctx.uncancellable(forward);
  });

  Job<void> later(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(5).done : save(6).done;
    Future<void> later() => task;
    unawaited(later());
  });
}
''';

/// Cleanups by their names, jobs made by `job(...)`, `late` variables, and
/// started children; a job made by `job(...)` and held in a final variable
/// counts once the body starts it.
const _places =
    '''
$_desk
  Job<void> tidy() => enqueue<int, void>((ctx) async {
    Future<void> tidy() async => await save(1).done;
    ctx.onDispose(tidy);
  });

  Job<void> disposeNotWaited() => enqueue<int, void>((ctx) async {
    Future<void> release(int _) async => await save(2).done;
    unawaited(ctx.join<int>(() => 1, dispose: release));
  });

  Job<void> disposeWaited() => enqueue<int, void>((ctx) async {
    Future<void> release(int _) async => await save(3).done;
    await ctx.join<int>(() => 1, dispose: release);
  });

  Job<void> made() {
    Future<void> step(SoloContext<int, int> c) async => await save(4).done;
    return enqueueJob(job<int, void>(step));
  }

  Job<void> lateOnce() {
    late final done = save(5).done;
    Future<void> step(SoloContext<int, int> _) async {
      await done;
    }

    return enqueue<int, void>(step);
  }

  void lateTwice() {
    late final done = save(6).done;
    Future<void> step(SoloContext<int, int> _) async {
      await done;
    }

    unawaited(enqueue<int, void>(step).done);
    unawaited(enqueue<int, void>(step).done);
  }

  Job<void> started() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(7).done;
    final kid = ctx.child<void>(step);
    ctx.start(kid);
    await kid.value;
  });

  Job<void> startedJob() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(8).done;
    ctx.start(job<int, void>(step));
  });

  Job<void> runAll() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(9).done;
    await ctx.runAll([job<int, void>(step)]);
  });

  Job<void> handedOn() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async => await save(10).done;
    final kid = ctx.child<void>(step);
    _keep(kid);
  });

  Job<void> heldJob() => enqueue<int, void>((ctx) async {
    final kid = job<int, void>((c) async {
      await save(11).done;
    });
    await ctx.run(kid);
  });

  void _keep(Object kid) {}
}
''';

/// Lanes: a body given by its name to the lane it waits for, to another
/// lane, and run as a child of a job of the lane it waits for.
const _lanes = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
    _reload = lane('reload');
  }

  late final SoloLane<int> _likes;
  late final SoloLane<int> _reload;

  Job<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> same() {
    Future<void> step(SoloContext<int, int> c) async {
      await like().done;
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> elsewhere() {
    Future<void> step(SoloContext<int, int> c) async {
      await like().done;
    }

    return _reload.enqueue<int, void>(step);
  }

  Job<void> childOfTheLane() => _likes.enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await like().done;
    }

    await ctx.run(_reload.job<int, void>(step));
  });
}
''';

/// The forms of the first round of review of task 27: a future held in a
/// condition or a group is judged by the function that waits for it, a
/// `late` variable holds the call itself, an assignment used as a value, a
/// start in another function, two starts, a list held for a group, a literal
/// job held, names a condition picks, the same name returned twice, and the
/// pairs that tell apart every way into a body and a child handed on.
const _roundOne =
    '''
$_desk
  Job<void> laterInStep(bool flag) {
    Future<void> step(SoloContext<int, int> c) async {
      final task = flag ? save(1).done : save(2).done;
      Future<void> later() => task;
      unawaited(later());
    }

    return enqueue<int, void>(step);
  }

  Job<void> groupInHelper() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(3).value]);
    Future<void> inspect() async {
      await group;
    }

    unawaited(inspect());
  });

  Job<void> groupInClosure() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(4).value]);
    unawaited(() async {
      await group;
    }());
  });

  Job<void> lateOfHeld() {
    final j = save(5);
    late final finished = j.done;
    Future<void> step(SoloContext<int, int> c) async {
      await finished;
    }

    return enqueue<int, void>(step);
  }

  Job<void> assignedAndCalled() => enqueue<int, void>((ctx) async {
    Future<void> finish() async {
      await save(6).done;
    }

    Future<void> Function() pending;
    unawaited((pending = finish)());
    pending = () async {};
    await ctx.join(pending);
  });

  Job<void> startedLater() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(7).done;
    }

    final kid = ctx.child<void>(step);
    unawaited(ctx.join(() async {
      ctx.start(kid);
    }));
  });

  Job<void> twoStarts(bool flag) => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(8).done;
    }

    final kid = job<int, void>(step);
    if (flag) {
      await ctx.run(kid);
    } else {
      ctx.start(kid);
    }
  });

  Job<void> listHeld() => enqueue<int, void>((ctx) async {
    Future<void> finish() async {
      await save(9).done;
    }

    final calls = [ctx.join(finish)];
    await Future.wait(calls);
  });

  Job<void> lateGroup() {
    late final group = Future.wait([save(10).value]);
    Future<void> step(SoloContext<int, int> c) async {
      await group;
    }

    return enqueue<int, void>(step);
  }

  Job<void> heldLiteralJob() => enqueue<int, void>((ctx) async {
    final done = save(11).done;
    final kid = job<int, void>((c) async {
      await done;
    });
    await ctx.run(kid);
  });

  Job<void> groupInTidy() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(12).value]);
    Future<void> tidy() async {
      await group;
    }

    ctx.onDispose(tidy);
  });

  Job<void> eitherName(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> first() => save(13).done;
    Future<Outcome<void>> second() => save(14).done;
    await ctx.join(flag ? first : second);
  });

  Job<void> twoReturns(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(15).done;
    Future<Outcome<void>> forward() {
      if (flag) return ctx.join(finish);
      return ctx.join(finish);
    }

    await ctx.uncancellable(forward);
  });

  Job<void> heldNamedJob() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(16).done;
    }

    final kid = job<int, void>(step);
    await ctx.run(kid);
  });

  Job<void> heldNamedJobHandedOn() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(17).done;
    }

    final kid = job<int, void>(step);
    _keep(kid);
  });

  Job<void> twoWays(bool child) => enqueue<int, void>((ctx) async {
    final f = save(18).done;
    Future<void> step(SoloContext<int, int> c) async {
      await f;
    }

    if (child) {
      await ctx.run(ctx.child<void>(step));
    } else {
      unawaited(enqueue<int, void>(step).done);
    }
  });

  Job<void> startedOrHanded(bool local) => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(19).done;
    }

    final kid = ctx.child<void>(step);
    if (local) {
      ctx.start(kid);
    } else {
      _keep(kid);
    }
  });

  Job<void> jobStartedLater() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(20).done;
    }

    final kid = job<int, void>(step);
    unawaited(ctx.join(() async {
      ctx.start(kid);
    }));
  });

  Job<void> jobStartedAndHandedOn() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(21).done;
    }

    final kid = job<int, void>(step);
    _keep(kid);
    await ctx.run(kid);
  });

  void _keep(Object kid) {}
}
''';

/// `await_own_queue` on bodies and parts given by their names: the graph of
/// the file adds the waits of the forms below and none of the pairs without
/// a deadlock. Task 27 of the tracker.
@reflectiveTest
class BodyGraphTest extends RuleTest {
  final awaitOwnQueue = AwaitOwnQueue();

  @override
  AbstractAnalysisRule get underTest => awaitOwnQueue;

  Future<void> test_named() => assertAt(_named, [
    'await [[save(1)]]',
    'await [[save(2)]]',
    'await [[save(3)]]',
    'await [[save(4)]]',
    'await [[save(5)]]',
    'await [[save(6)]]',
    'await [[save(9)]]',
    'await [[save(10)]]',
  ]);

  Future<void> test_cycles() => assertAt(_cycles, [
    'await [[save(1)]]',
    'await [[held]]',
    'await [[save(3)]]',
  ]);

  // The answer does not hang on the order of the declarations.
  Future<void> test_cycles_turned() => assertAt(_cyclesTurned, [
    'await [[save(1)]]',
    'await [[save(3)]]',
    'await [[held]]',
  ]);

  Future<void> test_literals() => assertAt(_literals, [
    'await [[save(1)]]',
    'await [[save(2)]]',
    'await [[group]];\n    }));',
    'await [[group]];\n    }\n\n    await',
  ]);

  Future<void> test_returned() => assertAt(_returned, [
    '=> [[save(1)]]',
    '=> [[save(2)]]',
    '=> [[save(3)]]',
    '=> [[save(4)]]',
  ]);

  // A cleanup given by its name is told apart as one written right there.
  Future<void> test_places() async {
    const cleanup = "Don't wait for 'save' in a cleanup";
    const run = "Run the job with 'ctx.run' instead of the queue";
    const advice = {
      'save(1)': cleanup,
      'save(3)': cleanup,
      'save(4)': run,
      'await done;\n    }\n\n    return': run,
      'save(7)': run,
      'save(8)': run,
      'save(9)': run,
      'save(11)': run,
    };
    await assertDiagnostics(_places, [
      for (final MapEntry(key: span, value: text) in advice.entries)
        if (span.startsWith('await done'))
          lint(
            _places.indexOf(span) + 'await '.length,
            'done'.length,
            correctionContains: text,
          )
        else
          lint(_places.indexOf(span), span.length, correctionContains: text),
    ]);
  }

  Future<void> test_round_one() async {
    const cleanup = "Don't wait for 'save' in a cleanup";
    const run = "Run the job with 'ctx.run' instead of the queue";
    const advice = {
      'save(8)': run,
      'save(9)': run,
      'group;\n    }\n\n    return': run,
      'done;\n    });': run,
      'group;\n    }\n\n    ctx.onDispose': cleanup,
      'save(13)': run,
      'save(14)': run,
      'save(15)': run,
      'save(16)': run,
    };
    await assertDiagnostics(_roundOne, [
      for (final MapEntry(key: span, value: text) in advice.entries)
        if (span.startsWith('save'))
          lint(_roundOne.indexOf(span), span.length, correctionContains: text)
        else
          lint(
            _roundOne.indexOf('await $span') + 'await '.length,
            span.indexOf(';'),
            correctionContains: text,
          ),
    ]);
  }

  Future<void> test_lanes() => assertAt(_lanes, [
    'await [[like()]]',
    'await [[like()]].done;\n    }\n\n    await ctx.run',
  ]);

  // A chain of bodies, each starting the next as a child, is answered in
  // steps that grow with the chain: twice the bodies, about twice the steps.
  Future<void> test_scale_of_a_chain() async {
    const count = 40;
    final before = bodyGraphSteps;
    await assertAt(_chain(count), [
      for (var i = count - 1; i >= 0; i--) 'await [[save($i)]]',
    ]);
    expect(bodyGraphSteps - before, lessThan(_stepsPerBody * count));
  }

  // So is a ring of bodies, each starting the next, with a way in.
  Future<void> test_scale_of_a_ring() async {
    const count = 40;
    final before = bodyGraphSteps;
    await assertAt(_ring(count), [
      for (var i = 0; i < count; i++) 'await [[save($i)]]',
    ]);
    expect(bodyGraphSteps - before, lessThan(_stepsPerBody * count));
  }
}

/// The steps of the graph a body may take, linear in the bodies: a walk that
/// took them anew for each body would need as many as there are bodies.
const _stepsPerBody = 30;

/// [count] local bodies, each starting the next one as a child; the first is
/// queued.
String _chain(int count) =>
    '''
$_desk
  Job<void> chain() {
${[for (var i = count - 1; i >= 0; i--) '''
    Future<void> f$i(SoloContext<int, int> c) async {
${i + 1 < count ? '      await c.run(c.child<void>(f${i + 1}));\n' : ''}      await save($i).done;
    }
'''].join('\n')}
    return enqueue<int, void>(f0);
  }
}
''';

/// [count] local bodies in a ring, each starting the next one as a child;
/// the first is queued.
String _ring(int count) =>
    '''
$_desk
  Job<void> ring() {
${[for (var i = 0; i < count; i++) '    late final Future<void> Function(SoloContext<int, int>) f$i;'].join('\n')}
${[for (var i = 0; i < count; i++) '''
    f$i = (c) async {
      await c.run(c.child<void>(f${(i + 1) % count}));
      await save($i).done;
    };'''].join('\n')}
    return enqueue<int, void>(f0);
  }
}
''';

/// `bare_await` keeps quiet where `await_own_queue` reports a wait the graph
/// adds, and speaks where it does not. Task 27 of the tracker.
@reflectiveTest
class BareAwaitOnBodyGraphTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('bare_await');

  Future<void> test_named() => assertAt(_named, ['[[await]] save(11)']);

  Future<void> test_cycles() =>
      assertAt(_cycles, ['[[await]] save(4)', '[[await]] save(5)']);

  Future<void> test_literals() =>
      assertAt(_literals, ['[[await]] group;\n    }\n\n    return']);

  Future<void> test_round_one() => assertAt(_roundOne, [
    '[[await]] finished',
    '[[await]] save(7)',
    '[[await]] Future.wait(calls)',
    '[[await]] save(17)',
    '[[await]] f;',
    '[[await]] save(19)',
    '[[await]] save(20)',
    '[[await]] save(21)',
  ]);
}

/// `discarded_outcome` keeps quiet where `await_own_queue` reports a wait the
/// graph adds, and speaks where it does not. Task 27 of the tracker.
@reflectiveTest
class DiscardedOutcomeOnBodyGraphTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('discarded_outcome');

  Future<void> test_named() => assertAt(_named, [
    'save(7).[[done]]',
    'save(8).[[done]]',
    'save(11).[[done]]',
    'save(12).[[done]]',
  ]);

  Future<void> test_cycles() =>
      assertAt(_cycles, ['save(4).[[done]]', 'save(5).[[done]]']);

  Future<void> test_returned() => assertAt(_returned, ['=> [[task]]']);

  // A wait the graph does not take keeps its report: a condition a helper
  // nobody waits for returns, a `late` variable reading a job made before, a
  // name also called through an assignment, a child or a job started
  // elsewhere or also handed on.
  Future<void> test_round_one() => assertAt(_roundOne, [
    '=> [[task]]',
    'await [[finished]]',
    'save(6).[[done]]',
    'save(7).[[done]]',
    'save(17).[[done]]',
    'await [[f]];',
    'save(19).[[done]]',
    'save(20).[[done]]',
    'save(21).[[done]]',
  ]);

  Future<void> test_places() => assertAt(_places, [
    'save(2).[[done]]',
    'await [[done]];\n    }\n\n    unawaited',
    'save(10).[[done]]',
  ]);
}
