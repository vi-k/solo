// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:solo_lints/solo_lints.dart';
import 'package:solo_lints/src/context.dart'
    show
        bodyGraphSteps,
        heldConditionsRead,
        jobLanesAsked,
        startsAsked,
        unwaitedSteps;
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

/// A controller of two lanes and a pool, to be completed.
const _twoLanes = '''
import 'package:solo/solo.dart';

final class Desk extends SoloLanes<int> {
  Desk() : super(0) {
    _likes = lane('likes');
    _posts = lane('posts');
    _loads = pool('loads', concurrency: 1);
  }

  late final SoloLane<int> _likes;
  late final SoloLane<int> _posts;
  late final SoloPool<int> _loads;

  Job<void> save(int n) => _likes.enqueue<int, void>((ctx) async {});

  Job<void> post(int n) => _posts.enqueue<int, void>((ctx) async {});

  Job<void> load(int n) => _loads.enqueue<int, void>((ctx) async {});

''';

/// The lane of a job started in the job of a body is the lane of the body: a
/// child, a handler of `each` and a `job(...)` the context runs. The handler
/// of an accumulator runs in the lane it is made of. A form named `Free` ends,
/// one named `Unknown` the rule does not know; on a real queue every other one
/// never ends.
const _inLanes =
    '''
$_twoLanes
  late final _batch = _likes.collect<int, int, void>((ctx, events) async {
    await save(20).done;
  });

  late final _batchOtherFree = _likes.collect<int, int, void>((
    ctx,
    events,
  ) async {
    await post(21).done;
  });

  late final _sum = _loads.accumulate<int, int, void>((ctx, event) async {
    await load(22).done;
  }, merge: (a, b) => a + b);

  late final _batchNamed = () {
    Future<void> step(SoloContext<int, int> ctx, List<int> events) async {
      await save(23).done;
    }

    return _likes.collect<int, int, void>(step);
  }();

  Job<void> child() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((c) async {
        await save(1).done;
      }),
    );
  });

  Job<void> childOtherFree() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((c) async {
        await post(2).done;
      }),
    );
  });

  Job<void> handler() => _likes.enqueue<int, void>((ctx) async {
    await ctx.each(Stream.fromIterable([1]), (c, _) async {
      await save(3).done;
    }).value;
  });

  Job<void> handlerOtherFree() => _likes.enqueue<int, void>((ctx) async {
    await ctx.each(Stream.fromIterable([1]), (c, _) async {
      await post(4).done;
    }).value;
  });

  Job<void> grandchild() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await c.each(Stream.fromIterable([1]), (d, _) async {
        await save(5).done;
      }).value;
    });
    await ctx.run(kid);
  });

  Job<void> queuedElsewhereFree() => _likes.enqueue<int, void>((ctx) async {
    _likes.enqueueJob(
      ctx.child<void>((c) async {
        await c.run(
          c.child<void>((d) async {
            await post(6).done;
          }),
        );
      }),
    );
  });

  Job<void> ranOrQueued(bool flag) => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(7).done;
    });
    if (flag) {
      await ctx.run(kid);
    } else {
      _likes.enqueueJob(kid);
    }
  });

  Job<void> inPool() => _loads.enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((c) async {
        await load(8).done;
      }),
    );
  });

  Job<void> jobInLane() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(
      _likes.job<int, void>((c) async {
        await save(9).done;
      }),
    );
  });

  Job<void> jobInLaneOtherFree() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(
      _likes.job<int, void>((c) async {
        await post(10).done;
      }),
    );
  });

  Job<void> named() => _likes.enqueue<int, void>((ctx) async {
    Future<void> step(JobContext c) async {
      await save(11).done;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> namedOtherFree() => _likes.enqueue<int, void>((ctx) async {
    Future<void> step(JobContext c) async {
      await post(12).done;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Future<void> _step(SoloContext<int, int> ctx) async {
    await ctx.run(
      ctx.child<void>((c) async {
        await save(13).done;
      }),
    );
  }

  Job<void> viaMethod() => _likes.enqueue<int, void>(_step);

  Future<void> _both(SoloContext<int, int> ctx) async {
    await ctx.run(
      ctx.child<void>((c) async {
        await save(14).done;
      }),
    );
  }

  Job<void> viaBothLikesUnknown() => _likes.enqueue<int, void>(_both);

  Job<void> viaBothPostsUnknown() => _posts.enqueue<int, void>(_both);

  Job<void> action() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((c) async {
        c.onDispose(() async {
          await save(15).done;
        });
        await c.join(() => save(16).done);
      }),
    );
  });

  Job<void> collected() => _batch.add(1);

  Job<void> collectedOtherFree() => _batchOtherFree.add(1);

  Job<void> accumulated() => _sum.add(1);

  Job<void> collectedNamed() => _batchNamed.add(1);

  Job<void> heldJob() => _likes.enqueue<int, void>((ctx) async {
    final kid = _posts.job<int, void>((c) async {
      await save(24).done;
    });
    ctx.start(kid);
  });

  Job<void> queuedInPostsFree() => _likes.enqueue<int, void>((ctx) async {
    final kid = _posts.job<int, void>((c) async {
      await save(25).done;
    });
    _posts.enqueueJob(kid);
  });

  Job<void> queuedInPosts() => _likes.enqueue<int, void>((ctx) async {
    final kid = _posts.job<int, void>((c) async {
      await post(26).done;
    });
    _posts.enqueueJob(kid);
  });

  Job<void> ranOrPostsUnknown(bool flag) =>
      _likes.enqueue<int, void>((ctx) async {
        final kid = _posts.job<int, void>((c) async {
          await save(27).done;
        });
        if (flag) {
          await ctx.run(kid);
        } else {
          _posts.enqueueJob(kid);
        }
      });
  Job<void> startedAndReturned() => _likes.enqueue<int, Object>((ctx) async {
    final made = _posts.job<int, void>((c) async {
      await save(28).done;
    });
    ctx.start(made);
    return made;
  });

  Job<void> ranByPostsFree() => _likes.enqueue<int, void>((ctx) async {
    final made = _likes.job<int, void>((c) async {
      await save(30).done;
    });
    _posts.enqueue<int, void>((p) async {
      await p.run(made);
    });
  });

  Job<void> madeElsewhereUnknown() => _likes.enqueueJob(made());

  SoloJob<void> made() => _likes.job<int, void>((c) async {
    await save(29).done;
  });

  Job<void> jobInNamed() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        _likes.job<int, void>((c) async {
          await save(61).done;
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> heldJobInNamed() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = _posts.job<int, void>((c) async {
        await c.run(
          c.child<void>((d) async {
            await save(62).done;
          }),
        );
      });
      await ctx.run(kid);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> jobInNamedOtherFree() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        _likes.job<int, void>((c) async {
          await post(63).done;
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> jobInNamedOfTwoUnknown(bool flag) {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        _likes.job<int, void>((c) async {
          await save(64).done;
        }),
      );
    }

    return flag
        ? _likes.enqueue<int, void>(step)
        : _posts.enqueue<int, void>(step);
  }

  Job<void> jobInACycle() {
    var depth = 1;
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        _likes.job<int, void>((c) async {
          if (depth-- > 0) {
            await step(c);
          } else {
            await save(65).done;
          }
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> jobInACycleOtherFree() {
    var depth = 1;
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        _likes.job<int, void>((c) async {
          if (depth-- > 0) {
            await step(c);
          } else {
            await post(66).done;
          }
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> returnedInNamed() {
    Future<Object> step(SoloContext<int, int> ctx) async {
      final made = _likes.job<int, void>((c) async {
        await save(67).done;
      });
      ctx.start(made);
      return made;
    }

    return _likes.enqueue<int, Object>(step);
  }

  Job<void> returnedOnlyFree() {
    Future<Object> step(SoloContext<int, int> ctx) async {
      final made = _likes.job<int, void>((c) async {
        await post(68).done;
      });
      return made;
    }

    return _likes.enqueue<int, Object>(step);
  }

  void inPosts(Future<void> Function(SoloContext<int, void> ctx) body) =>
      _posts.enqueue<int, void>(body);

  Job<void> startedElsewhereUnknown(bool flag) {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = _likes.job<int, void>((c) async {
        await save(69).done;
      });
      if (flag) {
        inPosts((p) async {
          await p.run(kid);
        });
      } else {
        await ctx.run(kid);
      }
    }

    return _likes.enqueue<int, void>(step);
  }
  Job<void> childLaunchedByLocal() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(120).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(kid);
      }

      await launch(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> jobLaunchedByLocal() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final made = _likes.job<int, void>((c) async {
        await save(121).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(made);
      }

      await launch(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchedInALiteral() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(122).done;
    });
    Future<void> launch(SoloContext<int, void> c) async {
      await c.run(kid);
    }

    await launch(ctx);
  });

  SoloContext<int, void>? _launchCtx;

  Job<void> launchGivenAFieldUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      _launchCtx = ctx;
      final kid = ctx.child<void>((c) async {
        await save(125).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(kid);
      }

      await launch(_launchCtx ?? ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchAGeneratorUnheard() => _likes.enqueue<int, void>((ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(130).done;
      });
    Stream<int> launch(SoloContext<int, void> c) async* {
      await c.run(kid);
      yield 1;
    }

    await ctx.join<Stream<int>>(() => launch(ctx));
    await ctx.join(() => kid.cancel());
  });

  Job<void> launchForwardedTwice(bool flag) {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(131).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(kid);
      }

      Future<void> forward(SoloContext<int, void> c) async {
        if (flag) {
          await launch(c);
          return;
        }
        await launch(c);
      }

      await forward(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchInParentheses() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(132).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(kid);
      }

      await (launch)(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchHeldInAFinal() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(133).done;
      });
      final launch = (SoloContext<int, void> c) async {
        await c.run(kid);
      };
      await launch(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchKept() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(134).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(kid);
      }

      final kept = launch;
      await kept(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchRecursive() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(135).done;
      });
      Future<void> launch(SoloContext<int, void> c, int n) async {
        if (n > 0) return launch(c, n - 1);
        await c.run(kid);
      }

      await launch(ctx, 1);
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchOnlyRoundUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(136).done;
      });
      // ignore: unused_element
      Future<void> launch(SoloContext<int, void> c, int n) async {
        if (n > 0) return launch(c, n - 1);
        await c.run(kid);
      }
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> launchAssignedAndCalledUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>((c) async {
        await save(137).done;
      });
      Future<void> launch(SoloContext<int, void> c) async {
        await c.run(kid);
      }

      Future<void> Function(SoloContext<int, void>)? pending;
      await (pending = launch)(ctx);
      await pending(ctx);
    }

    return _likes.enqueue<int, void>(step);
  }
  Job<void> literalOnlyRoundUnknown() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(140).done;
    });
    // ignore: unused_element
    Future<void> launch(SoloContext<int, void> c, int n) async {
      if (n > 0) return launch(c, n - 1);
      await c.run(kid);
    }
  });

  Job<void> literalAssignedAndCalledUnknown() =>
      _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(141).done;
    });
    Future<void> launch(SoloContext<int, void> c) async {
      await c.run(kid);
    }

    Future<void> Function(SoloContext<int, void>)? pending;
    await (pending = launch)(_launchCtx ?? ctx);
    await pending(ctx);
  });

  Job<void> literalGivenAFieldUnknown() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(142).done;
    });
    Future<void> launch(SoloContext<int, void> c) async {
      await c.run(kid);
    }

    await launch(ctx);
    await launch(_launchCtx ?? ctx);
  });

  Job<void> literalForwardedTwice(bool flag) =>
      _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(143).done;
    });
    Future<void> launch(SoloContext<int, void> c) async {
      await c.run(kid);
    }

    Future<void> forward(SoloContext<int, void> c) async {
      if (flag) {
        await launch(c);
        return;
      }
      await launch(c);
    }

    await forward(ctx);
  });

  Job<void> handlerMethodInLane() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.each(Stream.fromIterable([1]), _laneHandlerSaves);
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _laneHandlerSaves(SoloContext<int, void> c, int event) async {
    await save(85).done;
  }

  Job<void> handlerMethodInLaneOtherFree() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.each(Stream.fromIterable([1]), _laneHandlerPosts);
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _laneHandlerPosts(SoloContext<int, void> c, int event) async {
    await post(86).done;
  }

  Job<void> childMethodInTwoLanesUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_twoLaneChild));
    }

    _posts.enqueue<int, void>(step);
    return _likes.enqueue<int, void>(step);
  }

  Future<void> _twoLaneChild(SoloContext<int, void> c) async {
    await save(87).done;
  }
  Job<void> methodInTwoPlacesUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_twoPlaces));
    }

    _posts.enqueue<int, void>(_twoPlaces);
    return _likes.enqueue<int, void>(step);
  }

  Future<void> _twoPlaces(SoloContext<int, void> c) async {
    await save(88).done;
  }

  Job<void> childMethodNeverStartedFree() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final kid = ctx.child<void>(_neverStarted);
      kid.hashCode;
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _neverStarted(SoloContext<int, void> c) async {
    await save(89).done;
  }

  Job<void> literalInChildMethodUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_holdsALiteral));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _holdsALiteral(SoloContext<int, void> c) async {
    await c.run(c.child<void>((d) async {
      await save(90).done;
    }));
  }
  Job<void> methodQueuedAndAChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_bothWays));
    }

    _likes.enqueue<int, void>(_bothWays);
    return _likes.enqueue<int, void>(step);
  }

  Future<void> _bothWays(SoloContext<int, void> c) async {
    await save(91).done;
  }
  Job<void> childStartedByOther() {
    Future<void> step(SoloContext<int, void> a) async {
      _posts.enqueue<int, void>((b) async {
        await b.run(a.child<void>(_startedByB));
      });
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _startedByB(SoloContext<int, void> c) async {
    await save(92).done;
    await post(93).done;
  }

  SoloContext<int, void>? _parentCtx;

  Job<void> assigningChildMethod() {
    Future<void> step(SoloContext<int, void> ctx) async {
      _parentCtx = ctx;
      await ctx.run(ctx.child<void>(_assigns));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _assigns(SoloContext<int, void> c) async {
    c = _parentCtx!;
    await save(94).done;
  }

  Job<void> inUnstartedChildFree() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final pending = ctx.child<void>((inner) async {
        await ctx.run(ctx.child<void>(_inUnstarted));
      });
      pending.cancel();
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _inUnstarted(SoloContext<int, void> c) async {
    await save(95).done;
  }

  Job<void> childOrJobInALane(bool flag) {
    Future<void> step(SoloContext<int, int> ctx) async {
      if (flag) {
        await ctx.run(ctx.child<void>(_childOrJob));
      } else {
        await ctx.run(_likes.job<int, void>(_childOrJob));
      }
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _childOrJob(SoloContext<int, int> c) async {
    await save(96).done;
  }

  Job<void> childMethodInAJob() {
    Future<void> step(SoloContext<int, int> a) async {
      await a.run(
        _likes.job<int, void>((b) async {
          await b.run(b.child<void>(_inJobChild));
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _inJobChild(SoloContext<int, int> c) async {
    await save(97).done;
  }
  Job<void> startedAndReturnedMethod() {
    Future<Object> step(SoloContext<int, int> ctx) async {
      final made = _likes.job<int, void>(_returnedJob);
      ctx.start(made);
      return made;
    }

    return _likes.enqueue<int, Object>(step);
  }

  Future<void> _returnedJob(SoloContext<int, int> c) async {
    await save(98).done;
  }

  Job<void> jobInOtherJoinUnknown() {
    Future<void> step(SoloContext<int, void> a) async {
      final other = _posts.enqueue<int, void>((b) async {
        await a.join(() async {
          await b.run(_likes.job<int, void>(_crossedJob));
        });
      });
      await other.done;
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _crossedJob(SoloContext<int, int> c) async {
    await post(99).done;
  }
  Job<void> namedActionChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      Future<void> action() async {
        await ctx.run(ctx.child<void>(_actionChild));
      }

      await ctx.join(action);
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _actionChild(SoloContext<int, void> c) async {
    await save(100).done;
  }

  Job<void> namedActionHandler() {
    Future<void> step(SoloContext<int, void> ctx) async {
      Future<void> action() async {
        await ctx.each(Stream.fromIterable([1]), _actionHandler);
      }

      await ctx.join(action);
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _actionHandler(SoloContext<int, void> c, int event) async {
    await save(101).done;
  }

  Job<void> childOfParentInChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        ctx.child<void>((inner) async {
          await ctx.run(ctx.child<void>(_parentsChild));
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _parentsChild(SoloContext<int, void> c) async {
    await save(102).done;
  }

  Job<void> assigningReturns() {
    Future<void> step(SoloContext<int, void> ctx) async {
      _parentCtx = ctx;
      await ctx.run(ctx.child<void>(_assignsAndReturns));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _assignsAndReturns(SoloContext<int, void> c) {
    c = _parentCtx!;
    return save(103).done;
  }
  Job<void> childOfNamedChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      Future<void> inner(SoloContext<int, void> c) async {
        await c.run(ctx.child<void>(_namedChildsChild));
      }

      await ctx.run(ctx.child<void>(inner));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _namedChildsChild(SoloContext<int, void> c) async {
    await save(106).done;
  }

  Job<void> handlerOfNamedChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      Future<void> inner(SoloContext<int, void> c) async {
        await ctx.each(Stream.fromIterable([1]), _namedChildsHandler);
      }

      await ctx.run(ctx.child<void>(inner));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _namedChildsHandler(SoloContext<int, void> c, int e) async {
    await save(107).done;
  }

  Job<void> parentJoinInChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        ctx.child<void>((inner) async {
          await ctx.join(() async {
            await ctx.run(ctx.child<void>(_joinedChild));
          });
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _joinedChild(SoloContext<int, void> c) async {
    await save(108).done;
  }

  Job<void> literalOfNamedChild() {
    Future<void> step(SoloContext<int, void> ctx) async {
      Future<void> inner(SoloContext<int, void> c) async {
        await c.run(ctx.child<void>((d) async {
          await save(109).done;
        }));
      }

      await ctx.run(ctx.child<void>(inner));
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> handlerOfParentInChildAction() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        ctx.child<void>((inner) async {
          await inner.join(() async {
            await ctx.each(Stream.fromIterable([1]), _parentsHandlerInAction);
          });
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _parentsHandlerInAction(SoloContext<int, void> c, int e) async {
    await save(104).done;
  }

  Job<void> literalChildOfParentInChildAction() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(
        ctx.child<void>((inner) async {
          await inner.join(() async {
            await ctx.run(ctx.child<void>((c) async {
              await save(105).done;
            }));
          });
        }),
      );
    }

    return _likes.enqueue<int, void>(step);
  }

  Job<void> methodHeldInALocalUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      final body = _heldMethod;
      await ctx.run(ctx.child<void>(body));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _heldMethod(SoloContext<int, void> c) async {
    await save(110).done;
  }

  Job<void> methodsInACycleUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_cycleA));
    }

    return _likes.enqueue<int, void>(step);
  }

  Future<void> _cycleA(SoloContext<int, void> c) async {
    if (c.hashCode == 0) await c.run(c.child<void>(_cycleB));
    await save(111).done;
  }

  Future<void> _cycleB(SoloContext<int, void> c) async {
    await c.run(c.child<void>(_cycleA));
  }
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

/// The forms of the second round of review of task 27: a future is the job's
/// own by where the call that queues its job is written, whatever group,
/// condition or second name holds it; a child runs where it is started; what
/// a function waits for, through any name. A form that ends has `Free` in its
/// name, and one the graph does not know `Unknown`: a job handed on, a body
/// given on by a call. On a real
/// queue every other one never ends.
const _roundTwo =
    '''
$_desk
  Job<void> lateListFree() {
    final calls = [save(1).value];
    late final listed = Future.wait(calls);
    Future<void> step(SoloContext<int, int> c) async {
      await listed;
    }

    return enqueue<int, void>(step);
  }

  Job<void> lateRecordFree() {
    final calls = (save(2).value, Future<void>.value());
    late final paired = calls.wait;
    Future<void> step(SoloContext<int, int> c) async {
      await paired;
    }

    return enqueue<int, void>(step);
  }

  Job<void> theirConditionFree(bool flag) =>
      other.enqueue<int, void>((foreign) async {
        final f = flag ? save(3).done : save(4).done;
        Future<void> finish() async {
          await f;
        }

        await enqueue<int, void>((own1) => own1.join(finish)).value;
      });

  Job<void> theirGroupFree() => other.enqueue<int, void>((foreign) async {
    final group = Future.wait([save(5).value]);
    Future<void> finish() async {
      await group;
    }

    await enqueue<int, void>((own2) => own2.join(finish)).value;
  });

  Job<void> theirFutureFree() => other.enqueue<int, void>((foreign) async {
    final f = save(6).done;
    Future<void> finish() async {
      await f;
    }

    await enqueue<int, void>((own3) => own3.join(finish)).value;
  });

  Job<void> startedInJoin() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(7).done;
    }

    final kid = ctx.child<void>(step);
    await ctx.join(() => ctx.run(kid));
  });

  Job<void> jobStartedInNamedJoin() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(8).done;
    }

    final kid = job<int, void>(step);
    Future<void> launch() => ctx.run(kid);
    await ctx.join(launch);
  });

  Job<void> jobMadeInMethod() {
    Future<void> step(SoloContext<int, int> c) async {
      await save(9).done;
    }

    final kid = job<int, void>(step);
    return enqueue<int, void>((ctx) async {
      await ctx.run(kid);
    });
  }

  Job<void> arrowPrepares() => enqueue<int, void>((ctx) async {
    Future<void> work(SoloContext<int, int> c) async {
      await save(10).done;
    }

    late final Future<void> Function(SoloContext<int, int>) step;
    void prepare() => step = work;
    prepare();
    await ctx.run(ctx.child<void>(step));
  });

  Job<void> arrowPreparesLater() => enqueue<int, void>((ctx) async {
    late final Future<void> Function(SoloContext<int, int>) step;
    Future<void> prepare() async => step = (c) async {
      await save(11).done;
    };
    await ctx.join(prepare);
    await ctx.run(ctx.child<void>(step));
  });

  Job<void> literalUnawaitedFree() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(12).value]);
    unawaited(ctx.join(() async {
      await group;
    }));
  });

  Job<void> conditionInChild(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(13).done : save(14).done;
    Future<void> step(SoloContext<int, int> c) async {
      await task;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> conditionInCall(bool flag) => enqueue<int, void>((ctx) async {
    final task1 = flag ? save(15).done : save(16).done;
    Future<void> step(SoloContext<int, int> c) async {
      await task1;
    }

    await step(ctx);
  });

  Job<void> lateCondition(bool flag) {
    late final task2 = flag ? save(17).done : save(18).done;
    Future<void> step(SoloContext<int, int> c) async {
      await task2;
    }

    return enqueue<int, void>(step);
  }

  Job<void> conditionBeforeFree(bool flag) {
    final task3 = flag ? save(19).done : save(20).done;
    Future<void> step(SoloContext<int, int> c) async {
      await task3;
    }

    return enqueue<int, void>(step);
  }

  Job<void> deepInHeldJob() => enqueue<int, void>((ctx) async {
    final done1 = save(21).done;
    final kid = job<int, void>((c) async {
      Future<void> finish() async {
        await done1;
      }

      await c.join(finish);
    });
    await ctx.run(kid);
  });

  Job<void> literalInHeldJob() => enqueue<int, void>((ctx) async {
    final group1 = Future.wait([save(22).value]);
    final kid = job<int, void>((c) async {
      await c.join(() async {
        await group1;
      });
    });
    await ctx.run(kid);
  });

  Job<void> grandchildOfHeldJob() => enqueue<int, void>((ctx) async {
    final done2 = save(23).done;
    final kid = job<int, void>((c) async {
      await c.run(c.child<void>((k) async {
        await done2;
      }));
    });
    ctx.start(kid);
  });

  Job<void> listNamedAgain() => enqueue<int, void>((ctx) async {
    Future<void> finish() async {
      await save(24).done;
    }

    final calls = [ctx.join(finish)];
    final work = calls;
    await Future.wait(work);
  });

  Job<void> recordNamedAgain() => enqueue<int, void>((ctx) async {
    Future<void> finish() async {
      await save(25).done;
    }

    final calls = (ctx.join(finish), Future<void>.value());
    final work = calls;
    await work.wait;
  });

  Job<void> eitherJoin(bool flag) => enqueue<int, void>((ctx) async {
    Future<void> finish() async {
      await save(26).done;
    }

    await (flag ? ctx.join(finish) : ctx.pause(Duration.zero));
  });

  Job<void> futureNamedAgain() => enqueue<int, void>((ctx) async {
    final a = save(27).done;
    final b = a;
    Future<void> step(SoloContext<int, int> c) async {
      await b;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> lateThroughLate() {
    late final first = save(28).value;
    late final both = Future.wait([first]);
    Future<void> step(SoloContext<int, int> c) async {
      await both;
    }

    return enqueue<int, void>(step);
  }

  Job<void> lateReadBeforeFree() {
    late final first = save(29).value;
    late final both1 = Future.wait([first]);
    unawaited(first);
    Future<void> step(SoloContext<int, int> c) async {
      await both1;
    }

    return enqueue<int, void>(step);
  }

  Job<void> lateInPart() {
    late final done3 = save(30).done;
    Future<void> step(SoloContext<int, int> c) async {
      await c.join(() async {
        await done3;
      });
    }

    return enqueue<int, void>(step);
  }

  Job<void> tidyFromCancel() => enqueue<int, void>((ctx) async {
    final group2 = Future.wait([save(31).value]);
    ctx.onCancel(() {
      ctx.onDispose(() async {
        await group2;
      });
    });
  });

  Job<void> handedOnUnknown() => enqueue<int, void>((ctx) async {
    final done4 = save(32).done;
    final kid = job<int, void>((c) async {
      await done4;
    });
    _keep(kid);
    await ctx.run(kid);
  });

  void everyGroupFree() {
    late final done5 = save(33).done;
    Future<void> step(SoloContext<int, int> c, List<int> group) async {
      await done5;
    }

    final items = collect<int, int, void>(step);
    _keep(items);
  }

  Future<void> lateInLoopFree(int n) async {
    late final done6 = save(34).done;
    Future<void> step(SoloContext<int, int> c) async {
      if (n-- > 1) {
        unawaited(done6);
      } else {
        await done6;
      }
    }

    for (var i = 0; i < 2; i++) {
      await enqueue<int, void>(step).value;
    }
  }

  Job<void> alsoInUnawaited(bool flag) =>
      enqueue<int, void>((ctx) async {
        final done7 = save(35).done;
        final kid = job<int, void>((c) async {
          await done7;
        });
        if (flag) {
          await ctx.run(kid);
        } else {
          unawaited(ctx.join(() async {
            ctx.start(kid);
          }));
        }
      });

  Job<void> arrowReturnsUnknown(bool flag) => enqueue<int, void>((ctx) async {
    Future<void> work(SoloContext<int, int> c) async {
      await save(36).done;
    }

    late final Future<void> Function(SoloContext<int, int>) step;
    Future<void> Function(SoloContext<int, int>) prepare() => step = work;
    unawaited(other.enqueue<int, void>(prepare()).done);
    if (flag) await ctx.run(ctx.child<void>(step));
  });

  void _keep(Object kid) {}
}
''';

/// Groups in groups and in conditions, conditions of calls that hand an
/// outcome back, second names, and a method: the rule that keeps quiet takes
/// apart what `await_own_queue` does. `otherJobRunsFree` ends, and so does
/// `asBefore`, which the rule reported before the graph and reports still,
/// task 37 of the tracker.
const _held =
    '''
$_desk
  Job<void> nestedGroup() => enqueue<int, void>((ctx) async {
    final g0 = Future.wait([save(1).value]);
    final g1 = Future.wait([g0]);
    Future<void> step(SoloContext<int, int> c) async {
      await g1;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> conditionOfGroup(bool flag) => enqueue<int, void>((ctx) async {
    final g2 = Future.wait([save(2).value]);
    final t2 = flag ? g2 : Future.wait([save(3).value]);
    Future<void> step(SoloContext<int, int> c) async {
      await t2;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> conditionOfGroupHere(bool flag) => enqueue<int, void>((ctx) async {
    final g3 = Future.wait([save(4).value]);
    final t3 = flag ? g3 : Future.wait([save(5).value]);
    await t3;
  });

  Job<void> eitherOutcome(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> a() => save(6).done;
    Future<Outcome<void>> b() => save(7).done;
    await (flag ? ctx.join(a) : ctx.join(b));
  });

  Job<void> groupOutcome() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> a() => save(8).done;
    await Future.wait([ctx.join(a)]);
  });

  Job<void> heldAgain() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> a() => save(9).done;
    final p = ctx.join(a);
    final q = p;
    await q;
  });

  Future<void> _body(SoloContext<int, int> ctx) async {
    final a = save(10).done;
    final b = a;
    await b;
  }

  Job<void> method() => enqueue<int, void>(_body);

  Job<void> tidyNamed() => enqueue<int, void>((ctx) async {
    final g4 = Future.wait([save(11).value]);
    Future<void> tidy() async {
      await g4;
    }

    ctx.unattended(() {
      ctx.onDispose(tidy);
    });
  });

  Job<void> forward() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> inner() => save(12).done;
    Future<Outcome<void>> outer(SoloContext<int, int> c) async {
      final held = c.join(inner);
      return held;
    }

    await outer(ctx);
  });

  Job<void> otherJobRunsFree() => enqueue<int, void>((ctx) async {
    final f6 = save(14).done;
    Future<void> step(SoloContext<int, int> c) async {
      await f6;
    }

    final kid = job<int, void>(step);
    unawaited(enqueue<int, void>((c2) async {
      await c2.run(kid);
    }).done);
  });

  Job<void> eitherTheirs(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> a() => save(15).done;
    Future<Outcome<void>> b() => other.save(16).done;
    await (flag ? ctx.join(a) : ctx.join(b));
  });

  Job<void> droppedFree(bool flag) => enqueue<int, void>((ctx) async {
    final t4 = flag ? save(17).done : save(18).done;
    final g5 = Future.wait([t4]);
    unawaited(ctx.join(() async {
      await Future.wait([g5, t4]);
    }));
  });
}
''';

/// Generators, lists and records a child groups, functions given type
/// arguments, and actions picked of a name and a literal. A form named `Free`
/// ends; on a real queue every other one never does.
const _roundThree =
    '''
$_desk
  Job<void> generatorFree() => enqueue<int, void>((ctx) async {
    Stream<int> events() async* {
      await save(1).done;
      yield 1;
    }

    Stream<int> ticks(SoloContext<int, int> c) async* {
      await save(2).done;
      yield 2;
    }

    final both = [
      await ctx.join<Stream<int>>(events),
      await ctx.join<Stream<int>>(() => ticks(ctx)),
    ];
    both.clear();
  });

  Job<void> listInChild() => enqueue<int, void>((ctx) async {
    final calls = [save(3).done];
    Future<void> step(SoloContext<int, int> c) async {
      await Future.wait(calls);
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> recordInChild() => enqueue<int, void>((ctx) async {
    final pair = (save(4).done, other.save(5).done);
    await ctx.run(
      ctx.child<void>((c) async {
        await pair.wait;
      }),
    );
  });

  Job<void> listInAction() => enqueue<int, void>((ctx) async {
    final items = [save(6).value];
    final same = items;
    await ctx.join(() => same.wait);
  });

  Job<void> listBeforeFree() {
    final before = [save(7).done];
    return enqueue<int, void>((ctx) async {
      Future<void> step(SoloContext<int, int> c) async {
        await Future.wait(before);
      }

      await ctx.run(ctx.child<void>(step));
    });
  }

  Job<void> listClearedFree() => enqueue<int, void>((ctx) async {
    final cleared = [save(8).done];
    Future<void> step(SoloContext<int, int> c) async {
      await Future.wait(cleared);
    }

    cleared.clear();
    await ctx.run(ctx.child<void>(step));
  });

  Job<void> genericAlias() => enqueue<int, void>((ctx) async {
    Future<void> step<T>(SoloContext<int, int> c) async {
      await save(9).done;
    }

    final body = step<int>;
    await ctx.run(ctx.child<void>(body));
  });

  Job<void> genericTyped() => enqueue<int, void>((ctx) async {
    Future<void> step<T>(SoloContext<int, int> c) async {
      await save(10).done;
    }

    final Future<void> Function(SoloContext<int, int>) body = (step);
    await ctx.run(ctx.child<void>(body));
  });

  Job<void> genericTheirsFree() => enqueue<int, void>((ctx) async {
    Future<void> step<T>(SoloContext<int, int> c) async {
      await save(11).done;
    }

    final body = step<int>;
    unawaited(other.enqueue<int, void>(body).done);
  });

  Job<void> nameOrLiteral(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(12).done;
    await ctx.join(flag ? finish : () => save(13).done);
  });

  Job<void> genericAction() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish<T>() => save(14).done;
    await ctx.join(finish<int>);
  });

  Job<void> genericSecondName() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish<T>() => save(18).done;
    final act = finish<int>;
    await ctx.join(act);
  });

  Job<void> literalInNamed() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => ctx.join(() => save(15).done);
    await ctx.join(finish);
  });

  Job<void> literalTheirs(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(16).done;
    await ctx.join(flag ? finish : () => other.save(17).done);
  });
}
''';

/// Cleanups, actions and children a child gives to the context of its
/// parent, task 24 of the tracker: the job of the parent waits for them. A
/// form named `Free` ends, `Unknown` is one the graph does not know; on a real
/// queue every other one never ends.
const _lent =
    '''
$_desk
  Job<void> cleanup() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        ctx.onDispose(() => save(1).done);
      }),
    );
  });

  Job<void> cleanupNamed() => enqueue<int, void>((ctx) async {
    Future<void> tidy() async {
      await save(2).done;
    }

    Future<void> step(SoloContext<int, int> child) async {
      ctx.onDispose(tidy);
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> action() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        await ctx.join(() => save(3).done);
      }),
    );
  });

  Job<void> actionInGrandchild() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(4).done;
    Future<void> inner(SoloContext<int, int> c) async {
      await ctx.join(finish);
    }

    Future<void> outer(SoloContext<int, int> c) async {
      await c.run(c.child<void>(inner));
    }

    await ctx.run(ctx.child<void>(outer));
  });

  Job<void> childOfParent() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(5).done;
    }

    await ctx.run(
      ctx.child<void>((child) async {
        await ctx.run(ctx.child<void>(step));
      }),
    );
  });

  Job<void> ring() => enqueue<int, void>((ctx) async {
    var left = 2;
    Future<void> tidy() async {
      await save(9).done;
    }

    Future<void> step(SoloContext<int, int> c) async {
      ctx.onDispose(tidy);
      if (left-- > 0) await c.run(c.child<void>(step));
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> ringOnParent() => enqueue<int, void>((ctx) async {
    var left = 2;
    Future<void> step(SoloContext<int, int> c) async {
      if (left-- > 0) await ctx.run(ctx.child<void>(step));
      await save(10).done;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> ringElsewhereUnknown() => other.enqueue<int, void>((far) async {
    unawaited(
      enqueue<int, void>((ctx) async {
        var left = 1;
        Future<void> step(SoloContext<int, int> c) async {
          if (left-- > 0) far.start(far.child<void>(step));
          await save(11).done;
        }

        await ctx.run(ctx.child<void>(step));
      }).done,
    );
  });

  Job<void> actionDroppedFree() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        unawaited(ctx.join(() => save(6).done));
      }),
    );
  });

  Job<void> queuedLaterFree() => enqueue<int, void>((ctx) async {
    Future<void> tidy() async {
      await save(7).done;
    }

    unawaited(
      enqueue<int, void>((next) async {
        ctx.onDispose(tidy);
      }).done,
    );
  });

  Job<void> eitherWayUnknown(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(8).done;
    Future<void> step(SoloContext<int, int> c) async {
      await ctx.join(finish);
    }

    if (flag) await ctx.run(ctx.child<void>(step));
    unawaited(enqueue<int, void>(step).done);
  });
}
''';

/// Contexts a body assigns to, task 38 of the tracker: the name may stand for
/// the context of another job. A form named `Free` ends, `Unknown` is one the
/// rule does not tell; on a real queue every other one never ends.
const _assigned =
    '''
$_desk
  Job<void> childFree() => other.enqueue<int, void>((parent) async {
    await enqueue<int, void>((ctx) async {
      ctx = parent;
      ctx.start(
        ctx.child<void>((c) async {
          await save(1).done;
        }),
      );
    }).value;
  });

  Job<void> cleanupFree() => other.enqueue<int, void>((parent) async {
    await enqueue<int, void>((ctx) async {
      (ctx, _) = (parent, 1);
      ctx.onDispose(() => save(2).done);
    }).value;
  });

  Job<void> pickedFree() => other.enqueue<int, void>((parent) async {
    await enqueue<int, void>((ctx) async {
      for (ctx in [parent]) {
        ctx.onDispose(() => save(3).done);
      }
    }).value;
  });

  Job<void> namedFree() => other.enqueue<int, void>((parent) async {
    Future<void> step(SoloContext<int, int> ctx) async {
      ctx = parent;
      ctx.onDispose(() => save(4).done);
    }

    await enqueue<int, void>(step).value;
  });

  Job<void> childUnknown() => other.enqueue<int, void>((parent) async {
    await enqueue<int, void>((ctx) async {
      ctx = parent;
      await ctx.run(
        ctx.child<void>((c) async {
          await save(5).done;
        }),
      );
    }).value;
  });

  Job<void> otherVariable() => enqueue<int, void>((ctx) async {
    var own = ctx;
    own = ctx;
    ctx.onDispose(() => save(6).done);
    own.state;
  });

  Future<void> _step(SoloContext<int, int> ctx) async {
    ctx = shared;
    await save(7).done;
  }

  Job<void> method() => other.enqueue<int, void>((parent) async {
    shared = parent;
    await enqueue<int, void>(_step).value;
  });

  Job<void> literal() => other.enqueue<int, void>((parent) async {
    await enqueue<int, void>((ctx) async {
      ctx = parent;
      await save(8).done;
    }).value;
  });

  Job<void> incrementedFree() => other.enqueue<int, void>((parent) async {
    shared = parent;
    await enqueue<int, void>((ctx) async {
      ctx++;
      ctx.onDispose(() => save(9).done);
    }).value;
  });

  Job<void> decrementedFree() => other.enqueue<int, void>((parent) async {
    shared = parent;
    await enqueue<int, void>((ctx) async {
      --ctx;
      ctx.onDispose(() => save(10).done);
    }).value;
  });
}

late SoloContext<int, int> shared;

extension on SoloContext<int, int> {
  SoloContext<int, int> operator +(int _) => shared;

  SoloContext<int, int> operator -(int _) => shared;
}
''';

/// Where the job of a context runs while a cleanup is registered on it, round
/// one of the review of task 24 of the tracker. A form named `Free` ends,
/// mostly with a `StateError`, `Unknown` is one the rule does not tell; on a
/// real queue every other one never ends.
const _alive =
    '''
$_desk
  Job<void> fromUnattended() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(1).value]);
    await ctx.run(
      ctx.child<void>((child) async {
        child.unattended(() {
          ctx.onDispose(() async {
            await group;
          });
        });
      }),
    );
  });

  Job<void> fromUnattendedNamed() => enqueue<int, void>((ctx) async {
    Future<void> tidy() async {
      await save(2).done;
    }

    await ctx.run(
      ctx.child<void>((child) async {
        child.unattended(() {
          ctx.onDispose(tidy);
        });
      }),
    );
  });

  Job<void> ofChildFromParents() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        ctx.unattended(() {
          child.onDispose(() => save(3).done);
        });
      }),
    );
  });

  Job<void> fromCancelOfChild() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((child) async {
      child.onCancel(() {
        ctx.onDispose(() => save(4).done);
      });
      await child.pause(const Duration(milliseconds: 2));
    });
    ctx.start(kid);
    await ctx.pause(const Duration(milliseconds: 1));
    kid.cancel();
  });

  Job<void> ofChildFromCancelUnknown() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        ctx.onCancel(() {
          child.onDispose(() => save(5).done);
        });
      }),
    );
  });

  Job<void> ofEndedChildFree() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        ctx.onDispose(() {
          child.onDispose(() => save(6).done);
        });
      }),
    );
  });

  Job<void> ofEndedChildNamedFree() => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(7).done;
    await ctx.run(
      ctx.child<void>((child) async {
        Future<void> late() async {
          await child.join(finish);
        }

        ctx.onDispose(late);
      }),
    );
  });

  Job<void> ofEndedSiblingFree() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        ctx.start(
          ctx.child<void>((c) async {
            await c.pause(const Duration(milliseconds: 1));
            child.onDispose(() => save(8).done);
          }),
        );
      }),
    );
  });

  Job<void> ofParentFromChilds() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        child.onDispose(() {
          ctx.onDispose(() => save(9).done);
        });
      }),
    );
  });

  Job<void> stepOfEndedChild() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> c) async {
      await save(10).done;
    }

    await ctx.run(
      ctx.child<void>((child) async {
        ctx.onDispose(() async {
          await step(child);
        });
      }),
    );
  });

  Job<void> ofWaitingSibling() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        await ctx.run(
          ctx.child<void>((c) async {
            child.onDispose(() => save(11).done);
          }),
        );
      }),
    );
  });

  Job<void> ofParentFromStarted() => enqueue<int, void>((ctx) async {
    await ctx.run(
      ctx.child<void>((child) async {
        child.start(
          child.child<void>((c) async {
            child.onDispose(() => save(12).done);
            ctx.onDispose(() => save(13).done);
          }),
        );
      }),
    );
  });

  Job<void> queuedFromCancelUnknown() => enqueue<int, void>((ctx) async {
    unawaited(
      enqueue<int, void>((next) async {
        next.onCancel(() {
          ctx.onDispose(() => save(14).done);
        });
      }).done,
    );
  });
}
''';

/// Waits in a function nobody waits for, tasks 37 and 40 of the tracker: an
/// action whose `join` is dropped, a helper, a timer. A form named `Free`
/// ends, `Unknown` is one the rule does not tell; on a real queue every other
/// one never ends.
const _unwaited =
    '''
$_desk
  Job<void> literalFree() => enqueue<int, void>((ctx) async {
    unawaited(ctx.join(() async {
      await save(1).done;
    }));
  });

  Job<void> returnedFree() => enqueue<int, void>((ctx) async {
    unawaited(ctx.join(() => save(2).done));
  });

  Job<void> groupedFree() => enqueue<int, void>((ctx) async {
    unawaited(Future.wait([ctx.join(() => save(3).done)]));
  });

  Job<void> uncancellableFree() => enqueue<int, void>((ctx) async {
    unawaited(ctx.uncancellable(() async {
      await save(4).done;
    }));
  });

  Job<void> heldFree() => enqueue<int, void>((ctx) async {
    final p = ctx.join(() async {
      await save(5).done;
    });
    unawaited(p);
  });

  Job<void> groupFree() => enqueue<int, void>((ctx) async {
    final group = Future.wait([save(6).value]);
    unawaited(ctx.join(() async {
      await group;
    }));
  });

  Job<void> nestedFree() => enqueue<int, void>((ctx) async {
    unawaited(ctx.join(() async {
      await ctx.join(() async {
        await save(7).done;
      });
    }));
  });

  Job<void> thenFree() => enqueue<int, void>((ctx) async {
    unawaited(ctx.join(() => save(8).done).then((_) {}));
  });

  Job<void> laterFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(9).done : save(10).done;
    Future<void> later() async {
      await task;
    }

    unawaited(later());
  });

  Job<void> timerFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(11).done : save(12).done;
    Timer.run(() async {
      await task;
    });
  });

  Job<void> cleanupInDropped() => enqueue<int, void>((ctx) async {
    unawaited(ctx.join(() async {
      ctx.onDispose(() => save(13).done);
    }));
  });

  Job<void> childInDropped() => enqueue<int, void>((ctx) async {
    unawaited(ctx.join(() async {
      await ctx.run(ctx.child<void>((child) async {
        await save(14).done;
      }));
    }));
  });

  Job<void> laterAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(15).done : save(16).done;
    Future<void> later() async {
      await task;
    }

    await later();
  });

  Job<void> mapAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(17).done : save(18).done;
    await Future.wait([1, 2].map((i) async {
      await task;
    }));
  });

  Job<void> varAwaited() => enqueue<int, void>((ctx) async {
    var p = ctx.join(() async {
      await save(19).done;
    });
    await p;
  });

  Job<void> thenAwaited() => enqueue<int, void>((ctx) async {
    await ctx.join(() => save(20).done).then((_) {});
  });

  Job<void> addedAwaited() => enqueue<int, void>((ctx) async {
    final all = <Future<void>>[];
    all.add(ctx.join(() async {
      await save(21).done;
    }));
    await Future.wait(all);
  });

  Job<void> droppedAndAwaited() => enqueue<int, void>((ctx) async {
    final p = ctx.join(() async {
      await save(22).done;
    });
    unawaited(p);
    await p;
  });

  Job<void> twoHelpers(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(24).done : save(25).done;
    Future<void> later() async {
      await task;
    }

    Future<void> outer() => later();
    await outer();
  });

  Job<void> twoHelpersFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(26).done : save(27).done;
    Future<void> later() async {
      await task;
    }

    Future<void> outer() => later();
    unawaited(outer());
  });

  Job<void> ringAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(28).done : save(29).done;
    var left = 2;
    late Future<void> Function() again;
    Future<void> inner() async {
      await task;
      if (left-- > 0) await again();
    }

    Future<void> outer() async {
      await inner();
    }

    again = outer;
    await outer();
  });

  Job<void> ringTwo(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(30).done : save(31).done;
    Future<void> walk(int n) async {
      if (n > 0) await walk(n - 1);
      await task;
    }

    await walk(2);
  });

  Job<void> ringFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(32).done : save(33).done;
    Future<void> walk(int n) async {
      if (n > 0) await walk(n - 1);
      await task;
    }

    unawaited(walk(2));
  });

  Job<void> heldLiteralFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(34).done : save(35).done;
    final later = () async {
      await task;
    };
    unawaited(later());
  });

  Job<void> statementFree() => enqueue<int, void>((ctx) async {
    ctx.join(() async {
      await save(36).done;
    });
  });

  Job<void> cleanupDropping() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() async {
      await save(37).done;
    });
  });

  Job<void> childInHelperUnknown() => enqueue<int, void>((ctx) async {
    Future<void> later() async {
      await ctx.run(ctx.child<void>((child) async {
        await save(38).done;
      }));
    }

    unawaited(later());
  });

  Job<void> pickedFree(bool flag) => enqueue<int, void>((ctx) async {
    unawaited(flag ? ctx.join(() => save(39).done) : ctx.join(() => save(40).done));
  });

  Job<void> pickedAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final p = flag ? ctx.join(() => save(41).done) : ctx.join(() => save(42).done);
    await p;
  });

  Job<void> microtaskAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(43).done : save(44).done;
    await Future.microtask(() async {
      await task;
    });
  });

  Job<void> generatorHeard() => enqueue<int, void>((ctx) async {
    await for (final _ in await ctx.join<Stream<Object?>>(() async* {
      await save(45).done;
      yield 1;
    })) {}
  });

  Job<void> generatorFirst() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(46).done;
      yield 1;
    });
    await s.handleError((_) {}).first;
  });

  Job<void> generatorUnusedFree() => enqueue<int, void>((ctx) async {
    await ctx.join<Stream<Object?>>(() async* {
      await save(47).done;
      yield 1;
    });
  });

  Job<void> tearOff(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(48).done : save(49).done;
    Future<void> later() async {
      await task;
    }

    unawaited(later());
    await Future.wait([1].map((_) => later()));
  });

  Job<void> returnsDroppedFree() => enqueue<int, void>((ctx) async {
    Future<void> start() => ctx.join(() => save(50).done);
    unawaited(start());
  });

  Job<void> unusedFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(51).done : save(52).done;
    // ignore: unused_local_variable
    final held = ctx.join(() => save(53).done);
    // ignore: unused_element
    Future<void> later() async {
      await task;
    }
  });

  Job<void> completed() => enqueue<int, void>((ctx) async {
    final whole = Completer<Object?>();
    whole.complete(ctx.join(() => save(54).done));
    await whole.future;
  });

  Job<void> ownName() => enqueue<int, void>((ctx) async {
    Future<Object?> unawaited(Future<Object?> future) => future;
    await unawaited(ctx.join(() => save(55).done));
  });

  Job<void> generatorHeardFree(bool flag) => enqueue<int, void>((ctx) async {
    final task = flag ? save(56).done : save(58).done;
    Future<void> later() async {
      await for (final _ in await ctx.join<Stream<Object?>>(() async* {
        await task;
        yield 1;
      })) {}
    }

    unawaited(later());
  });

  Job<void> generatorReadToo() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(57).done;
      yield 1;
    });
    s.hashCode;
    await s.first;
  });
}
''';

/// The forms of rounds 1 and 2 of the review of task 37 of the tracker: groups
/// that are dropped, streams that are read, a cleanup a body queued by itself
/// registers on the context of another queue, an element that waits inside
/// and a set in a child. A form named `Free`
/// ends; on a real queue every other one never ends.
const _dropped =
    '''
$_desk
  Job<void> listWaitFree() => enqueue<int, void>((ctx) async {
    unawaited([ctx.join(() async { await save(1).done; })].wait);
  });

  Job<void> recordWaitFree() => enqueue<int, void>((ctx) async {
    unawaited(
      (
        ctx.join(() async { await save(2).done; }),
        ctx.join(() async {}),
      ).wait,
    );
  });

  Job<void> heldListFree() => enqueue<int, void>((ctx) async {
    final list = [ctx.join(() async { await save(3).done; })];
    unawaited(Future.wait(list));
  });

  Job<void> ifElementFree(bool flag) => enqueue<int, void>((ctx) async {
    unawaited(
      Future.wait([if (flag) ctx.join(() async { await save(4).done; })]),
    );
  });

  Job<void> forElementFree() => enqueue<int, void>((ctx) async {
    unawaited(
      Future.wait([
        for (var i = 0; i < 1; i++) ctx.join(() async { await save(5).done; }),
      ]),
    );
  });

  Job<void> heldListAwaited() => enqueue<int, void>((ctx) async {
    final list = [ctx.join(() async { await save(6).done; })];
    await Future.wait(list);
  });

  Job<void> listWaitAwaited() => enqueue<int, void>((ctx) async {
    await [ctx.join(() async { await save(7).done; })].wait;
  });

  Job<void> heldListAdded() => enqueue<int, void>((ctx) async {
    final list = [ctx.join(() async { await save(8).done; })];
    list.add(Future.value());
    await Future.wait(list);
  });

  Job<void> eachHeard() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(9).done;
      yield 1;
    });
    ctx.each(s, (child, event) async {});
  });

  Job<void> asFutureHeard() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(10).done;
      yield 1;
    });
    await s.listen((_) {}).asFuture<void>();
  });

  Job<void> cancelAwaited() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(13).done;
      yield 1;
    });
    await s.listen((_) {}).cancel();
  });

  Job<void> otherCleanupFree() => other.enqueue<int, void>((ctx) async {
    await ctx.join(() async {
      await enqueue<int, void>((inner) async {
        ctx.onDispose(() => save(14).value);
      }).done;
    });
  });

  Job<void> thenOnTheStream() => enqueue<int, void>((ctx) async {
    await ctx.join<Stream<Object?>>(() async* {
      await save(15).done;
      yield 1;
    }).then((s) => s.first);
  });

  Job<void> whenCompleteOnTheStream() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(16).done;
      yield 1;
    }).whenComplete(() {});
    await s.first;
  });

  Job<void> streamHandedOn() => enqueue<int, void>((ctx) async {
    final s = await ctx.join<Stream<Object?>>(() async* {
      await save(19).done;
      yield 1;
    });
    Future<Object?> hear(Stream<Object?> stream) => stream.first;
    await hear(s);
  });

  Job<void> caseInTheElement(bool flag) => enqueue<int, void>((ctx) async {
    final pending = flag ? ctx.join(() async { await save(17).done; }) : null;
    unawaited([if (pending case final f?) Future<void>.value(await f)].wait);
  });

  Job<void> nullAwareElementFree(bool flag) => enqueue<int, void>((ctx) async {
    final pending = flag ? ctx.join(() async { await save(20).done; }) : null;
    unawaited([?pending].wait);
  });

  Job<void> awaitedLaterFree() => enqueue<int, void>((ctx) async {
    final pending = ctx.join<Stream<Object?>>(() async* {
      await save(21).done;
      yield 1;
    });
    await pending;
  });

  Job<void> awaitedThenRead() => enqueue<int, void>((ctx) async {
    final pending = ctx.join<Stream<Object?>>(() async* {
      await save(22).done;
      yield 1;
    });
    await (await pending).first;
  });

  Job<void> setInTheChild() => enqueue<int, void>((ctx) async {
    unawaited(
      Future.wait([
        ctx.run(
          ctx.child<void>((child) async {
            await Future.wait({
              for (var i = 0; i < 1; i++) child.join(() => save(18).done),
            });
          }),
        ),
      ]),
    );
  });
}
''';

/// Functions nobody waits for given by their names and to calls of dart:async,
/// and streams a cleanup reads, round 1 of the review of task 40 of the
/// tracker. A form named `Free` ends, `Unknown` is one the rule does not
/// tell; on a real queue every other one never ends.
const _unwaitedNames =
    '''
$_desk
  Job<void> unreadThenAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving1 = flag ? save(1).done : save(101).done;
    Future<void> later() async {
      await saving1;
    }

    await ctx.join<Stream<Object?>>(() async* {
      await later();
      yield 1;
    });
    await later();
  });

  Job<void> awaitedThenUnread(bool flag) => enqueue<int, void>((ctx) async {
    final saving2 = flag ? save(2).done : save(102).done;
    Future<void> later() async {
      await saving2;
    }

    await later();
    await ctx.join<Stream<Object?>>(() async* {
      await later();
      yield 1;
    });
  });

  Job<void> onlyUnreadFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving3 = flag ? save(3).done : save(103).done;
    Future<void> later() async {
      await saving3;
    }

    await ctx.join<Stream<Object?>>(() async* {
      await later();
      yield 1;
    });
  });

  Job<void> readByTheCleanup() => enqueue<int, void>((ctx) async {
    await ctx.join<Stream<Object?>>(
      () async* {
        await save(4).done;
        yield 1;
      },
      dispose: (s) async {
        await s.first;
      },
    );
  });

  Job<void> droppedReadByTheCleanup() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join<Stream<Object?>>(
        () async* {
          await save(5).done;
          yield 1;
        },
        dispose: (s) async {
        await s.first;
      },
      ),
    );
    await ctx.pause();
  });

  Job<void> readByTheDiscard() => enqueue<int, void>((ctx) async {
    await ctx.join<Stream<Object?>>(
      () async* {
        await save(6).done;
        yield 1;
      },
      discard: (s) async {
        await s.first;
      },
    );
    throw Exception();
  });

  Job<void> timerFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving7 = flag ? save(7).done : save(107).done;
    Future<void> later() async {
      await saving7;
    }

    Timer.run(later);
  });

  Job<void> namedActionsFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving8 = flag ? save(8).done : save(108).done;
    Future<void> later() async {
      await saving8;
    }

    unawaited(ctx.join(later));
    unawaited(ctx.abandonable(later));
    unawaited(ctx.uncancellable(later));
  });

  Job<void> namedActionAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving9 = flag ? save(9).done : save(109).done;
    Future<void> later() async {
      await saving9;
    }

    unawaited(ctx.join(later));
    await ctx.uncancellable(later);
  });

  Job<void> calledOtherwiseFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving10 = flag ? save(10).done : save(1010).done;
    Future<void> later() async {
      await saving10;
    }

    unawaited((later)());
    unawaited(later.call());
    final second = later;
    unawaited(second());
    final third = second;
    Timer.run(third);
  });

  Job<void> secondNameAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving11 = flag ? save(11).done : save(1011).done;
    Future<void> later() async {
      await saving11;
    }

    unawaited(later());
    final second = later;
    await second();
  });

  Job<void> parenthesesAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving12 = flag ? save(12).done : save(1012).done;
    Future<void> later() async {
      await saving12;
    }

    await (later)();
  });

  Job<void> callAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving13 = flag ? save(13).done : save(1013).done;
    Future<void> later() async {
      await saving13;
    }

    await later.call();
  });

  Job<void> futuresFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving14 = flag ? save(14).done : save(1014).done;
    Future<void> later() async {
      await saving14;
    }

    unawaited(Future.microtask(later));
    unawaited(Future<void>.delayed(Duration.zero, later));
    unawaited(Future(later));
    unawaited(Future<void>.value().then((_) => later()));
    unawaited(Future<void>.value().whenComplete(later));
  });

  Job<void> literalsFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving15 = flag ? save(15).done : save(1015).done;
    unawaited(() async {
      await saving15;
    }());
    unawaited(
      Future.microtask(() async {
        await saving15;
      }),
    );
    unawaited(
      Future<void>.value().then((_) async {
        await saving15;
      }),
    );
  });

  Job<void> literalAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving16 = flag ? save(16).done : save(1016).done;
    await () async {
      await saving16;
    }();
  });

  Job<void> thenAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving17 = flag ? save(17).done : save(1017).done;
    final both = Future<void>.value().then((_) async {
      await saving17;
    });
    await both;
  });

  Job<void> delayedAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving18 = flag ? save(18).done : save(1018).done;
    Future<void> later() async {
      await saving18;
    }

    unawaited(Future<void>.delayed(Duration.zero, later));
    await Future<void>.delayed(Duration.zero, later);
  });

  Job<void> handedOnUnknown(bool flag) => enqueue<int, void>((ctx) async {
    final saving19 = flag ? save(19).done : save(1019).done;
    Future<void> later() async {
      await saving19;
    }

    final kept = [later];
    unawaited(kept.first());
  });

  Job<void> helperKeepsIt(bool flag) => enqueue<int, void>((ctx) async {
    final saving20 = flag ? save(20).done : save(1020).done;
    Future<void> later() async {
      await saving20;
    }

    Future<void> tidy(Future<void> Function() work) async {
      ctx.onDispose(work);
    }

    unawaited(tidy(later));
  });

  Job<void> extensionKeepsIt(bool flag) => enqueue<int, void>((ctx) async {
    final saving21 = flag ? save(21).done : save(1021).done;
    Future<void> later() async {
      await saving21;
    }

    later.tidiedBy(ctx);
  });

  Job<void> namedArgumentFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving22 = flag ? save(22).done : save(1022).done;
    final failed = Future<void>.error(Exception());
    unawaited(
      failed.then(
        (_) {},
        onError: (Object _) async {
          await saving22;
        },
      ),
    );
  });

  Job<void> onDoneFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving23 = flag ? save(23).done : save(1023).done;
    Stream.fromIterable([1]).listen(
      null,
      onDone: () async {
        await saving23;
      },
    );
  });
}

extension on Future<void> Function() {
  void tidiedBy(SoloContext<int, int> ctx) => ctx.onDispose(this);
}
''';

/// The forms of task 28 of the tracker: a child or a job made in the text of
/// its parent runs in the job of the parent when the file shows it started
/// there, by `run`, `start` or `runAll` of a context of that job, and as a
/// job of its own when `enqueueJob` queues it; a job made there counts for it
/// only in the first case. A form named `Free` ends, one named `Unknown` the
/// rule does not know; on a real queue every other one never ends.
const _started =
    '''
$_desk
  Job<void>? held;

  void keep(Object job) {}

  Job<void> queuedLaterFree() => enqueue<int, void>((ctx) async {
    final saving1 = save(1);
    final kid = ctx.child<void>((c) async {
      await saving1.done;
    });
    enqueueJob(kid);
  });

  Job<void> queuedLaterFresh() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(2).done;
    });
    enqueueJob(kid);
  });

  Job<void> runInPlace() => enqueue<int, void>((ctx) async {
    final saving3 = save(3);
    await ctx.run(
      ctx.child<void>((c) async {
        await saving3.done;
      }),
    );
  });

  Job<void> heldRun() => enqueue<int, void>((ctx) async {
    final saving4 = save(4);
    final kid = ctx.child<void>((c) async {
      await saving4.done;
    });
    await ctx.run(kid);
  });

  Job<void> runAllList() => enqueue<int, void>((ctx) async {
    final saving5 = save(5);
    final kid = ctx.child<void>((c) async {
      await saving5.done;
    });
    await ctx.runAll([kid]);
  });

  Job<void> heldStart() => enqueue<int, void>((ctx) async {
    final saving6 = save(6);
    final kid = ctx.child<void>((c) async {
      await saving6.done;
    });
    ctx.start(kid);
  });

  Job<void> runOrQueueFresh(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(7).done;
    });
    if (flag) {
      await ctx.run(kid);
    } else {
      enqueueJob(kid);
    }
  });

  Job<void> runOrQueue(bool flag) => enqueue<int, void>((ctx) async {
    final saving8 = save(8);
    final kid = ctx.child<void>((c) async {
      await saving8.done;
    });
    if (flag) {
      await ctx.run(kid);
    } else {
      enqueueJob(kid);
    }
  });

  Job<void> stateRead() => enqueue<int, void>((ctx) async {
    final saving9 = save(9);
    final kid = ctx.child<void>((c) async {
      await saving9.done;
    });
    ctx.start(kid);
    if (kid.isRunning && !kid.isFinished) keep(kid.level);
  });

  Job<void> innerRun() => enqueue<int, void>((ctx) async {
    final saving10 = save(10);
    final kid = ctx.child<void>((c) async {
      await saving10.done;
    });
    await ctx.run(
      ctx.child<void>((inner) async {
        await inner.run(kid);
      }),
    );
  });

  Job<void> innerQueuedFree() => enqueue<int, void>((ctx) async {
    final saving11 = save(11);
    final kid = ctx.child<void>((c) async {
      await saving11.done;
    });
    enqueueJob(
      ctx.child<void>((inner) async {
        await inner.run(kid);
      }),
    );
  });

  Job<void> runAllIf(bool flag) => enqueue<int, void>((ctx) async {
    final saving12 = save(12);
    final kid = ctx.child<void>((c) async {
      await saving12.done;
    });
    await ctx.runAll([if (flag) kid]);
  });

  Job<void> runAllFor() => enqueue<int, void>((ctx) async {
    final saving13 = save(13);
    final kid = ctx.child<void>((c) async {
      await saving13.done;
    });
    await ctx.runAll([for (var i = 0; i < 1; i++) kid]);
  });

  Job<void> startInParentheses() => enqueue<int, void>((ctx) async {
    final saving14 = save(14);
    final kid = ctx.child<void>((c) async {
      await saving14.done;
    });
    (ctx).start(kid);
  });

  Job<void> runInParentheses() => enqueue<int, void>((ctx) async {
    final saving15 = save(15);
    final kid = ctx.child<void>((c) async {
      await saving15.done;
    });
    await (ctx).run(kid);
  });

  Job<void> runAllInParentheses() => enqueue<int, void>((ctx) async {
    final saving16 = save(16);
    final kid = ctx.child<void>((c) async {
      await saving16.done;
    });
    await (ctx).runAll([kid]);
  });

  Job<void> fieldFree() => enqueue<int, void>((ctx) async {
    final saving18 = save(18);
    held = ctx.child<void>((c) async {
      await saving18.done;
    });
  });

  Job<void> notFinalUnknown() => enqueue<int, void>((ctx) async {
    final saving19 = save(19);
    var kid = ctx.child<void>((c) async {
      await saving19.done;
    });
    await ctx.run(kid);
  });

  Job<void> lateRun() => enqueue<int, void>((ctx) async {
    final saving20 = save(20);
    late final kid = ctx.child<void>((c) async {
      await saving20.done;
    });
    await ctx.run(kid);
  });

  Job<void> startOrRun(bool flag) => enqueue<int, void>((ctx) async {
    final saving21 = save(21);
    final kid = ctx.child<void>((c) async {
      await saving21.done;
    });
    if (flag) {
      ctx.start(kid);
    } else {
      await ctx.run(kid);
    }
  });

  Job<void> returnedJob() => enqueue<int, void>((ctx) async {
    await ctx.run(made);
  });

  SoloJob<void> get made => job<int, void>((c) async {
    await save(22).done;
  });

  Job<void> jobHandedOnFree() => enqueue<int, void>((ctx) async {
    final made = job<int, void>((c) async {
      await save(23).done;
    });
    keep(made);
  });

  Job<void> mine() => enqueue<int, void>((ctx) async {
    final mine = job<int, void>(key: 'mine', (c) async {
      await save(24).done;
    });
    final taken = enqueueJob(mine, policy: Policy.droppable);
    if (!identical(taken, mine)) keep(taken);
  });

  Job<void> firstUnknown() => enqueue<int, void>((ctx) async {
    final saving25 = save(25);
    final kid = ctx.child<void>((c) async {
      await saving25.done;
    });
    enqueueJob(kid, first: true);
  });

  Job<void> finishQueuedFree() => enqueue<int, void>((ctx) async {
    final saving26 = save(26);
    final kid = ctx.child<void>((c) async {
      Future<void> finish() async => await saving26.done;
      await c.join(finish);
    });
    enqueueJob(kid);
  });

  Job<void> queuedReadFree() => enqueue<int, void>((ctx) async {
    final saving27 = save(27);
    final kid = ctx.child<void>((c) async {
      await saving27.done;
    });
    enqueueJob(kid);
    if (kid.isQueued || kid == held) keep(kid.done);
  });
  Job<void> childHandedOnFree() => enqueue<int, void>((ctx) async {
    keep(
      ctx.child<void>((c) async {
        await save(28).done;
      }),
    );
  });

  Job<void> comparedStart() => enqueue<int, void>((ctx) async {
    final saving29 = save(29);
    final kid = ctx.child<void>((c) async {
      await saving29.done;
    });
    ctx.start(kid);
    keep(kid == held);
  });
}
''';

/// A condition held in a body and waited for in a function given by its name:
/// in the job of that body, in another one, or in both. A form named `Free`
/// ends; on a real queue every other one never ends.
const _conditionsElsewhere =
    '''
$_desk
  Job<void> queuedLaterFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving1 = flag ? save(1).done : save(101).done;
    Future<Object?> later() => saving1;
    final kid = ctx.child<void>((c) async {
      await c.join(later);
    });
    enqueueJob(kid);
  });

  Job<void> queuedLaterPlainFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving2 = flag ? save(2).done : save(102).done;
    final kid = ctx.child<void>((c) async {
      await saving2;
    });
    enqueueJob(kid);
  });

  Job<void> queuedVoidFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving3 = flag ? save(3).done : save(103).done;
    Future<void> later() => saving3;
    final kid = ctx.child<void>((c) async {
      await c.join(later);
    });
    enqueueJob(kid);
  });

  Job<void> queuedOwnFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving4 = flag ? save(4).done : save(104).done;
    Future<Object?> later() => saving4;
    enqueue<int, void>((c) async {
      await c.join(later);
    });
  });

  Job<void> joinedAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving5 = flag ? save(5).done : save(105).done;
    Future<Object?> later() => saving5;
    await ctx.join(later);
  });

  Job<void> joinedAsync(bool flag) => enqueue<int, void>((ctx) async {
    final saving6 = flag ? save(6).done : save(106).done;
    Future<void> later() async {
      await saving6;
    }

    await ctx.join(later);
  });

  Job<void> cleanupNamed(bool flag) => enqueue<int, void>((ctx) async {
    final saving7 = flag ? save(7).done : save(107).done;
    Future<void> later() async {
      await saving7;
    }

    ctx.onDispose(later);
  });

  Job<void> inChild(bool flag) => enqueue<int, void>((ctx) async {
    final saving8 = flag ? save(8).done : save(108).done;
    Future<void> later() async {
      await saving8;
    }

    await ctx.run(ctx.child<void>((c) async {
      await c.join(later);
    }));
  });

  Job<void> bodyNamedFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving9 = flag ? save(9).done : save(109).done;
    Future<void> step(SoloContext<int, int> c) async {
      await saving9;
    }

    enqueue(step);
  });

  Job<void> bothWays(bool flag) => enqueue<int, void>((ctx) async {
    final saving10 = flag ? save(10).done : save(110).done;
    Future<void> later() async {
      await saving10;
    }

    enqueue<int, void>((c) async {
      await c.join(later);
    });
    await ctx.join(later);
  });

  Job<void> groupQueuedFree() => enqueue<int, void>((ctx) async {
    final group = [save(11).done, save(12).done];
    Future<void> later() async {
      await group.wait;
    }

    enqueue<int, void>((c) async {
      await c.join(later);
    });
  });

  Job<void> outerLiteral(bool flag) => enqueue<int, void>((ctx) async {
    final saving13 = flag ? save(13).done : save(113).done;
    Future<void> inner() async {
      await saving13;
    }

    Future<void> outer() async {
      await ctx.join(inner);
    }

    await ctx.join(outer);
  });

  Job<void> twoQueuedFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving14 = flag ? save(14).done : save(114).done;
    Future<void> later() async {
      await saving14;
    }

    enqueue<int, void>((c) => c.join(later));
    enqueue<int, void>((c) async {
      c.onDispose(later);
    });
  });

  Job<void> ringFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving15 = flag ? save(15).done : save(115).done;
    var left = 1;
    Future<void> step(SoloContext<int, int> c) async {
      await c.join(() async {
        await saving15;
      });
      if (left-- > 0) await step(c);
    }

    enqueue(step);
  });
}
''';

/// The ways to write a start of a job around it: a condition, a `switch`, a
/// cascade, a list spread into another, and what only reads the job. Round 1
/// of the review of task 28 of the tracker. A form named `Free` ends; on a
/// real queue every other one never ends.
const _startsAround =
    '''
$_desk
  Job<void> cascade(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(1).done;
    })..ignoreFailure();
    if (flag) ctx.start(kid);
    await ctx.run(
      ctx.child<void>((c) async {
        await save(2).done;
      })..ignoreFailure(),
    );
  });

  Job<void> cascadeJob() => enqueue<int, void>((ctx) async {
    await ctx.run(
      job<int, void>((c) async {
        await save(3).done;
      })..whenFinished((_) {})..done.then((_) {}),
    );
  });

  Job<void> cascadeRead() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(4).done;
    });
    kid..ignoreFailure();
    await ctx.run(kid..describe());
  });

  Job<void> branches(bool flag) => enqueue<int, void>((ctx) async {
    await ctx.run(
      flag
          ? ctx.child<void>((c) async {
              await save(5).done;
            })
          : job<int, void>((c) async {
              await save(6).done;
            }),
    );
  });

  Job<void> branchesOfNames(bool flag) => enqueue<int, void>((ctx) async {
    final one = ctx.child<void>((c) async {
      await save(7).done;
    });
    final two = ctx.child<void>((c) async {
      await save(8).done;
    });
    await ctx.run(flag ? one : two);
  });

  Job<void> heldBranches(bool flag) => enqueue<int, void>((ctx) async {
    final kid = flag
        ? ctx.child<void>((c) async {
            await save(9).done;
          })
        : ctx.child<void>((c) async {
            await save(10).done;
          });
    await ctx.run(kid);
  });

  Job<void> branchesOfSwitch(bool flag) => enqueue<int, void>((ctx) async {
    await ctx.run(
      switch (flag) {
        true => ctx.child<void>((c) async {
          await save(11).done;
        }),
        _ => ctx.child<void>((c) async {
          await save(12).done;
        }),
      },
    );
  });

  Job<void> spread(bool flag) => enqueue<int, void>((ctx) async {
    await ctx.runAll([
      ...[
        ctx.child<void>((c) async {
          await save(13).done;
        }),
      ],
      if (flag)
        ...flag
            ? [
                ctx.child<void>((c) async {
                  await save(14).done;
                }),
              ]
            : <ChildJob<void>>[],
    ]);
  });

  Job<void> listeners() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(15).done;
    });
    kid.describe();
    kid.whenFinished((_) {});
    kid.whenCancelled((_) {});
    kid.shared().ignoreFailure();
    ctx.log('\$kid \${kid.toString()}');
    await ctx.run(kid);
  });

  SoloJob<void> _make(bool flag) => flag
      ? job<int, void>((ctx) async {
          await save(16).done;
        })
      : job<int, void>((ctx) async {
          await save(17).done;
        });

  Job<void> made(bool flag) => enqueueJob(_make(flag));

  SoloJob<void> _makeSwitch(bool flag) => switch (flag) {
    true => job<int, void>((ctx) async {
      await save(18).done;
    })..ignoreFailure(),
    _ => job<int, void>((ctx) async {
      await save(19).done;
    }),
  };

  Job<void> madeSwitch(bool flag) => enqueueJob(_makeSwitch(flag));

  SoloJob<void> _makeHeld() {
    final made = job<int, void>((ctx) async {
      await save(20).done;
    });
    made.ignoreFailure();
    return made;
  }

  Job<void> madeHeld() => enqueueJob(_makeHeld());

  Job<void> queuedBranches(bool flag) => enqueueJob(
    flag
        ? job<int, void>((ctx) async {
            await save(21).done;
          })
        : job<int, void>((ctx) async {
            await save(22).done;
          }),
  );

  Job<void> queuedBranchFree(bool flag) => enqueue<int, void>((ctx) async {
    final mine = save(23);
    enqueueJob(
      flag
          ? ctx.child<void>((c) async {
              await mine.done;
            })
          : ctx.child<void>((c) async {}),
    );
  });

  Job<void> neverStartedFree(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(24).done;
    })..ignoreFailure();
    kid.whenFinished((_) {});
    final other = flag
        ? ctx.child<void>((c) async {
            await save(25).done;
          })
        : null;
    other?.ignoreFailure();
    kid.cancel();
    other?.cancel();
    unawaited(save(26).done);
  });

  Job<void> fallback(ChildJob<void>? none) => enqueue<int, void>((ctx) async {
    await ctx.run(
      none ??
          ctx.child<void>((c) async {
            await save(27).done;
          }),
    );
  });

  Job<void> startedAndReturned() => enqueue<int, Object>((ctx) async {
    final mine = save(28);
    final kid = ctx.child<void>((c) async {
      await mine.done;
    });
    ctx.start(kid);
    return kid;
  });

  Job<void> ownMemberUnknown() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(29).done;
    })..hand();
    await ctx.run(kid);
  });

  Job<void> ownMemberReadUnknown() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(30).done;
    });
    kid.hand();
    await ctx.run(kid);
  });

  Job<void> named(bool flag) => enqueue<int, void>((ctx) async {
    Future<void> step(JobContext c) async {
      await save(31).done;
    }

    Future<void> other(JobContext c) async {
      await save(32).done;
    }

    final kid = ctx.child<void>(step)..ignoreFailure();
    ctx.start(kid);
    final next = ctx.child<void>(other);
    await ctx.run(flag ? next : ctx.child<void>((c) async {}));
  });

  Job<void> removedFree() => enqueue<int, void>((ctx) async {
    final mine1 = save(201);
    final other = ctx.child<void>((c) async {});
    final kid = ctx.child<void>((c) async {
      await mine1.done;
    });
    await ctx.runAll([other, kid]..removeLast());
    enqueueJob(kid);
  });

  Job<void> pickedList(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await save(202).done;
    });
    await ctx.runAll(flag ? [kid] : ([kid]));
  });

  Job<void> laterReturnedFree(bool flag) => enqueue<int, Object>((ctx) async {
    final saving3 = flag ? save(203).done : save(204).done;
    Future<void> later() async {
      await saving3;
    }
    final kid = ctx.child<void>((c) async {
      await c.join(later);
    });
    enqueueJob(kid);
    return kid;
  });

  Job<void> laterFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving5 = flag ? save(205).done : save(206).done;
    Future<void> later() async {
      await saving5;
    }
    final kid = ctx.child<void>((c) async {
      await c.join(later);
    });
    enqueueJob(kid);
  });

  Job<void> laterReturnedRun(bool flag) => enqueue<int, Object>((ctx) async {
    final saving7 = flag ? save(207).done : save(208).done;
    Future<void> later() async {
      await saving7;
    }
    final kid = ctx.child<void>((c) async {
      await c.join(later);
    });
    ctx.start(kid);
    return kid;
  });

  Job<void> stepReturned() => enqueue<int, Object>((ctx) async {
    Future<void> step(JobContext c) async {
      await save(209).done;
    }
    final kid = ctx.child<void>(step);
    ctx.start(kid);
    return kid;
  });

  Job<void> stepMade() => enqueueJob(_stepMade());
  SoloJob<void> _stepMade() {
    Future<void> step(SoloContext<int, int> c) async {
      await save(210).done;
    }
    final made = job<int, void>(step);
    return made;
  }

  Job<void> stepMadeAtOnce() => enqueueJob(_stepMadeAtOnce());
  SoloJob<void> _stepMadeAtOnce() {
    Future<void> step(SoloContext<int, int> c) async {
      await save(211).done;
    }
    return job<int, void>(step);
  }

  Job<void> laterMadeFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving12 = flag ? save(212).done : save(213).done;
    Future<void> later() async {
      await saving12;
    }
    SoloJob<void> make() {
      final made = job<int, void>((c) async {
        await c.join(later);
      });
      return made;
    }
    enqueueJob(make());
  });

  Job<void> stepOnlyReturnedFree() => enqueue<int, Object>((ctx) async {
    Future<void> step(JobContext c) async {
      await save(214).done;
    }

    final kid = ctx.child<void>(step);
    return kid;
  });

  Job<void> stepReturnedAtOnceFree() => enqueue<int, Object>((ctx) async {
    Future<void> step(JobContext c) async {
      await save(215).done;
    }

    return ctx.child<void>(step);
  });

  void later(Object action) {}

  Job<void> stepInItsJob() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await save(71).done;
      final kid = job<int, void>((c) async => step(c));
      other.later(() => ctx.start(kid));
      await ctx.run(kid);
    }

    return enqueue<int, void>(step);
  }

  var _turns = 1;

  Job<void> runFirst() => enqueue<int, void>(_first);

  Future<void> _first(SoloContext<int, void> ctx) async {
    if (_turns-- > 0) {
      await ctx.run(job<int, void>(_second));
    } else {
      await save(72).done;
    }
  }

  Future<void> _second(SoloContext<int, void> ctx) async {
    await ctx.run(ctx.child<void>(_first));
  }

  Job<void> runThird() => enqueue<int, void>(_third);

  Future<void> _fourth(SoloContext<int, void> ctx) async {
    await ctx.run(ctx.child<void>(_third));
  }

  Future<void> _third(SoloContext<int, void> ctx) async {
    if (_turns-- > 0) {
      await ctx.run(job<int, void>(_fourth));
    } else {
      await save(73).done;
    }
  }

  Job<void> runsAChildMethod() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_childSaves));
    }

    return enqueue<int, void>(step);
  }

  Future<void> _childSaves(SoloContext<int, void> c) async {
    await save(80).done;
  }

  Job<void> runsAHandlerMethod() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.each(Stream.fromIterable([1]), _handlerSaves);
    }

    return enqueue<int, void>(step);
  }

  Future<void> _handlerSaves(SoloContext<int, void> c, int event) async {
    await save(81).done;
  }

  Job<void> runsAMethodKeptUnknown() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_keptSaves));
    }

    final kept = _keptSaves;
    kept.hashCode;
    return enqueue<int, void>(step);
  }

  Future<void> _keptSaves(SoloContext<int, void> c) async {
    await save(82).done;
  }

  Job<void> runsAMethodNowhereFree() {
    Future<void> step(SoloContext<int, void> ctx) async {
      await ctx.run(ctx.child<void>(_strayChildSaves));
    }

    step.hashCode;
    return enqueue<int, void>((ctx) async {});
  }

  Future<void> _strayChildSaves(SoloContext<int, void> c) async {
    await save(83).done;
  }

  Job<void> runsAMethodInLiteral() => enqueue<int, void>((ctx) async {
    await ctx.run(ctx.child<void>(_literalChildSaves));
  });

  Future<void> _literalChildSaves(SoloContext<int, void> c) async {
    await save(84).done;
  }
}

extension Handing on Job<void> {
  void hand() {}
}
''';

/// A chain of [depth] children, each started in two places of the one around.
String _childrenChain(int depth) =>
    '''
$_desk
  Job<void> chain(bool flag) => enqueue<int, void>((c0) async {
${[for (var i = 1; i <= depth; i++) '    final k$i = c${i - 1}.child<void>((c$i) async {'].join('\n')}
    unawaited(save(0).done);
    await save(1).done;
${[for (var i = depth; i >= 1; i--) '    }); if (flag) { await c${i - 1}.run(k$i); } else { c${i - 1}.start(k$i); }'].join('\n')}
  });
}
''';

/// [depth] children all made by one context, each started in two places of
/// the one before it.
String _childrenOfOne(int depth) =>
    '''
$_desk
  Job<void> chain(bool flag) => enqueue<int, void>((c0) async {
    unawaited(save(0).done);
    final k$depth = c0.child<void>((c$depth) async {
      await save(1).done;
    });
${[for (var i = depth - 1; i >= 1; i--) '    final k$i = c0.child<void>((c$i) async { if (flag) { await c$i.run(k${i + 1}); } else { c$i.start(k${i + 1}); } });'].join('\n')}
    await c0.run(k1);
  });
}
''';

/// [depth] jobs of one lane, each made in the one before it and started there
/// in two places.
String _jobsInALane(int depth) {
  var body = 'await save(1).done;';
  for (var i = depth; i >= 1; i--) {
    body =
        '''
    final k$i = _likes.job<int, void>((c$i) async {
$body
    });
    if (flag) { c${i - 1}.start(k$i); } else { await c${i - 1}.run(k$i); }''';
  }
  return '''
$_twoLanes
  Job<void> chain(bool flag) => _likes.enqueue<int, void>((c0) async {
$body
  });
}
''';
}

/// The forms of task 42 of the tracker: a wait `await_own_queue` reports by the
/// reading without the graph, in a cleanup of an action nobody waits for or in
/// a function that is no body, is left to it by `discarded_outcome`. A form
/// named `Free` ends, one named `Unknown` the rule does not know; on a real
/// queue every other one never ends.
const _readInText =
    '''
$_desk
  Job<void> droppedCleanup() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        ctx.onDispose(() async {
          await save(1).done;
        });
      }),
    );
    await ctx.pause();
  });

  Job<void> droppedCleanupReturns() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        ctx.onDispose(() async => save(2).done);
      }),
    );
    await ctx.pause();
  });

  Job<void> literalAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving3 = flag ? save(3).done : save(103).done;
    await () async {
      await saving3;
    }();
  });

  Job<void> thenAwaited(bool flag) => enqueue<int, void>((ctx) async {
    final saving4 = flag ? save(4).done : save(104).done;
    final both = Future<void>.value().then((_) async {
      await saving4;
    });
    await both;
  });

  Job<void> helperUnknown() => enqueue<int, void>((ctx) async {
    Future<void> later() async {
      await save(5).done;
    }

    await later();
  });

  Job<void> literalCallUnknown() => enqueue<int, void>((ctx) async {
    await () async {
      await save(6).done;
    }();
  });

  Job<void> literalReturnsUnknown() => enqueue<int, void>((ctx) async {
    await () async {
      return save(7).done;
    }();
  });

  Job<void> thenReturnsUnknown() => enqueue<int, void>((ctx) async {
    await Future<void>.value().then((_) => save(8).done);
  });

  Job<void> literalStatementFree() => enqueue<int, void>((ctx) async {
    await () async {
      save(9).done;
    }();
  });

  Job<void> literalDroppedFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving10 = flag ? save(10).done : save(110).done;
    unawaited(() async {
      await saving10;
    }());
  });

  Job<void> literalValueUnknown() => enqueue<int, void>((ctx) async {
    await () async {
      await save(11).value;
    }();
  });

  Job<void> cleanupInHelperUnknown() => enqueue<int, void>((ctx) async {
    void register() {
      ctx.onDispose(() async {
        await save(12).done;
      });
    }

    register();
  });

  Job<void> otherFree() => enqueue<int, void>((ctx) async {
    await () async {
      await other.save(13).done;
    }();
  });

  Job<void> groupInLiteralUnknown() => enqueue<int, void>((ctx) async {
    await () async {
      await Future.wait([save(14).done, other.save(15).done]);
    }();
  });

  Job<void> mapUnknown() => enqueue<int, void>((ctx) async {
    await Future.wait([1, 2].map((i) async {
      await save(16).done;
    }));
  });

  Job<void> childInDroppedHolds() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        await ctx.run(
          ctx.child<void>((child) async {
            final held = child.join(() => save(17).done);
            await held;
          }),
        );
      }),
    );
  });

  Job<void> childInDroppedNames() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        await ctx.run(
          ctx.child<void>((child) async {
            Future<Object?> finish() => save(18).done;
            await child.join(finish);
          }),
        );
      }),
    );
  });

  Job<void> childInDroppedReturns() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        await ctx.run(ctx.child<void>((child) => save(19).done));
      }),
    );
  });

  Job<void> childStatementFree() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        await ctx.run(
          ctx.child<void>((child) async {
            save(20).done;
          }),
        );
      }),
    );
  });

  Job<void> cleanupStatementFree() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        ctx.onDispose(() async {
          save(21).done;
        });
      }),
    );
  });

  Job<void> cleanupHolds() => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        ctx.onDispose(() async {
          final held = save(22).done;
          await held;
        });
      }),
    );
  });

  Job<void> cleanupPicks(bool flag) => enqueue<int, void>((ctx) async {
    unawaited(
      ctx.join(() async {
        ctx.onDispose(() async {
          await (flag ? save(23).done : save(24).done);
        });
      }),
    );
  });

  Job<void> bothWaysReturns(bool flag) => enqueue<int, void>((ctx) async {
    final saving27 = flag ? save(27).done : save(127).done;
    Future<void> later() => saving27;
    enqueue<int, void>((c) => c.join(later));
    await ctx.join(later);
  });

  Job<void> arrowAwaits(bool flag) => enqueue<int, void>((ctx) async {
    final saving61 = flag ? save(61).done : save(161).done;
    Future<void> later() async => await saving61;
    await later();
  });

  Job<void> returnAwaits(bool flag) => enqueue<int, void>((ctx) async {
    final saving62 = flag ? save(62).done : save(162).done;
    Future<Outcome<void>> later() async {
      return await (saving62);
    }

    await later();
  });

  Job<void> arrowAwaitsDroppedFree(bool flag) => enqueue<int, void>((ctx) async {
    final saving63 = flag ? save(63).done : save(163).done;
    Future<void> later() async => await saving63;
    unawaited(later());
  });
}
''';

/// The forms of task 43 of the tracker: a group of a set or with `...` in it,
/// nobody waits for. A form named `Free` ends, one named `Unknown` the rule
/// does not know; on a real queue every other one never ends.
const _setsAndSpreads =
    '''
$_desk
  Job<void> setFree() => enqueue<int, void>((ctx) async {
    unawaited({ctx.join(() => save(1).done)}.wait);
  });

  Job<void> spreadFree(bool flag) => enqueue<int, void>((ctx) async {
    unawaited(
      [
        ...{
          if (flag)
            ctx.join(() async {
              await save(2).done;
            }),
        },
      ].wait,
    );
  });

  Job<void> waitOfSetFree() => enqueue<int, void>((ctx) async {
    unawaited(Future.wait({ctx.join(() => save(3).done)}));
  });

  Job<void> spreadListFree() => enqueue<int, void>((ctx) async {
    unawaited(Future.wait([...[ctx.join(() => save(4).done)]]));
  });

  Job<void> spreadHeldFree() => enqueue<int, void>((ctx) async {
    final some = [ctx.join(() => save(5).done)];
    unawaited([...some].wait);
  });

  Job<void> heldSetFree() => enqueue<int, void>((ctx) async {
    final all = {ctx.join(() => save(6).done)};
    unawaited(all.wait);
  });

  Job<void> forInSetFree() => enqueue<int, void>((ctx) async {
    unawaited({for (final i in [1]) ctx.join(() => save(6 + i).done)}.wait);
  });

  Job<void> nullSpreadFree(bool flag) => enqueue<int, void>((ctx) async {
    final some = flag ? [ctx.join(() => save(8).done)] : null;
    unawaited([...?some].wait);
  });

  Job<void> setAwaited() => enqueue<int, void>((ctx) async {
    await {ctx.join(() => save(9).done)}.wait;
  });

  Job<void> spreadAwaited() => enqueue<int, void>((ctx) async {
    await [...{ctx.join(() => save(10).done)}].wait;
  });

  Job<void> spreadHeldAwaited() => enqueue<int, void>((ctx) async {
    final some = {ctx.join(() => save(11).done)};
    unawaited([...some].wait);
    await some.wait;
  });

  Job<void> firstAwaited() => enqueue<int, void>((ctx) async {
    final some = {ctx.join(() => save(12).done)};
    unawaited(some.wait);
    await some.first;
  });

  Job<void> mapUnknown() => enqueue<int, void>((ctx) async {
    unawaited({1: ctx.join(() => save(13).done)}.values.wait);
  });

  Job<void> spreadOfSpreadFree() => enqueue<int, void>((ctx) async {
    unawaited({...[...{ctx.join(() => save(14).done)}]}.wait);
  });

  Job<void> addedAwaited() => enqueue<int, void>((ctx) async {
    final all = <Future<void>>{};
    all.addAll([...{ctx.join(() => save(15).done)}]);
    await all.wait;
  });

  Job<void> droppedSetFree() => enqueue<int, void>((ctx) async {
    ({ctx.join(() => save(16).done)});
  });
}
''';

/// The forms of task 44 of the tracker: a job waits for a child or a job it
/// made and queued itself. A form named `Free` ends, one named `Unknown` the
/// rule does not know; on a real queue every other one never ends.
const _queuedByItself =
    '''
$_desk
  Job<void> kidAwaited() => enqueue<int, void>((ctx) async {
    final kid1 = ctx.child<void>((c) async {});
    enqueueJob(kid1);
    await kid1.done;
  });

  Job<void> kidValue() => enqueue<int, void>((ctx) async {
    final kid2 = ctx.child<void>((c) async {});
    enqueueJob(kid2);
    await ctx.join(() => kid2.value);
  });

  Job<void> jobAwaited() => enqueue<int, void>((ctx) async {
    final mine3 = job<int, void>((c) async {});
    enqueueJob(mine3);
    await mine3.done;
  });

  Job<void> jobRunFree() => enqueue<int, void>((ctx) async {
    final mine4 = job<int, void>((c) async {});
    await ctx.run(mine4);
    await mine4.done;
  });

  Job<void> kidRunFree() => enqueue<int, void>((ctx) async {
    final kid5 = ctx.child<void>((c) async {});
    await ctx.run(kid5);
    await kid5.done;
  });

  Job<void> queuedHandle() => enqueue<int, void>((ctx) async {
    final kid6 = ctx.child<void>((c) async {});
    final taken6 = enqueueJob(kid6);
    await taken6.done;
  });

  Job<void> queuedRight() => enqueue<int, void>((ctx) async {
    final kid7 = ctx.child<void>((c) async {});
    await enqueueJob(kid7).done;
  });

  Job<void> queuedInPlace() => enqueue<int, void>((ctx) async {
    await enqueueJob(ctx.child<void>((c) async {})).done;
  });

  Job<void> kidNotAwaitedFree() => enqueue<int, void>((ctx) async {
    final kid9 = ctx.child<void>((c) async {});
    enqueueJob(kid9);
    unawaited(kid9.done);
  });

  Job<void> kidGroup() => enqueue<int, void>((ctx) async {
    final kid10 = ctx.child<void>((c) async {});
    enqueueJob(kid10);
    await Future.wait([kid10.done]);
  });

  Job<void> kidCondition(bool flag) => enqueue<int, void>((ctx) async {
    final kid11 = ctx.child<void>((c) async {});
    enqueueJob(kid11);
    await (flag ? kid11.done : kid11.value);
  });

  Job<void> kidNamed() => enqueue<int, void>((ctx) async {
    final kid12 = ctx.child<void>((c) async {});
    enqueueJob(kid12);
    Future<void> later() async {
      await kid12.done;
    }

    await ctx.join(later);
  });

  Job<void> kidOtherFree() => enqueue<int, void>((ctx) async {
    final kid13 = ctx.child<void>((c) async {});
    other.keep(kid13);
    await kid13.done;
  });

  Job<void> kidLaterFree() => enqueue<int, void>((ctx) async {
    final kid14 = ctx.child<void>((c) async {});
    enqueueJob(kid14);
    enqueue<int, void>((c) async {
      await kid14.done;
    });
  });

  Job<void> kidAwaitedBeforeUnknown() => enqueue<int, void>((ctx) async {
    final kid15 = ctx.child<void>((c) async {});
    unawaited(Future<void>.delayed(Duration.zero, () => enqueueJob(kid15)));
    await kid15.done;
  });

  Job<void> kidCancelledFree() => enqueue<int, void>((ctx) async {
    final kid16 = ctx.child<void>((c) async {});
    enqueueJob(kid16);
    kid16.cancel();
    await kid16.done;
  });

  Job<void> jobCancelledFree() => enqueue<int, void>((ctx) async {
    final mine17 = job<int, void>((c) async {});
    enqueueJob(mine17);
    mine17.cancel();
    await mine17.done;
  });

  Job<void> kidEitherFree(bool flag) => enqueue<int, void>((ctx) async {
    final kid19 = ctx.child<void>((c) async {});
    if (flag) {
      enqueueJob(kid19);
      unawaited(kid19.done);
    } else {
      await ctx.run(kid19);
      await kid19.done;
    }
  });

  Job<void> kidNeverUnknown() => enqueue<int, void>((ctx) async {
    final kid20 = ctx.child<void>((c) async {});
    await kid20.done;
  });

  Job<void> kidInChild() => enqueue<int, void>((ctx) async {
    final kid21 = ctx.child<void>((c) async {});
    enqueueJob(kid21);
    await ctx.run(
      ctx.child<void>((c) async {
        await kid21.done;
      }),
    );
  });

  Job<void> kidInCleanup() => enqueue<int, void>((ctx) async {
    final kid22 = ctx.child<void>((c) async {});
    enqueueJob(kid22);
    ctx.onDispose(() async {
      await kid22.done;
    });
  });

  void keep(Job<void> job) => enqueueJob(job as SoloJob<void>);

  Job<void> kidCascade() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {})..ignoreFailure();
    enqueueJob(kid);
    await kid.done;
  });

  Job<void> kidParen() => enqueue<int, void>((ctx) async {
    final kid = (ctx.child<void>((c) async {}));
    enqueueJob(kid);
    await kid.done;
  });

  Job<void> kidCancelCascadeUnknown() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    enqueueJob(kid);
    kid..cancel();
    await kid.done;
  });

  Job<void> kidQueuedCascade() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    enqueueJob(kid..ignoreFailure());
    await kid.done;
  });

  Job<void> kidCascadeCancelUnknown() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {})..cancel();
    await kid.done;
  });

  Job<void> kidPickedUnknown(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    final other = ctx.child<void>((c) async {});
    enqueueJob(flag ? kid : other);
    await (flag ? kid : other).done;
  });

  Job<void> kidPickedFree(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    final other = ctx.child<void>((c) async {});
    enqueueJob(flag ? kid : other);
    unawaited(ctx.run(flag ? other : kid));
    await (flag ? other : kid).done;
  });

  Job<void> kidMaybeFree(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    final other = ctx.child<void>((c) async {});
    enqueueJob(flag ? kid : other);
    unawaited(ctx.run(flag ? other : kid));
    if (!flag) await kid.done;
  });

  Job<void> kidCascadeMaybeUnknown(bool flag) => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {})..ignoreFailure();
    enqueueJob(kid);
    if (flag) kid.cancel();
    await kid.done;
  });

  Job<void> jobAtOnce() => enqueue<int, void>((ctx) async {
    await job<int, void>((c) async {}).value;
  });

  Job<void> kidSelf() => enqueue<int, void>((ctx) async {
    final kid31 = ctx.child<void>((c) async {}, key: 'k');
    final taken31 = enqueueJob(kid31, policy: Policy.droppable);
    taken31.cancel();
    await taken31.done;
  }, key: 'k');

  Job<void> droppedFree() => enqueue<int, void>((ctx) async {
    final mine32 = job<int, void>((c) async {}, key: 'k');
    final taken32 = enqueueJob(mine32, policy: Policy.droppable);
    if (!identical(taken32, mine32)) await mine32.done;
  }, key: 'k');

  Job<void> droppableAwaited() => enqueue<int, void>((ctx) async {
    final mine41 = job<int, void>((c) async {}, key: 'other');
    enqueueJob(mine41, policy: Policy.droppable);
    await mine41.done;
  }, key: 'k');

  Job<void> droppedByOperatorFree() => enqueue<int, void>((ctx) async {
    final mine42 = job<int, void>((c) async {}, key: 'k');
    final taken42 = enqueueJob(mine42, policy: Policy.droppable);
    if (taken42 != mine42) await mine42.done;
  });

  Job<void> savedCancelledFree() => enqueue<int, void>((ctx) async {
    final mine43 = save(43)..cancel();
    await mine43.done;
  });

  Job<void> queuedOnThis() => enqueue<int, void>((ctx) async {
    final kid44 = ctx.child<void>((c) async {});
    this..enqueueJob(kid44);
    await kid44.done;
  });

  Job<void> takenCascade() => enqueue<int, void>((ctx) async {
    final kid45 = ctx.child<void>((c) async {});
    final taken45 = enqueueJob(kid45)..ignoreFailure();
    await taken45.done;
  });

  Job<void> takenThen() => enqueue<int, void>((ctx) async {
    final taken46 = enqueueJob(ctx.child<void>((c) async {}))
      ..done.then((_) {});
    await taken46.done;
  });

  Job<void> takenAwaitedCancelledFree() => enqueue<int, void>((ctx) async {
    final kid47 = ctx.child<void>((c) async {});
    final taken47 = enqueueJob(kid47);
    await taken47.cancel();
    await taken47.done;
  });

  Job<void> takenOfCancelledFree() => enqueue<int, void>((ctx) async {
    final kid48 = ctx.child<void>((c) async {})..ignoreFailure();
    final taken48 = enqueueJob(kid48..ignoreFailure());
    kid48.cancel();
    await taken48.done;
  });

  Job<void> cancelledAndThenFree() => enqueue<int, void>((ctx) async {
    final kid49 = ctx.child<void>((c) async {});
    final taken49 = enqueueJob(kid49)..cancel().then((_) {});
    await kid49.done;
    print(taken49.isFinished);
  });

  Job<void> droppedByKeyFree() => enqueue<int, void>((ctx) async {
    final kid50 = ctx.child<void>((c) async {}, key: 'k');
    enqueueJob(kid50, policy: Policy.droppable);
    await kid50.done;
  }, key: 'k');

  Job<void> droppedIfFinishedFree() => enqueue<int, void>((ctx) async {
    final mine51 = job<int, void>((c) async {}, key: 'k');
    enqueueJob(mine51, policy: Policy.droppable);
    if (mine51.isFinished) await mine51.done;
  });

  Job<void> sameKeyInTurn() => enqueue<int, void>((ctx) async {
    final kid52 = ctx.child<void>((c) async {}, key: 'k');
    enqueueJob(kid52);
    if (!kid52.isFinished) await kid52.done;
  }, key: 'k');

  Job<void> takenCancelledFree() => enqueue<int, void>((ctx) async {
    final kid33 = ctx.child<void>((c) async {});
    final taken33 = enqueueJob(kid33);
    taken33.cancel();
    await kid33.done;
  });

  Job<void> takenRead() => enqueue<int, void>((ctx) async {
    final kid34 = ctx.child<void>((c) async {});
    final taken34 = enqueueJob(kid34);
    print(taken34.isFinished);
    await kid34.done;
  });

  Job<void> cancelGivenFree() => enqueue<int, void>((ctx) async {
    final kid35 = ctx.child<void>((c) async {});
    enqueueJob(kid35);
    await ctx.join(kid35.cancel);
    await kid35.done;
  });

  Job<void> cancelGivenInParenthesesFree() => enqueue<int, void>((ctx) async {
    final kid36 = ctx.child<void>((c) async {});
    enqueueJob(kid36);
    await ctx.join((kid36).cancel);
    await kid36.done;
  });

  Job<void> cancelledLaterUnknown() => enqueue<int, void>((ctx) async {
    final kid37 = ctx.child<void>((c) async {});
    enqueueJob(kid37);
    ctx.onDispose(() => kid37.cancel());
    await kid37.done;
  });

  Job<void> cancelledRightFree() => enqueue<int, void>((ctx) async {
    final kid38 = ctx.child<void>((c) async {});
    enqueueJob(kid38).cancel();
    await kid38.done;
  });

  Job<void> cancelledRightCascadeFree() => enqueue<int, void>((ctx) async {
    final kid39 = ctx.child<void>((c) async {});
    final taken39 = enqueueJob(kid39)..cancel();
    await kid39.done;
    print(taken39.isFinished);
  });

  Job<void> takenGivenOnFree() => enqueue<int, void>((ctx) async {
    final kid40 = ctx.child<void>((c) async {});
    stop(enqueueJob(kid40));
    await kid40.done;
  });

  void stop(Job<void> job) => job.cancel();
}
''';

/// A chain of [depth] groups held in variables, each naming the one before it
/// twice, the last one dropped: no report, in steps that grow with [depth].
String _droppedChain(int depth) =>
    '''
$_desk
  Job<void> chain() => enqueue<int, void>((ctx) async {
    final p0 = ctx.join(() async { await save(0).done; });
${[for (var i = 1; i <= depth; i++) '    final p$i = Future.wait<void>([p${i - 1}, p${i - 1}]);'].join('\n')}
    unawaited(p$depth);
  });
}
''';

/// `await_own_queue` on bodies and parts given by their names: the graph of
/// the file adds the waits of the forms below and none of the pairs without
/// a deadlock. Task 27 of the tracker.
@reflectiveTest
class BodyGraphTest extends RuleTest {
  final awaitOwnQueue = AwaitOwnQueue();

  // Task 46.
  Future<void> test_in_lanes() => assertAt(_inLanes, [
    '[[save(20)]]',
    '[[load(22)]]',
    '[[save(23)]]',
    '[[save(1)]]',
    '[[save(3)]]',
    '[[save(5)]]',
    '[[save(7)]]',
    '[[load(8)]]',
    '[[save(9)]]',
    '[[save(11)]]',
    '[[save(13)]]',
    '[[save(15)]]',
    '[[save(16)]]',
    '[[save(24)]]',
    '[[post(26)]]',
    '[[save(28)]]',
    '[[save(61)]]',
    '[[save(62)]]',
    '[[save(65)]]',
    '[[save(67)]]',
    '[[save(120)]]',
    '[[save(121)]]',
    '[[save(122)]]',
    '[[save(131)]]',
    '[[save(132)]]',
    '[[save(133)]]',
    '[[save(134)]]',
    '[[save(135)]]',
    '[[save(143)]]',
    '[[save(85)]]',
    '[[save(91)]]',
    '[[post(93)]]',
    '[[save(94)]]',
    '[[save(96)]]',
    '[[save(97)]]',
    '[[save(98)]]',
    '[[save(100)]]',
    '[[save(101)]]',
    '[[save(102)]]',
    '[[save(103)]]',
    '[[save(106)]]',
    '[[save(107)]]',
    '[[save(108)]]',
    '[[save(109)]]',
    '[[save(104)]]',
    '[[save(105)]]',
  ]);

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

  // The starts of a child ask about the bodies around it, and each body is
  // asked about once. Round 1 of the review of task 28.
  Future<void> test_a_chain_of_children() => _assertStarts(_childrenChain);

  Future<void> test_children_of_one() => _assertStarts(_childrenOfOne);

  Future<void> _assertStarts(String Function(int depth) chain) async {
    const depth = 12;
    final before = startsAsked;
    await assertAt(chain(depth), ['await [[save(1)]]']);
    expect(startsAsked - before, lessThan(5 * depth));
  }

  // A start asks for the lane of the body around, and a job started in two
  // places asks once. Round 1 of the review of task 46.
  Future<void> test_a_chain_of_jobs_in_a_lane() async {
    const depth = 12;
    final before = jobLanesAsked;
    await assertAt(_jobsInALane(depth), ['await [[save(1)]]']);
    expect(jobLanesAsked - before, lessThan(5 * depth * depth));
  }

  // A child that names itself does not compile, and the rule ends on it and
  // goes on with the file.
  Future<void> test_a_child_started_in_itself() async {
    const code =
        '''
$_desk
  Job<void> loop() => enqueue<int, void>((ctx) async {
    unawaited(save(0).done);
    late final SoloJob<void> kid = ctx.child<void>((c) async {
      await save(1).done;
      await c.run(kid);
    });
    await save(2).done;
  });
}
''';
    newFile(testFile.path, code);
    final found = (await resolveFile(testFile.path)).diagnostics;
    expect(
      [
        for (final one in found)
          if (one.diagnosticCode.lowerCaseName == awaitOwnQueue.name)
            code.substring(one.offset, one.offset + one.length),
      ],
      ['save(1)', 'save(2)'],
    );
  }

  // A group that names itself does not compile, and the rule ends on it and
  // goes on with the file.
  Future<void> test_a_group_in_itself() async {
    const code =
        '''
$_desk
  Job<void> loop() => enqueue<int, void>((ctx) async {
    final all = <Future<void>>{
      ctx.join(() async {
        await save(1).done;
      }),
      ...all,
    };
    unawaited(all.wait);
    await save(2).done;
  });
}
''';
    newFile(testFile.path, code);
    final found = (await resolveFile(testFile.path)).diagnostics;
    expect(
      [
        for (final one in found)
          if (one.diagnosticCode.lowerCaseName == awaitOwnQueue.name)
            code.substring(one.offset, one.offset + one.length),
      ],
      ['save(1)', 'save(2)'],
    );
  }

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

  Future<void> test_round_two() async {
    const cleanup = "Don't wait for 'save' in a cleanup";
    const run = "Run the job with 'ctx.run' instead of the queue";
    const spans = [
      'save(7)',
      'save(8)',
      'save(9)',
      'save(10)',
      'save(11)',
      'task',
      'task1',
      'task2',
      'done1',
      'group1',
      'done2',
      'save(24)',
      'save(25)',
      'save(26)',
      'b',
      'both',
      'done3',
      'group2',
      'done7',
    ];
    await assertDiagnostics(_roundTwo, [
      for (final span in spans)
        lint(
          span.startsWith('save')
              ? _roundTwo.indexOf(span)
              : _roundTwo.indexOf('await $span;') + 'await '.length,
          span.length,
          correctionContains: span == 'group2' ? cleanup : run,
        ),
    ]);
  }

  Future<void> test_held() => assertAt(_held, [
    'await [[g1]]',
    'await [[t2]]',
    'await [[t3]]',
    '=> [[save(6)]]',
    '=> [[save(7)]]',
    '=> [[save(8)]]',
    '=> [[save(9)]]',
    'await [[b]]',
    'await [[g4]]',
    '=> [[save(12)]]',
    '=> [[save(15)]]',
  ]);

  Future<void> test_assigned() =>
      assertAt(_assigned, ['[[save(6)]]', '[[save(7)]]', '[[save(8)]]']);

  Future<void> test_alive() => assertAt(_alive, [
    'await [[group]]',
    '[[save(2)]]',
    '[[save(3)]]',
    '[[save(4)]]',
    '[[save(9)]]',
    '[[save(10)]]',
    '[[save(11)]]',
    '[[save(12)]]',
    '[[save(13)]]',
  ]);

  Future<void> test_unwaited() => assertAt(_unwaited, [
    '[[save(13)]]',
    '[[save(14)]]',
    'await [[task]];\n    }\n\n    await l',
    'await [[task]];\n    }))',
    '[[save(19)]]',
    '[[save(20)]]',
    '[[save(21)]]',
    '[[save(22)]]',
    'await [[task]];\n    }\n\n    Future<void> outer() => later();\n    a',
    'await [[task]];\n      i',
    'await [[task]];\n    }\n\n    await w',
    '[[save(37)]]',
    '[[save(41)]]',
    '[[save(42)]]',
    'await [[task]];\n    });\n  });\n\n  Job<void> g',
    '[[save(45)]]',
    '[[save(46)]]',
    'await [[task]];\n    }\n\n    unawaited(later());\n   ',
    '[[save(54)]]',
    '[[save(55)]]',
    '[[save(57)]]',
  ]);

  // Rounds 1 and 2 of the review of task 37.
  Future<void> test_dropped() => assertAt(_dropped, [
    '[[save(6)]]',
    '[[save(7)]]',
    '[[save(8)]]',
    '[[save(9)]]',
    '[[save(10)]]',
    '[[save(13)]]',
    '[[save(15)]]',
    '[[save(16)]]',
    '[[save(19)]]',
    '[[save(17)]]',
    '[[save(22)]]',
    '[[save(18)]]',
  ]);

  Future<void> test_unwaited_names() => assertAt(_unwaitedNames, [
    'await [[saving1]];',
    'await [[saving2]]',
    '[[save(4)]]',
    '[[save(5)]]',
    '[[save(6)]]',
    'await [[saving9]]',
    'await [[saving11]]',
    'await [[saving12]]',
    'await [[saving13]]',
    'await [[saving16]]',
    'await [[saving17]]',
    'await [[saving18]]',
    'await [[saving19]]',
    'await [[saving20]]',
    'await [[saving21]]',
  ]);

  // Round 1 of the review of task 28.
  Future<void> test_starts_around() => assertAt(_startsAround, [
    '[[save(1)]]',
    '[[save(2)]]',
    '[[save(3)]]',
    '[[save(4)]]',
    '[[save(5)]]',
    '[[save(6)]]',
    '[[save(7)]]',
    '[[save(8)]]',
    '[[save(9)]]',
    '[[save(10)]]',
    '[[save(11)]]',
    '[[save(12)]]',
    '[[save(13)]]',
    '[[save(14)]]',
    '[[save(15)]]',
    '[[save(16)]]',
    '[[save(17)]]',
    '[[save(18)]]',
    '[[save(19)]]',
    '[[save(20)]]',
    '[[save(21)]]',
    '[[save(22)]]',
    '[[save(27)]]',
    'await [[mine.done]];\n    }',
    '[[save(31)]]',
    '[[save(32)]]',
    '[[save(202)]]',
    'await [[saving7]]',
    '[[save(209)]]',
    '[[save(210)]]',
    '[[save(211)]]',
    '[[save(71)]]',
    '[[save(72)]]',
    '[[save(73)]]',
    '[[save(80)]]',
    '[[save(81)]]',
    '[[save(84)]]',
  ]);

  // Task 28, found while working on task 42.
  Future<void> test_conditions_elsewhere() => assertAt(_conditionsElsewhere, [
    '=> [[saving5]]',
    'await [[saving6]]',
    'await [[saving7]]',
    'await [[saving8]]',
    'await [[saving10]]',
    'await [[saving13]]',
  ]);

  // Task 44.
  Future<void> test_queued_by_itself() => assertAt(_queuedByItself, [
    '[[kid1.done]]',
    '[[kid2.value]]',
    '[[mine3.done]]',
    '[[taken6.done]]',
    '[[enqueueJob(kid7)]]',
    'await [[enqueueJob(ctx.child<void>((c) async {}))]]',
    '[[kid10.done]]',
    '[[kid11.done]]',
    '[[kid11.value]]',
    '[[kid12.done]]',
    '[[kid21.done]]',
    '[[kid22.done]]',
    'await [[kid.done]];\n  });\n\n  Job<void> kidPa',
    'await [[kid.done]];\n  });\n\n  Job<void> kidCan',
    'await [[kid.done]];\n  });\n\n  Job<void> kidCascadeC',
    'await [[job<int, void>((c) async {})]]',
    '[[taken31.done]]',
    '[[mine41.done]]',
    '[[kid44.done]]',
    '[[taken45.done]]',
    '[[taken46.done]]',
    '[[kid52.done]]',
    '[[kid34.done]]',
  ]);

  // Task 43.
  Future<void> test_sets_and_spreads() => assertAt(_setsAndSpreads, [
    '[[save(9)]]',
    '[[save(10)]]',
    '[[save(11)]]',
    '[[save(12)]]',
    '[[save(13)]]',
    '[[save(15)]]',
  ]);

  // Task 42.
  Future<void> test_read_in_text() => assertAt(_readInText, [
    '[[save(1)]]',
    '[[save(2)]]',
    'await [[saving3]]',
    'await [[saving4]]',
    '[[save(17)]]',
    '[[save(18)]]',
    '[[save(19)]]',
    'await [[held]];\n        }',
    '[[save(23)]]',
    '[[save(24)]]',
    '=> [[saving27]]',
    'await [[saving61]]',
    '([[saving62]]',
  ]);

  // Task 28.
  Future<void> test_started() => assertAt(_started, [
    '[[save(2)]]',
    '[[saving3.done]]',
    '[[saving4.done]]',
    '[[saving5.done]]',
    '[[saving6.done]]',
    '[[save(7)]]',
    '[[saving8.done]]',
    '[[saving9.done]]',
    '[[saving10.done]]',
    '[[saving12.done]]',
    '[[saving13.done]]',
    '[[saving14.done]]',
    '[[saving15.done]]',
    '[[saving16.done]]',
    '[[saving20.done]]',
    '[[saving21.done]]',
    '[[save(22)]]',
    '[[save(24)]]',
    '[[saving29.done]]',
  ]);

  Future<void> test_round_three() => assertAt(_roundThree, [
    'await [[Future.wait(calls)]]',
    'await [[pair.wait]]',
    '=> [[same.wait]]',
    'await [[save(9)]]',
    'await [[save(10)]]',
    '=> [[save(12)]]',
    '=> [[save(13)]]',
    '=> [[save(14)]]',
    '=> [[save(18)]]',
    '=> [[save(15)]]',
    '=> [[save(16)]]',
  ]);

  Future<void> test_lent() => assertAt(_lent, [
    '=> [[save(1)]]',
    'await [[save(2)]]',
    '=> [[save(3)]]',
    '=> [[save(4)]]',
    'await [[save(5)]]',
    'await [[save(9)]]',
    'await [[save(10)]]',
  ]);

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

  // So is a chain of conditions of the parent, each naming two before it.
  Future<void> test_scale_of_conditions() => _expectConditionsReadOnce(
    this,
    spans: ['await [[f39]]', '=> [[save(1)]]'],
  );

  // A chain of groups in variables, each naming the one before twice, the
  // last one dropped, is walked once for each variable, not once for each way
  // to it. Round 1 of the review of task 37 of the tracker.
  Future<void> test_scale_of_dropped_groups() async {
    const depth = 16;
    final before = unwaitedSteps;
    await assertAt(_droppedChain(depth), []);
    expect(unwaitedSteps - before, lessThan(40 * depth));
  }

  // A group whose futures are read again and again by the groups after it is
  // taken apart once for each reading of it, not for each way to it.
  Future<void> test_scale_of_groups() async {
    const depth = 40;
    final before = bodyGraphSteps;
    await assertAt(_groups(depth), ['await [[save(1)]]']);
    expect(bodyGraphSteps - before, lessThan(_stepsPerBody * depth));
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

/// Asserts that [test] reports [spans] in chains of 40 conditions, and reads
/// each of the conditions a few times, not once for each way to it.
Future<void> _expectConditionsReadOnce(
  RuleTest test, {
  List<String> spans = const [],
}) async {
  const depth = 40;
  final before = heldConditionsRead;
  await test.assertAt(_conditions(depth), spans);
  expect(heldConditionsRead - before, lessThan(40 * depth));
}

/// [depth] conditions of the parent, each naming the two before it, the last
/// waited for in a child; the same of calls that hand an outcome back; and
/// groups of other futures, each naming the one before twice.
String _conditions(int depth) =>
    '''
$_desk
  Job<void> inChild(bool flag) => enqueue<int, void>((ctx) async {
    final f0 = save(0).done;
    final f1 = save(0).done;
${[for (var i = 2; i < depth; i++) '    final f$i = flag ? f${i - 1} : f${i - 2};'].join('\n')}
    Future<void> step(SoloContext<int, int> c) async {
      await f${depth - 1};
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> handedBack(bool flag) => enqueue<int, void>((ctx) async {
    Future<Outcome<void>> finish() => save(1).done;
    final p0 = ctx.join(finish);
    final p1 = ctx.join(finish);
${[for (var i = 2; i < depth; i++) '    final p$i = flag ? p${i - 1} : p${i - 2};'].join('\n')}
    await p${depth - 1};
  });

  Job<void> groups() => enqueue<int, void>((ctx) async {
    final g0 = Future.wait([Future<int>.value(1)]);
${[for (var i = 1; i < depth; i++) '    final g$i = Future.wait([g${i - 1}, g${i - 1}]);'].join('\n')}
    Future<void> step(SoloContext<int, int> c) async {
      await g${depth - 1};
    }

    await ctx.run(ctx.child<void>(step));
  });
}
''';

/// [depth] records of the parent, each reading `.wait` of the one before
/// twice; the body waits for the last of them, and so for the first.
String _groups(int depth) =>
    '''
$_desk
  Job<void> groups() => enqueue<int, void>((ctx) async {
    Future<int> finish() async {
      await save(1).done;
      return 1;
    }

    final Pair r0 = (ctx.join(finish), Future<int>.value(2));
${[for (var i = 1; i < depth; i++) '    final Pair r$i = (r${i - 1}.wait, r${i - 1}.wait);'].join('\n')}
    await r${depth - 1}.wait;
  });
}

typedef Pair = (Future<Object?>, Future<Object?>);
''';

/// `bare_await` keeps quiet where `await_own_queue` reports a wait the graph
/// adds, and speaks where it does not. Task 27 of the tracker.
@reflectiveTest
class BareAwaitOnBodyGraphTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('bare_await');

  // Task 46.
  Future<void> test_in_lanes() => assertAt(_inLanes, [
    '[[await]] post(21',
    '[[await]] post(2)',
    '[[await]] post(4',
    '[[await]] post(6)',
    '[[await]] post(10',
    '[[await]] post(12',
    '[[await]] save(14)',
    '[[await]] save(25',
    '[[await]] save(27',
    '[[await]] save(30',
    '[[await]] save(29',
    '[[await]] post(63',
    '[[await]] save(64',
    '[[await]] post(66',
    '[[await]] post(68',
    '[[await]] save(69',
    '[[await]] save(125',
    '[[await]] launch(_launchCtx ?? ctx);\n   ',
    '[[await]] save(130',
    '[[await]] save(136',
    '[[await]] save(137',
    '[[await]] save(140',
    '[[await]] save(141',
    '[[await]] (pending = launch)(_',
    '[[await]] save(142',
    '[[await]] launch(_launchCtx ?? ctx);\n  }',
    '[[await]] post(8',
    '[[await]] save(87',
    '[[await]] save(88',
    '[[await]] save(89',
    '[[await]] save(90',
    '[[await]] save(92',
    '[[await]] ctx.run(ctx.child<void>(_i',
    '[[await]] save(95',
    '[[await]] a.j',
    '[[await]] o',
    '[[await]] post(99',
    '[[await]] ctx.run(ctx.child<void>(_p',
    '[[await]] ctx.join(() a',
    '[[await]] save(110',
    '[[await]] save(111',
  ]);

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

  Future<void> test_held() => assertAt(_held, ['[[await]] f6']);

  Future<void> test_lent() => assertAt(_lent, [
    '[[await]] ctx.run(ctx.child<void>(step));\n      }),',
    '[[await]] save(11)',
  ]);

  Future<void> test_assigned() => assertAt(_assigned, [
    '[[await]] enqueue<int, void>((ctx) async {\n      ctx = parent;\n      c',
    '[[await]] save(1',
    '[[await]] enqueue<int, void>((ctx) async {\n      (',
    '[[await]] enqueue<int, void>((ctx) async {\n      f',
    '[[await]] enqueue<int, void>(s',
    '[[await]] enqueue<int, void>((ctx) async {\n      ctx = parent;\n      a',
    '[[await]] save(5',
    '[[await]] enqueue<int, void>(_',
    '[[await]] enqueue<int, void>((ctx) async {\n      ctx = parent;\n      a',
    '[[await]] enqueue<int, void>((ctx) async {\n      ctx+',
    '[[await]] enqueue<int, void>((ctx) async {\n      --',
  ]);

  Future<void> test_alive() =>
      assertAt(_alive, ['[[await]] ctx.run(\n       ']);

  Future<void> test_unwaited() => assertAt(_unwaited, [
    '[[await]] l',
    '[[await]] Future.wait([1,',
    '[[await]] p;\n  });\n\n  Job<void> th',
    '[[await]] ctx.join(() =',
    '[[await]] Future.wait(a',
    '[[await]] outer();\n  });\n\n  Job<void> t',
    '[[await]] outer();\n  });\n\n  Job<void> r',
    '[[await]] walk(2',
    '[[await]] save(38',
    '[[await]] Future.m',
    '{\n    [[await]] for',
    '[[await]] s.h',
    '[[await]] Future.wait([1]',
    '[[await]] wh',
    '[[await]] u',
    '[[await]] s.f',
  ]);

  // Rounds 1 and 2 of the review of task 37.
  Future<void> test_dropped() => assertAt(_dropped, [
    '[[await]] Future.wait(list);\n  });\n\n  Job<void> l',
    '[[await]] Future.wait(list);\n  });\n\n  Job<void> e',
    '[[await]] s.listen((_) {}).a',
    '[[await]] s.listen((_) {}).c',
    '[[await]] ctx.join<Stream<Object?>>(() async* {\n      await save(15',
    '[[await]] ctx.join<Stream<Object?>>(() async* {\n      await save(16',
    '[[await]] s.f',
    '[[await]] h',
    'Future<void>.value([[await]]',
    '[[await]] (',
    '[[await]] Future.wait({',
  ]);

  Future<void> test_unwaited_names() => assertAt(_unwaitedNames, [
    '[[await]] later();\n  }',
    '[[await]] later();\n    a',
    '[[await]] se',
    '[[await]] (l',
    '[[await]] later.',
    '[[await]] ()',
    '[[await]] b',
    '[[await]] F',
  ]);

  // Round 1 of the review of task 28.
  Future<void> test_starts_around() => assertAt(_startsAround, [
    '[[await]] mine.done;\n     ',
    '[[await]] save(24',
    '[[await]] save(25',
    '[[await]] save(29',
    '[[await]] save(30',
    '[[await]] mine1',
    '[[await]] save(214',
    '[[await]] save(215',
    '[[await]] save(82',
    '[[await]] save(83',
  ]);

  // Task 28, found while working on task 42.
  Future<void> test_conditions_elsewhere() => assertAt(_conditionsElsewhere, [
    '[[await]] saving2',
    '[[await]] saving9',
  ]);

  // Task 44.
  Future<void> test_queued_by_itself() => assertAt(_queuedByItself, [
    '[[await]] mine4.',
    '[[await]] kid5.',
    '[[await]] kid13',
    '[[await]] kid14',
    '[[await]] kid15',
    '[[await]] kid16',
    '[[await]] mine1',
    '[[await]] kid19',
    '[[await]] kid20',
    '[[await]] kid.done;\n  });\n\n  Job<void> kidQ',
    '[[await]] kid.done;\n  });\n\n  Job<void> kidPi',
    '[[await]] (flag ? kid ',
    '[[await]] (flag ? o',
    '!flag) [[await]]',
    '[[await]] kid.done;\n  });\n\n  Job<void> j',
    'mine32)) [[await]]',
    'mine42) [[await]]',
    '[[await]] mine43',
    '[[await]] taken47.c',
    '[[await]] taken47.d',
    '[[await]] taken48',
    '[[await]] kid49',
    '[[await]] kid50',
    'mine51.isFinished) [[await]]',
    '[[await]] kid33',
    '[[await]] kid35',
    '[[await]] kid36',
    '[[await]] kid37',
    '[[await]] kid38',
    '[[await]] kid39',
    '[[await]] kid40',
  ]);

  // Task 43.
  Future<void> test_sets_and_spreads() => assertAt(_setsAndSpreads, [
    '[[await]] {',
    '[[await]] [',
    '[[await]] some.w',
    '[[await]] some.f',
    '[[await]] a',
  ]);

  // Task 42.
  Future<void> test_read_in_text() => assertAt(_readInText, [
    '[[await]] () async {\n      await savi',
    '[[await]] b',
    '[[await]] later();\n  });\n\n  Job<void> l',
    '[[await]] () async {\n      await save(6',
    '[[await]] () async {\n      r',
    '[[await]] Future<',
    '[[await]] () async {\n      s',
    '[[await]] () async {\n      await save(1',
    '[[await]] () async {\n      await o',
    '[[await]] () async {\n      await F',
    '[[await]] Future.wait([1',
  ]);

  // Task 28.
  Future<void> test_started() => assertAt(_started, [
    '[[await]] saving1.',
    '[[await]] saving11',
    '[[await]] saving18',
    '[[await]] saving19',
    '[[await]] save(23',
    '[[await]] saving25',
    '[[await]] saving27',
    '[[await]] save(28',
  ]);

  Future<void> test_round_three() => assertAt(_roundThree, [
    '[[await]] save(2)',
    '[[await]] Future.wait(before)',
    '[[await]] Future.wait(cleared)',
    '[[await]] save(11)',
  ]);

  // Where the graph reports nothing the rule speaks as before, and on a group
  // itself, whose future is none of the context's.
  Future<void> test_round_two() => assertAt(_roundTwo, [
    '[[await]] listed',
    '[[await]] paired',
    '[[await]] enqueue<int, void>((own1)',
    '[[await]] enqueue<int, void>((own2)',
    '[[await]] enqueue<int, void>((own3)',
    '[[await]] task3',
    '[[await]] Future.wait(work)',
    '[[await]] work.wait',
    '[[await]] both1',
    '[[await]] done4',
    '[[await]] done5',
    '[[await]] done6',
    '[[await]] save(36)',
  ]);

  Future<void> test_scale_of_conditions() =>
      _expectConditionsReadOnce(this, spans: ['[[await]] g39']);
}

/// `discarded_outcome` keeps quiet where `await_own_queue` reports a wait the
/// graph adds, and speaks where it does not. Task 27 of the tracker.
@reflectiveTest
class DiscardedOutcomeOnBodyGraphTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => _registered().rule('discarded_outcome');

  // Task 46.
  Future<void> test_in_lanes() => assertAt(_inLanes, [
    'post(21).[[done]]',
    'post(2).[[done]]',
    'post(4).[[done]]',
    'post(6).[[done]]',
    'post(10).[[done]]',
    '12).[[done]]',
    '14).[[done]]',
    'save(25).[[done]]',
    '27).[[done]]',
    'save(30).[[done]]',
    '29).[[done]]',
    '63).[[done]]',
    '64).[[done]]',
    '66).[[done]]',
    '68).[[done]]',
    '69).[[done]]',
    '125).[[done]]',
    '130).[[done]]',
    '136).[[done]]',
    '137).[[done]]',
    '140).[[done]]',
    '141).[[done]]',
    '142).[[done]]',
    '86).[[done]]',
    '87).[[done]]',
    '88).[[done]]',
    '89).[[done]]',
    '90).[[done]]',
    '92).[[done]]',
    '95).[[done]]',
    'other.[[done]]',
    '99).[[done]]',
    '110).[[done]]',
    '111).[[done]]',
  ]);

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

  // A condition or a future made by another job, or before the job is queued,
  // keeps its report.
  Future<void> test_round_two() => assertAt(_roundTwo, [
    'await [[f]];\n        }',
    'await [[f]];\n    }\n\n    await enqueue',
    'await [[task3]]',
    'await [[done4]]',
    'await [[done5]]',
    'await [[done6]]',
    'save(36).[[done]]',
  ]);

  Future<void> test_held() => assertAt(_held, [
    'await [[f6]]',
    '[[flag ? ctx.join(a) : ctx.join(b)]]);\n  });\n\n  Job<void> droppedFree',
  ]);

  Future<void> test_scale_of_conditions() => _expectConditionsReadOnce(this);

  Future<void> test_lent() => assertAt(_lent, [
    'save(11).[[done]]',
    'save(6).[[done]]',
    'save(7).[[done]]',
    'await [[ctx.join(finish)]];\n    }\n\n    if (flag)',
  ]);

  // Another queue in one of the branches keeps the outcome of the call.
  Future<void> test_assigned() => assertAt(_assigned, [
    '1).[[done]]',
    '2).[[done]]',
    '3).[[done]]',
    '4).[[done]]',
    '5).[[done]]',
    '9).[[done]]',
    '10).[[done]]',
  ]);

  Future<void> test_alive() => assertAt(_alive, [
    '5).[[done]]',
    '6).[[done]]',
    '[[child.join(finish)]]',
    '8).[[done]]',
    '14).[[done]]',
  ]);

  Future<void> test_unwaited() => assertAt(_unwaited, [
    'save(1).[[done]]',
    'save(2).[[done]]',
    'save(4).[[done]]',
    'save(5).[[done]]',
    'save(7).[[done]]',
    'await [[task]];\n    }\n\n    unawaited(later());\n  }',
    'await [[task]];\n    });\n  });\n\n  Job<void> c',
    'await [[task]];\n    }\n\n    Future<void> outer() => later();\n    u',
    'await [[task]];\n    }\n\n    unawaited(w',
    'await [[task]];\n    };',
    '36).[[done]]',
    '38).[[done]]',
    '39).[[done]]',
    '40).[[done]]',
    '47).[[done]]',
    '50).[[done]]',
    'await [[task]];\n    }\n ',
    '       await [[task]]',
  ]);

  // Rounds 1 and 2 of the review of task 37.
  Future<void> test_dropped() => assertAt(_dropped, [
    'save(1).[[done]]',
    'save(2).[[done]]',
    'save(3).[[done]]',
    '4).[[done]]',
    'save(5).[[done]]',
    '}).[[done]]',
    '20).[[done]]',
    '21).[[done]]',
  ]);

  Future<void> test_unwaited_names() => assertAt(_unwaitedNames, [
    'await [[saving3]]',
    'await [[saving7]]',
    'await [[saving8]]',
    'await [[saving10]]',
    'await [[saving14]]',
    'await [[saving15]];\n    }',
    'await [[saving15]];\n      }),\n    );\n   ',
    'await [[saving15]];\n      }),\n    );\n  }',
    'await [[saving22]]',
    'await [[saving23]]',
  ]);

  // Round 1 of the review of task 28.
  Future<void> test_starts_around() => assertAt(_startsAround, [
    '       await mine.[[done]]',
    '24).[[done]]',
    '25).[[done]]',
    '29).[[done]]',
    '30).[[done]]',
    'mine1.[[done]]',
    'await [[saving3]]',
    'await [[saving5]]',
    'await [[saving12]]',
    '214).[[done]]',
    '215).[[done]]',
    '82).[[done]]',
    '83).[[done]]',
  ]);

  // Task 28, found while working on task 42.
  Future<void> test_conditions_elsewhere() => assertAt(_conditionsElsewhere, [
    'await [[saving2]]',
    '=> [[saving3]]',
    'await [[saving9]]',
    'await [[saving14]]',
    'await [[saving15]]',
  ]);

  // Task 44.
  Future<void> test_queued_by_itself() => assertAt(_queuedByItself, [
    'mine4.[[done]]',
    'kid5.[[done]]',
    'kid13.[[done]]',
    'kid14.[[done]]',
    'kid15.[[done]]',
    'kid16.[[done]]',
    'mine17.[[done]]',
    'await kid19.[[done]]',
    'kid20.[[done]]',
    'await kid.[[done]];\n  });\n\n  Job<void> kidQ',
    'await kid.[[done]];\n  });\n\n  Job<void> kidPi',
    'other).[[done]]',
    'kid).[[done]]',
    '!flag) await kid.[[done]]',
    'mine32.[[done]]',
    'mine42.[[done]]',
    'mine43.[[done]]',
    'taken47.[[done]]',
    'taken48.[[done]]',
    'kid49.[[done]]',
    'kid50.[[done]]',
    'mine51.[[done]]',
    'kid33.[[done]]',
    'kid35.[[done]]',
    'kid36.[[done]]',
    'kid37.[[done]]',
    'kid38.[[done]]',
    'kid39.[[done]]',
    'kid40.[[done]]',
  ]);

  // Task 43.
  Future<void> test_sets_and_spreads() =>
      assertAt(_setsAndSpreads, ['save(2).[[done]]', '[[some.first]]']);

  // Task 42.
  Future<void> test_read_in_text() => assertAt(_readInText, [
    'save(5).[[done]]',
    'save(6).[[done]]',
    '[[() async {\n      return save(7).done;\n    }()]]',
    '[[Future<void>.value().then((_) => save(8).done)]]',
    'save(9).[[done]]',
    'await [[saving10]]',
    '12).[[done]]',
    '13).[[done]]',
    '16).[[done]]',
    '20).[[done]]',
    '21).[[done]]',
    'await [[saving63]]',
  ]);

  // Task 28.
  Future<void> test_started() => assertAt(_started, [
    'saving1.[[done]]',
    'saving11.[[done]]',
    'saving18.[[done]]',
    'saving19.[[done]]',
    '23).[[done]]',
    'saving25.[[done]]',
    'saving26.[[done]]',
    'saving27.[[done]]',
    '28).[[done]]',
  ]);

  Future<void> test_round_three() => assertAt(_roundThree, [
    'save(1).[[done]]',
    'save(2).[[done]]',
    'save(11).[[done]]',
    'await [[ctx.join(flag ? finish : () => other.save(17).done)]]',
  ]);

  Future<void> test_places() => assertAt(_places, [
    'save(2).[[done]]',
    'await [[done]];\n    }\n\n    unawaited',
    'save(10).[[done]]',
  ]);
}
