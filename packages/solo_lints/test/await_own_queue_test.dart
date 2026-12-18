// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:solo_lints/src/context.dart';
import 'package:solo_lints/src/rules/await_own_queue.dart';
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AwaitOwnQueueTest);
  });
}

/// The pairs of methods of the children page: `_sync` and `_recordPath` make
/// a job and start nothing, `sync` and `recordPath` queue it.
const _syncer = r'''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  SoloJob<String> _sync(int item) => job<int, String>((ctx) async => '$item');

  Job<String> sync(int item) => enqueueJob(_sync(item));

  SoloJob<void> _recordPath(String path) => job<int, void>((ctx) async {});

  Job<void> recordPath(String path) => enqueueJob(_recordPath(path));
''';

@reflectiveTest
class AwaitOwnQueueTest extends RuleTest {
  final awaitOwnQueue = AwaitOwnQueue();

  @override
  AbstractAnalysisRule get underTest => awaitOwnQueue;

  // The mock SDK has no `ignore` of a future.
  Future<void> test_action_of_an_ignored_join() => assertAt('''
import 'package:solo/solo.dart';

extension on Future<Object?> {
  void ignore() {}
}

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {});

  Job<void> ignored() => enqueue<int, void>((ctx) async {
    ctx.join(() => save().done).ignore();
  });
}
''', []);

  Future<void> test_mistakes_page_wrong() => assertAt(
    '''
$_syncer
  Job<void> syncAndRecord(int item) => enqueue<int, void>((ctx) async {
    final path = await sync(item).value;
    await recordPath(path).value;
  });
}
''',
    ['await [[sync(item)]]', 'await [[recordPath(path)]]'],
  );

  Future<void> test_mistakes_page_right() => assertAt('''
$_syncer
  Job<void> syncAndRecord(int item) => enqueue<int, void>((ctx) async {
    final path = await ctx.run(_sync(item));
    await ctx.run(_recordPath(path));
  });
}
''', []);

  // A condition waits for the branch it takes, and picks a cleanup or an
  // action the job waits for all the same; a cleanup registered from a
  // cancellation callback, or from unattended work that runs right at the
  // call, is the job's too. Unattended work that goes on after the call, and
  // the rest of such callbacks, the job does not wait for. Task 34 of the
  // tracker.
  Future<void> test_conditions_and_callbacks() => assertAt(
    '''
import 'dart:async';
$_syncer
  late final Syncer other;

  Job<void> chosen(bool flag) => enqueue<int, void>((ctx) async {
    await (flag ? sync(1).value : other.sync(2).value);
    await ctx.join(flag ? () => sync(3).value : () => sync(4).value);
    ctx.onDispose(() => flag ? sync(5).value : sync(6).value);
    ctx.onDispose(flag ? () => sync(7).value : () => sync(8).value);
    ctx.unattended(() {
      ctx.onDispose(() => sync(9).value);
    });
    ctx.onCancel(() {
      ctx.onDispose(() => sync(10).value);
    });
  });

  Job<void> nested(bool flag) => enqueue<int, void>((ctx) async {
    ctx.onCancel((() {
      ctx.onDispose(() => sync(14).value);
    }));
    ctx.unattended(
      flag
          ? () {
              ctx.onDispose(() => sync(15).value);
            }
          : () {},
    );
    ctx.onCancel(() {
      ctx.unattended(() {
        ctx.onDispose(() => sync(16).value);
      });
    });
    await ctx.join(
      () async {},
      onCancel: () {
        ctx.onDispose(() => sync(17).value);
      },
    );
    final task = flag ? sync(18).done : sync(19).done;
    await task;
  });

  Job<void> made(bool flag) {
    final early = flag ? sync(20).done : sync(21).done;
    return enqueue<int, void>((ctx) async {
      await early;
    });
  }

  Job<void> queuedAgain(bool flag) => enqueue<int, void>((ctx) async {
    final early = flag ? sync(22).done : sync(23).done;
    unawaited(
      enqueue<int, void>((c) async {
        await early;
      }).done,
    );
  });

  Job<void> loose() => enqueue<int, void>((ctx) async {
    ctx.unattended(() async {
      await Future<void>.delayed(Duration.zero);
      ctx.onDispose(() => sync(11).value);
    });
    ctx.onCancel(() {
      unawaited(ctx.join(() => sync(12).value));
    });
    ctx.unattended(() {
      unawaited(sync(13).value);
    });
  });
}
''',
    [
      '? [[sync(1)]]',
      '? () => [[sync(3)]]',
      ': () => [[sync(4)]]',
      '? [[sync(5)]]',
      ': [[sync(6)]]',
      '? () => [[sync(7)]]',
      ': () => [[sync(8)]]',
      '=> [[sync(9)]]',
      '=> [[sync(10)]]',
      '=> [[sync(14)]]',
      '=> [[sync(15)]]',
      '=> [[sync(16)]]',
      '=> [[sync(17)]]',
      'await [[task]]',
    ],
  );

  // A body that types its context as a JobContext runs where it is given:
  // given right there to enqueue here, to child of a body queued here, or as
  // a method given to enqueue, its wait for the own queue is a deadlock, and
  // so is the job it hands back. A
  // core job and a body given to another controller are not queued here.
  // Task 35 of the tracker.
  Future<void> test_body_taking_a_job_context() => assertAt(
    '''
$_syncer
  late final Syncer other;

  Job<void> plain() => enqueue<int, void>((JobContext ctx) async {
    await sync(1).value;
    await ctx.run(ctx.child((JobContext child) async {
      await sync(2).value;
    }));
  });

  Future<void> _step(JobContext ctx) async {
    await sync(3).value;
  }

  Job<void> named() => enqueue<int, void>(_step);

  Job<void> handed() =>
      enqueue<int, void>((JobContext ctx) async => sync(6).done);

  Future<void> _hand(JobContext ctx) async => sync(7).done;

  Job<void> handedNamed() => enqueue<int, void>(_hand);

  Job<void> relay() => other.enqueue<int, void>((JobContext ctx) async {
    await sync(4).value;
  });

  Job<void> core() => Job<void>((JobContext ctx) async {
    await sync(5).value;
  });

  Job<void> nested() => enqueue<int, void>((JobContext ctx) async {
    Job<void>((JobContext c) async {
      await sync(8).value;
    });
    Job<void>((c) async {
      await sync(9).value;
    });
  });
}
''',
    [
      'await [[sync(1)]]',
      'await [[sync(2)]]',
      'await [[sync(3)]]',
      '=> [[sync(6)]]',
      '=> [[sync(7)]]',
    ],
  );

  // A job of the own queue held in a final variable, an early future of it,
  // and jobs waited for together: the rule reports a wait it sees, at the
  // wait, and leaves a job the body may start itself and a wait that an
  // error of another job may end.
  Future<void> test_held_and_together() => assertAt(
    '''
import 'dart:async';
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final job = sync(1);
    await ctx.abandonable(() => job.value);
    final outcome = sync(2).done;
    await outcome;
    await ctx.abandonable(() => Future.wait([sync(3).value]));
    await [sync(4).value, sync(5).value].wait;
    await (sync(6).value, sync(7).done).wait;
    await Future.wait([sync(8).value], eagerError: true);
    final made = _sync(9);
    ctx.start(made);
    await made.value;
    var later = sync(10);
    later = sync(11);
    await later.value;
  });
}

''',
    [
      '=> [[job.value]]',
      'await [[outcome]]',
      'sync(3)',
      'sync(4)',
      'sync(5)',
      'sync(6)',
      'sync(7)',
    ],
  );

  // A wait told eagerError: false through a constant ends only when every
  // future does, as one told the literal; an element `?future` of a list is
  // waited for when it is there. Task 23 of the tracker.
  Future<void> test_together_through_a_constant_and_a_null_aware_element() {
    newFile('$testPackageLibPath/flags.dart', '''
const early = false;
const eager = true;

abstract final class Flags {
  static const early = false;
}
''');
    return assertAt(
      '''
import 'dart:async';
import 'flags.dart' as cfg;
$_syncer
  static const early = false;
  static const eager = true;

  Job<void> run(bool flag) => enqueue<int, void>((ctx) async {
    const local = false;
    await Future.wait([sync(1).value], eagerError: local);
    await Future.wait([sync(2).value], eagerError: early);
    await Future.wait([sync(3).value], eagerError: Syncer.early);
    await Future.wait([sync(4).value], eagerError: cfg.early);
    await Future.wait([sync(5).value], eagerError: cfg.Flags.early);
    await Future.wait([sync(6).value], eagerError: eager);
    await Future.wait([sync(7).value], eagerError: cfg.eager);
    await Future.wait([sync(8).value], eagerError: flag);
    final Future<String>? ninth = sync(9).value;
    await Future.wait([?ninth]);
    final Future<String>? tenth = sync(10).value;
    await Future.wait([if (flag) ?tenth]);
    final Future<String>? eleventh = sync(11).value;
    await Future.wait([for (final _ in [0]) ?eleventh]);
  });
}
''',
      [
        'sync(1)',
        'sync(2)',
        'sync(3)',
        'sync(4)',
        'sync(5)',
        '?[[ninth]]',
        '?[[tenth]]',
        '?[[eleventh]]',
      ],
    );
  }

  // A body written as a method and given by its name: the rule takes it
  // where every place it is given to queues it on this controller, and
  // leaves it where one of them queues it elsewhere.
  Future<void> test_body_given_by_name() => assertAt(
    '''
$_syncer
  late final Syncer other;

  Future<void> _record(SoloContext<int, int> ctx) async {
    await sync(1).value;
  }

  Future<void> _relay(SoloContext<int, int> ctx) async {
    await sync(2).value;
  }

  Future<String> _answer(SoloContext<int, int> ctx) => sync(3).value;

  Job<void> record() => enqueue<int, void>(_record);

  Job<void> relay() => other.enqueue<int, void>(_relay);

  Job<String> answer() => enqueue<int, String>(_answer);
}
''',
    ['await [[sync(1)]]', '=> [[sync(3)]]'],
  );

  // A job queued right in the body, and one a method brings in both
  // branches of a conditional through another such method.
  Future<void> test_direct_and_both_branches() => assertAt(
    '''
$_syncer
  Job<String> choose(bool fast) => fast ? sync(1) : sync(2);

  Job<void> direct(bool fast) => enqueue<int, void>((ctx) async {
    await enqueue<int, int>((child) async => 1).value;
    await choose(fast).value;
  });
}
''',
    [
      'await [[enqueue<int, int>((child) async => 1)]]',
      'await [[choose(fast)]]',
    ],
  );

  // A method torn off another instance runs with that instance for `this`,
  // and is not taken for a body of this queue; neither is a method that
  // gives itself to a child of its own: where a child runs is a question of
  // its parent, which a name does not answer. Task 23 of the tracker, round
  // 4 of its review.
  Future<void> test_tear_off_of_another_instance_and_recursion() => assertAt('''
$_syncer
  int remaining = 2;

  Future<String> _read(SoloContext<int, int> ctx) async => sync(1).value;

  Job<String> readFrom(Syncer other) => enqueue<int, String>(other._read);

  Future<String> _walk(SoloContext<int, int> ctx) async {
    if (remaining-- == 0) return '';
    await ctx.run(ctx.child<String>(_walk));
    return sync(2).value;
  }

  Job<String> walk() => enqueue<int, String>(_walk);
}
''', []);

  // A `wait` of another extension waits as it says, not for every element,
  // and an element of a loop over an empty literal is never there.
  Future<void> test_wait_of_another_extension() => assertAt('''
import 'dart:async';
$_syncer
  Job<void> race() => enqueue<int, void>((ctx) async {
    await [Future.value(''), sync(1).value].first;
    await [Future.value(''), sync(2).value].wait;
    await Future.wait([for (final item in <int>[]) sync(item).value]);
  });
}

extension<T> on List<Future<T>> {
  Future<T> get wait => first;
}
''', []);

  // Futures waited for together through final variables of the body: a
  // group, a list, a record and a group of groups. The rule reports each
  // wait once, at the wait. Task 23 of the tracker.
  Future<void> test_together_through_variables() => assertAt(
    '''
import 'dart:async';
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final both = Future.wait([sync(1).value, sync(2).value]);
    await both;
    final items = [sync(3).value];
    await Future.wait(items);
    final more = [sync(4).value];
    await more.wait;
    final pair = (sync(5).value, sync(6).done);
    await pair.wait;
    final inner = Future.wait([sync(7).value]);
    final outer = Future.wait([inner]);
    await outer;
    await Future.wait([inner, inner, sync(8).value]);
    final mixed = Future.wait([sync(9).value, cancelAll()]);
    await mixed;
  });
}
''',
    [
      'await [[both]]',
      'await [[Future.wait(items)]]',
      'await [[more.wait]]',
      'await [[pair.wait]]',
      'await [[outer]]',
      'await [[Future.wait([inner, inner, sync(8).value])]]',
      'sync(8)',
      'await [[mixed]]',
    ],
  );

  // A body kept in a variable or declared as a local function runs where
  // each place of its name gives it: given to another controller it runs
  // there, and kept in a field it is not known to run anywhere. Given to
  // this controller's queue by a closed name, `mine`, it runs here. Tasks 23
  // and 27 of the tracker, rounds 1 and 4 of the review of 23.
  Future<void> test_body_kept_before_it_is_given() => assertAt(
    '''
import 'dart:async';
$_syncer
  late final Syncer other;

  Job<void> theirs() {
    final body = (SoloContext<int, int> _) async {
      await sync(1).done;
    };
    return other.enqueue<int, void>(body);
  }

  Job<void> theirsNamed() {
    Future<void> body(SoloContext<int, int> ctx) async {
      await sync(2).done;
    }

    return other.enqueue<int, void>(body);
  }

  Job<void> mine() {
    final body = (SoloContext<int, int> _) async {
      await sync(3).done;
    };
    return enqueue<int, void>(body);
  }

  Job<void> relayed() {
    final body = (SoloContext<int, int> _) async {
      await sync(4).done;
    };
    final copy = body;
    return other.enqueue<int, void>(copy);
  }

  late Future<void> Function(SoloContext<int, int>) handler;

  void kept() {
    final body = (SoloContext<int, int> _) async {
      await sync(5).done;
    };
    handler = body;
  }
}
''',
    ['await [[sync(3)]]'],
  );

  // The queued job a wait belongs to is the body given to `enqueue`, with
  // the literals written in it and run right there as its children, by
  // `ctx.child(...)` or `ctx.run(job(...))`, a `late` variable declared there
  // included: it is first read there too. A child under a local name, a local
  // function called with the context and an action given to `join` by its
  // name run in the job as well, by the graph of the file: `named`, `kept`,
  // `called`, `joined`. A `late` variable of the method read only in the body
  // it queues once is first read in the job too, `lateRead`. Any other
  // variable declared outside the body, a body of
  // another controller and a context given from outside keep the rule
  // quiet. Tasks 23 and 27 of the tracker, rounds 2 and 4 of the review of
  // 23.
  Future<void> test_held_in_children_and_local_functions() => assertAt(
    '''
import 'dart:async';
$_syncer
  late final Syncer other;

  Job<void> named() => enqueue<int, void>((ctx) async {
    final f = sync(1).value;

    Future<void> step(SoloContext<int, int> child) async {
      await f;
    }

    await ctx.run(ctx.child<void>(step));
  });

  Job<void> kept() => enqueue<int, void>((ctx) async {
    final f = sync(2).value;
    final step = (SoloContext<int, int> child) async {
      final both = Future.wait([f]);
      await both;
    };
    await ctx.run(ctx.child<void>(step));
  });

  Job<void> made() => enqueue<int, void>((ctx) async {
    final f = sync(3).value;
    await ctx.run(job<int, void>((child) async {
      await f;
    }));
  });

  Job<void> called() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> child) async {
      await sync(4).value;
    }

    await step(ctx);
  });

  Job<void> joined() => enqueue<int, void>((ctx) async {
    final f = sync(5).value;

    Future<void> finish() async {
      final both = Future.wait([f]);
      await both;
    }

    await ctx.join(finish);
  });

  Job<void> lateRead() {
    late final done = sync(6).done;
    return enqueue<int, void>((_) async {
      await done;
    });
  }

  Job<void> lateInBody() => enqueue<int, void>((ctx) async {
    late final lateInBody = sync(8).done;
    await lateInBody;
  });

  Job<void> readFirst() {
    late final done = sync(7).done;
    unawaited(done);
    return enqueue<int, void>((_) async {
      await done;
    });
  }

  Job<void> after() => enqueue<int, void>((ctx) async {
    final f = sync(8).value;
    unawaited(enqueue<int, void>((_) async {
      await f;
    }).done);
  });

  Job<void> theirs() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> child) async {
      await sync(9).value;
    }

    await other.enqueue<int, void>((their) async {
      await step(their);
    }).done;
  });

  Job<void> foreign(SoloContext<int, int> given) =>
      enqueue<int, void>((ctx) async {
        Future<void> step(SoloContext<int, int> child) async {
          await sync(10).value;
        }

        await step(given);
      });
}
''',
    [
      'await [[f]];\n    }\n\n',
      'await [[both]];\n    };',
      'await [[f]];\n    }));',
      'await [[sync(4)]]',
      'await [[both]];\n    }\n',
      'await [[done]]',
      'await [[lateInBody]]',
    ],
  );

  // A wait is the running job's own only where the file shows it: the call
  // is made in the text of the waiting body or of a function every way to
  // it goes through, and a body is in this queue where it is given to a
  // member of solo here or to a child of a body queued here, right there or
  // by a closed name. A body called right where it is written, one given to
  // a method of the user's own, a call made before the job is queued and a
  // body given to another controller keep the rule quiet. A body under a
  // local name called with the context, `stepVar` and `stepAlias`, one
  // assigned in a local function, `prepared`, and an action given by its
  // name, `joinReturns` and `joinGroup`, run in the job by the graph of the
  // file. Tasks 23 and 27 of the tracker, rounds 3 and 4 of the review of
  // 23.
  Future<void> test_origin_proven() => assertAt(
    '''
import 'dart:async';
$_syncer
  late final Syncer other;
  int remaining = 2;

  Job<void> notAwaited() => enqueue<int, void>((ctx) async {
    final alias = ctx;
    Future<void> step(SoloContext<int, int> c) async {
      await sync(20).value;
    }

    unawaited(step(alias));
  });

  Job<void> calledInPlace() => enqueue<int, void>((ctx) async {
    await ((SoloContext<int, int> inner) async {
      await sync(21).value;
    })(ctx);
  });

  Job<void> early() {
    final f1 = sync(1).done;
    return enqueueJob(job<int, void>((_) async {
      await f1;
    }));
  }

  Job<void> earlyKept() {
    final f2 = sync(2).done;
    final made = job<int, void>((_) async {
      await f2;
    });
    return enqueueJob(made);
  }

  Job<void> earlyChild() {
    final f3 = sync(3).done;
    Future<void> child(SoloContext<int, int> c) async {
      await f3;
    }

    return enqueue<int, void>((ctx) async {
      await ctx.run(ctx.child<void>(child));
    });
  }

  Job<void> madeInside() => enqueueJob(job<int, void>((_) async {
    final f4 = sync(4).done;
    await f4;
  }));

  Job<void> lateBeforeStep() {
    late final d5 = sync(5).done;
    Future<void> step(SoloContext<int, int> _) async {
      await d5;
    }

    unawaited(d5);
    return enqueue<int, void>(step);
  }

  Job<void> sendTo(
    Syncer to,
    Future<void> Function(SoloContext<int, int>) body,
  ) => to.enqueue<int, void>(body);

  Job<void> helped() {
    Future<void> step(SoloContext<int, int> _) async {
      await sync(6).done;
    }

    return sendTo(other, step);
  }

  Job<void> mutual() {
    Future<void> a(SoloContext<int, int> ctx) async {
      await sync(7).value;

      Future<void> b(SoloContext<int, int> inner) async {
        if (remaining-- > 0) await inner.run(inner.child<void>(a));
        await sync(8).value;
      }

      await ctx.run(ctx.child<void>(b));
    }

    return other.enqueue<int, void>(a);
  }

  Job<void> stepVar() => enqueue<int, void>((ctx) async {
    final step = (SoloContext<int, int> child) async {
      await sync(9).value;
    };
    await step(ctx);
  });

  Job<void> stepAlias() => enqueue<int, void>((ctx) async {
    Future<void> step(SoloContext<int, int> child) async {
      await sync(10).value;
    }

    final alias = ctx;
    await step(alias);
    await step((ctx));
  });

  Job<void> joinReturns() => enqueue<int, void>((ctx) async {
    Future<String> finish() => sync(11).value;
    await ctx.join(finish);
  });

  Job<void> joinGroup() => enqueue<int, void>((ctx) async {
    Future<List<String>> finish() {
      final group = Future.wait([sync(12).value]);
      return group;
    }

    await ctx.join(finish);
  });

  Job<void> prepared() {
    late final Future<void> Function(SoloContext<int, int>) step;
    void prepare() {
      step = (_) async {
        await sync(13).done;
      };
    }

    prepare();
    return enqueue<int, void>(step);
  }

  Job<void> mixed() {
    Future<void> a(SoloContext<int, int> ctx) async {
      await sync(20).value;

      Future<void> b(SoloContext<int, int> inner) async {
        if (remaining-- > 0) await inner.run(inner.child<void>(a));
        await sync(21).value;
      }

      unawaited(enqueue<int, void>(b).done);
      await ctx.run(ctx.child<void>(b));
    }

    return other.enqueue<int, void>(a);
  }
}
''',
    [
      'await [[f4]]',
      'await [[sync(9)]]',
      'await [[sync(10)]]',
      '=> [[sync(11)]]',
      'return [[group]]',
      'await [[sync(13)]]',
    ],
  );

  // A recursive local function that nothing starts yet, as while it is
  // being written, ends the analysis and keeps the rule quiet. Task 23 of
  // the tracker, round 4 of its review.
  Future<void> test_recursive_function_without_a_start() => assertAt('''
$_syncer
  void prepare(int n) {
    final f = sync(1).done;

    // ignore: unused_element
    Future<void> walk(SoloContext<int, int> ctx) async {
      if (n-- > 0) await walk(ctx);
      await f;
    }
  }
}
''', []);

  // A method of the controller's own named `child` is not `child` of a
  // context, and an extension of a context is not solo either: a body given
  // to them runs wherever they send it. Task 23 of the tracker, round 4 of its
  // review.
  Future<void> test_method_of_the_users_own_named_child() => assertAt('''
$_syncer
  late final Syncer other;

  Job<void> child(Future<void> Function(SoloContext<int, int>) step) =>
      other.enqueue<int, void>(step);

  Job<void> run() => child((_) async {
    await sync(1).done;
  });

  Job<void> later() => enqueue<int, void>((ctx) async {
    ctx.later((_) async {
      await sync(2).done;
    });
  });
}

extension on SoloContext<int, int> {
  void later(Future<void> Function(SoloContext<int, int>) step) {}
}
''', []);

  // A literal child in parentheses is given right there all the same.
  // Task 23 of the tracker, round 4 of its review.
  Future<void> test_child_in_parentheses() => assertAt(
    '''
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final f = sync(1).done;
    await ctx.run(ctx.child<void>(((child) async {
      await f;
    })));
  });
}
''',
    ['await [[f]]'],
  );

  // A method given by its name to `child` of a body queued here runs on this
  // controller, and so does a handler given right there to `each`; given to
  // a child of another controller's job, or by a method that gives itself to
  // its own child, it is not known to. Task 23 of the tracker, round 5 of its
  // review.
  Future<void> test_method_and_handler_of_children() => assertAt(
    '''
$_syncer
  late final Syncer other;

  Future<void> step(SoloContext<int, int> child) async {
    await sync(1).done;
  }

  Job<void> run() => enqueue<int, void>((ctx) async {
    await ctx.run(ctx.child<void>(step));
  });

  Job<void> events(Stream<int> s) => enqueue<int, void>((ctx) async {
    await ctx.each<int>(s, (child, event) async {
      await sync(2).done;
    }).value;
  });

  Future<void> theirs(SoloContext<int, int> child) async {
    await sync(3).done;
  }

  Job<void> relay() => other.enqueue<int, void>((ctx) async {
    await ctx.run(ctx.child<void>(theirs));
  });

  Job<void> heard(Stream<int> s) => other.enqueue<int, void>((ctx) async {
    await ctx.each<int>(s, (child, event) async {
      await sync(4).done;
    }).value;
  });

  Future<void> walk(SoloContext<int, int> child) async {
    await ctx(child);
    await sync(5).done;
  }

  Future<void> ctx(SoloContext<int, int> c) =>
      c.run(c.child<void>(walk));

  Job<void> start() => enqueue<int, void>(walk);
}
''',
    ['await [[sync(1)]]', 'await [[sync(2)]]'],
  );

  // A generic method is given as a reference around its name, with the
  // type argument written or inferred. Task 23 of the tracker, round 6 of
  // its review.
  Future<void> test_generic_method() => assertAt(
    '''
$_syncer
  Future<void> onEvent<T>(SoloContext<int, int> c, T event) async {
    await sync(1).done;
  }

  Job<void> heard(Stream<int> s) => enqueue<int, void>((ctx) async {
    await ctx.each<int>(s, onEvent).value;
  });

  Future<void> onItem<T>(SoloContext<int, int> c, T event) async {
    await sync(2).done;
  }

  Job<void> items(Stream<int> s) => enqueue<int, void>((ctx) async {
    await ctx.each<int>(s, onItem<int>).value;
  });

  Future<T?> load<T>(SoloContext<int, int> c) async {
    await sync(3).done;
    return null;
  }

  Job<void> loads() => enqueue<int, void>((ctx) async {
    await ctx.run(ctx.child<int?>(load<int>));
  });

  Future<void> body<T>(SoloContext<int, int> c) async {
    await sync(4).done;
  }

  Job<void> start() => enqueue<int, void>(body<int>);
}
''',
    [
      'await [[sync(1)]]',
      'await [[sync(2)]]',
      'await [[sync(3)]]',
      'await [[sync(4)]]',
    ],
  );

  // A call held by the parent counts in a child of the parent's job: one
  // `job(...)` of a lane field of this controller makes and `run` starts, or
  // a handler of `each`. Task 23 of the tracker, round 5 of its review.
  Future<void> test_held_in_a_child_of_a_lane_and_a_handler() => assertAt(
    '''
$_feed
  Job<void> stop() => _likes.enqueue<int, void>((ctx) async {
    late final f = close();
    await ctx.run(_reload.job<int, void>((c) async {
      await f;
    }));
  });

  Job<void> heard(Stream<int> s) => _likes.enqueue<int, void>((ctx) async {
    late final g = close();
    await ctx.each<int>(s, (c, event) async {
      await g;
    }).value;
  });
}
''',
    ['await [[f]]', 'await [[g]]'],
  );

  // A local body that gives itself to its own child runs where it is queued:
  // the cycle is reached from outside by `enqueue`, and each of its waits is
  // reported. Tasks 23 and 27 of the tracker, rounds 3 and 4 of the review of
  // 23.
  Future<void> test_self_given_body_followed() async {
    await assertAt(
      '''
$_syncer
  Job<void> walk(int depth) {
    Future<void> walk(SoloContext<int, int> ctx) async {
      if (depth-- > 0) await ctx.run(ctx.child<void>(walk));
${[for (var i = 0; i < 30; i++) '      await sync($i).done;'].join('\n')}
    }

    return enqueue<int, void>(walk);
  }
}
''',
      [for (var i = 0; i < 30; i++) 'await [[sync($i)]]'],
    );
  }

  // Local bodies are followed however they give each other, twice at each
  // level of children included, in parentheses or assigned later: each is
  // read once, and a wait in one given to this controller is reported. Tasks
  // 23 and 27 of the tracker, rounds 2 and 4 of the review of 23.
  Future<void> test_named_bodies_followed() async {
    await assertAt(
      '''
$_syncer
  late final Syncer other;

  Job<void> walk(int depth) {
    Future<void> walk(SoloContext<int, int> ctx) async {
      if (depth-- > 0) await ctx.run(ctx.child<void>(walk));
      await sync(1).done;
    }

    return enqueue<int, void>(walk);
  }

  Job<void> twice() {
    Future<void> f0(SoloContext<int, int> c0) async {
      Future<void> f1(SoloContext<int, int> c1) async {
        Future<void> f2(SoloContext<int, int> c2) async {
          Future<void> f3(SoloContext<int, int> c3) async {
            Future<void> f4(SoloContext<int, int> c4) async {
              Future<void> f5(SoloContext<int, int> c5) async {
                Future<void> f6(SoloContext<int, int> c6) async {
                  Future<void> f7(SoloContext<int, int> c7) async {
                    Future<void> f8(SoloContext<int, int> c8) async {
                      Future<void> f9(SoloContext<int, int> c9) async {
                        Future<void> f10(SoloContext<int, int> c10) async {
                          Future<void> f11(SoloContext<int, int> c11) async {
                            Future<void> f12(SoloContext<int, int> c12) async {
                              await sync(1).value;
                            }

                            await c11.run(c11.child<void>(f12));
                            await c11.run(c11.child<void>(f12));
                          }

                          await c10.run(c10.child<void>(f11));
                          await c10.run(c10.child<void>(f11));
                        }

                        await c9.run(c9.child<void>(f10));
                        await c9.run(c9.child<void>(f10));
                      }

                      await c8.run(c8.child<void>(f9));
                      await c8.run(c8.child<void>(f9));
                    }

                    await c7.run(c7.child<void>(f8));
                    await c7.run(c7.child<void>(f8));
                  }

                  await c6.run(c6.child<void>(f7));
                  await c6.run(c6.child<void>(f7));
                }

                await c5.run(c5.child<void>(f6));
                await c5.run(c5.child<void>(f6));
              }

              await c4.run(c4.child<void>(f5));
              await c4.run(c4.child<void>(f5));
            }

            await c3.run(c3.child<void>(f4));
            await c3.run(c3.child<void>(f4));
          }

          await c2.run(c2.child<void>(f3));
          await c2.run(c2.child<void>(f3));
        }

        await c1.run(c1.child<void>(f2));
        await c1.run(c1.child<void>(f2));
      }

      await c0.run(c0.child<void>(f1));
      await c0.run(c0.child<void>(f1));
    }
    return enqueue<int, void>(f0);
  }

  Job<void> wrapped() {
    final body = ((SoloContext<int, int> _) async {
      await sync(2).done;
    });
    return other.enqueue<int, void>(body);
  }

  Job<void> assigned() {
    final Future<void> Function(SoloContext<int, int>) body;
    body = (SoloContext<int, int> _) async {
      await sync(3).done;
    };
    return other.enqueue<int, void>(body);
  }
}
''',
      ['await [[sync(1)]].done', 'await [[sync(1)]].value'],
    );
  }

  // A chain of methods, each calling the one before in both branches of
  // `?:`: each method is read once. Read anew from each branch, the reads
  // doubled at every level, two seconds at twenty. Task 25 of the tracker,
  // finding 2 of its review.
  Future<void> test_methods_named_in_both_branches() async {
    final before = methodBodiesRead;
    await assertAt(
      '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<int> m0(int x) => enqueue<int, int>((ctx) async => x);
${[for (var i = 1; i <= 20; i++) '  Job<int> m$i(int x) => x < $i ? m${i - 1}(x + 1) : m${i - 1}(x - 1);'].join('\n')}

  Job<void> run(int x) => enqueue<int, void>((ctx) async {
    await m20(x).value;
  });
}
''',
      ['await [[m20(x)]]'],
    );
    expect(methodBodiesRead - before, lessThan(3 * 21));
  }

  // A group named twice at each level is taken apart once per group:
  // taken apart anew each time, the steps would double at every level. Task
  // 23 of the tracker.
  Future<void> test_group_named_again_at_every_level() async {
    await assertAt(
      '''
import 'dart:async';
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final a0 = Future.wait<void>([sync(1).done]);
    final a1 = Future.wait<void>([a0, a0]);
    final a2 = Future.wait<void>([a1, a1]);
    final a3 = Future.wait<void>([a2, a2]);
    final a4 = Future.wait<void>([a3, a3]);
    final a5 = Future.wait<void>([a4, a4]);
    final a6 = Future.wait<void>([a5, a5]);
    final a7 = Future.wait<void>([a6, a6]);
    final a8 = Future.wait<void>([a7, a7]);
    final a9 = Future.wait<void>([a8, a8]);
    final a10 = Future.wait<void>([a9, a9]);
    final a11 = Future.wait<void>([a10, a10]);
    final a12 = Future.wait<void>([a11, a11]);
    await a12;
  });
}
''',
      ['await [[a12]]'],
    );
    expect(awaitOwnQueue.steps, lessThan(3 * 13));
  }

  // A chain of conditions held in final variables, each picking between the
  // two before it, is taken apart once per variable: taken apart anew at each
  // name, the steps would grow by half at every level. Task 39 of the tracker.
  Future<void> test_chain_of_held_conditions() async {
    const depth = 24;
    final code = StringBuffer('''
$_syncer
  Job<void> run(List<bool> flags) => enqueue<int, void>((ctx) async {
    final f0 = sync(1).done;
    final f1 = sync(2).done;
''');
    for (var i = 2; i <= depth; i++) {
      code.writeln('    final f$i = flags[$i] ? f${i - 1} : f${i - 2};');
    }
    code.write('''
    await f$depth;
  });
}
''');
    await assertAt(code.toString(), ['await [[f$depth]]']);
    expect(awaitOwnQueue.steps, lessThan(8 * depth));
  }

  // A group, a list or a record held under a second name is waited for all
  // the same; a list changed through the second name is not taken. Task 23
  // of the tracker.
  Future<void> test_held_under_a_second_name() => assertAt(
    '''
import 'dart:async';
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final a = Future.wait([sync(1).value]);
    final b = a;
    await b;
    final xs = [sync(2).value];
    final ys = xs;
    await ys.wait;
    final r = (sync(3).value, sync(4).done);
    final pair = r;
    await pair.wait;
    final first = [sync(5).value];
    final second = first;
    second.clear();
    await Future.wait(second);
    final third = [sync(6).value];
    third.clear();
    final fourth = third;
    await Future.wait(fourth);
  });
}
''',
    ['await [[b]]', 'await [[ys.wait]]', 'await [[pair.wait]]'],
  );

  // A job the body queues itself and waits for in an action of `join` waits
  // for itself, held in a group or not. Task 23 of the tracker.
  Future<void> test_held_group_waited_in_an_action() => assertAt(
    '''
import 'dart:async';
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final early = sync(1).value;
    await ctx.join(() async {
      final both = Future.wait([early]);
      await both;
    });
  });
}
''',
    ['await [[both]]'],
  );

  // A future of a job queued before the body, held in a variable outside it,
  // ends whether the body names its context or not, and whether a list holds
  // it as `?early`. Task 23 of the tracker.
  Future<void> test_held_outside_the_body() => assertAt('''
import 'dart:async';
$_syncer
  Job<void> run() {
    final done = sync(1).done;
    return enqueue<int, void>((_) async {
      await done;
    });
  }

  Job<void> named() {
    final done = sync(2).done;
    return enqueue<int, void>((ctx) async {
      await done;
    });
  }

  Job<void> together() {
    final Future<String>? early = sync(3).value;
    return enqueue<int, void>((ctx) async {
      await Future.wait([?early]);
      await [?early].wait;
    });
  }
}
''', []);

  // A future started outside the body waits for work queued before the job,
  // a group declared outside the body is not taken apart, and a list read
  // anywhere else, changed or captured, may hold other futures. A wait of
  // another extension is its own. Task 23 of the tracker.
  Future<void> test_together_through_variables_left() => assertAt('''
import 'dart:async';
$_syncer
  late final Syncer other;

  Job<void> run() {
    final early = sync(1).value;
    return enqueue<int, void>((ctx) async {
      final both = Future.wait([early]);
      await both;
      final changed = [sync(2).value];
      changed.clear();
      await Future.wait(changed);
      final captured = [sync(3).value];
      void reset() => captured.clear();
      reset();
      await Future.wait(captured);
      final theirs = Future.wait([other.sync(4).value]);
      await theirs;
      final mine = [sync(5).value];
      await mine.wait;
    });
  }

  Job<void> outside() {
    final group = Future.wait([sync(6).value]);
    return enqueue<int, void>((ctx) async {
      await group;
    });
  }
}

extension<T> on List<Future<T>> {
  Future<T> get wait => first;
}
''', []);

  // A method named `add` that queues here is read by its body.
  Future<void> test_method_named_add() => assertAt(
    '''
import 'package:solo/solo.dart';

class Counter extends Solo<int> {
  Counter() : super(0);

  Job<int> add(int value) => enqueue<int, int>((ctx) async => value);

  Job<void> other() => enqueue<int, void>((ctx) async {
    await add(2).value;
  });
}
''',
    ['await [[add(2)]]'],
  );

  // A body given through `super` is not followed: what it calls on `this` may
  // be overridden, here by a method that queues on another controller.
  Future<void> test_body_given_through_super() => assertAt('''
import 'package:solo/solo.dart';

class Base extends Solo<int> {
  Base() : super(0);

  Job<int> sync() => enqueue<int, int>((ctx) async => 1);

  Future<int> step(SoloContext<int, int> ctx) async => sync().value;
}

class Derived extends Base {
  final other = Base();

  @override
  Job<int> sync() => other.sync();

  Job<int> start() => enqueue<int, int>(super.step);
}
''', []);

  // An inherited body given by its name is not followed either: it runs with
  // `this` of the class that gives it, where what it calls may be overridden,
  // given right there, to a child or through a local function. The class that
  // declares the method and gives it is followed; one it calls with a context
  // it is handed is not, as decision 117 says. Task 50 of the tracker.
  Future<void> test_inherited_body_given_by_its_name() => assertAt(
    '''
import 'package:solo/solo.dart';

class Base extends Solo<int> {
  Base() : super(0);

  Job<int> sync() => enqueue<int, int>((ctx) async => 1);

  Future<int> step(SoloContext<int, int> ctx) async => sync().value;

  Future<int> own(SoloContext<int, int> ctx) async => sync().value;

  Job<int> mine() => enqueue<int, int>(own);

  Future<int> called(SoloContext<int, int> ctx) async => sync().value;

  Job<int> outer() => enqueue<int, int>((ctx) => called(ctx));

  Future<int> lone(SoloContext<int, int> ctx) async => sync().value;
}

class Derived extends Base {
  final other = Base();

  @override
  Job<int> sync() => other.sync();

  Job<int> given() => enqueue<int, int>(step);

  Job<int> alone() => enqueue<int, int>(lone);

  Job<int> child() => enqueue<int, int>((ctx) async {
    return ctx.run(ctx.child<int>(step));
  });

  Job<int> local() {
    Future<int> runStep(SoloContext<int, int> ctx) =>
        ctx.run(ctx.child<int>(step));
    return enqueue<int, int>(runStep);
  }
}
''',
    ['async => [[sync()]].value;\n\n  Job<int> mine'],
  );

  // An async body whose value is a future returns a future of the queue as
  // that value, and nobody waits for it before the queue goes on: given
  // right there, by its name, to a child or through a local function, or in
  // a branch of a condition. A body of a plain value still waits for the
  // future it returns, and so does one whose value a parent may wait for, a
  // child or an action; a `Future<Never>` is a future of any value. Task 51
  // of the tracker.
  Future<void> test_returned_future_as_the_value() => assertAt(
    '''
$_syncer
  Job<Future<String>> literal() => enqueue<int, Future<String>>(
    (ctx) async => sync(1).value,
  );

  Future<Future<String>> step(SoloContext<int, int> ctx) async {
    return sync(2).value;
  }

  Job<Future<String>> given() => enqueue<int, Future<String>>(step);

  Future<Future<String>> kid(SoloContext<int, int> ctx) async =>
      sync(3).value;

  Job<Future<String>> local() {
    Future<Future<String>> runStep(SoloContext<int, int> ctx) =>
        ctx.run(ctx.child<Future<String>>(kid));
    return enqueue<int, Future<String>>(runStep);
  }

  Job<String> plain() => enqueue<int, String>((ctx) async => sync(4).value);

  Job<void> awaitedChild() => enqueue<int, void>((ctx) async {
    final inner = await ctx.run(
      ctx.child<Future<String>>((child) async => sync(5).value),
    );
    await inner;
  });

  Job<void> awaitedAction() => enqueue<int, void>((ctx) async {
    final inner = await ctx.join<Future<String>>(() async => sync(6).value);
    await inner;
  });

  Job<Never> fail() => enqueue<int, Never>((ctx) async => throw Exception());

  Future<Future<String>> failStep(SoloContext<int, int> ctx) async =>
      fail().value;

  Job<Future<String>> failing() => enqueue<int, Future<String>>(failStep);

  Future<Future<String>> choose(SoloContext<int, int> ctx) async =>
      flag ? sync(7).value : other;

  Job<Future<String>> chosen() => enqueue<int, Future<String>>(choose);

  Future<Future<String>> held(SoloContext<int, int> ctx) async =>
      sync(8).value;

  Job<Future<String>> awaitedInside() {
    Future<Future<String>> runHeld(SoloContext<int, int> ctx) async {
      final inner = await ctx.run(ctx.child<Future<String>>(held));
      await inner;
      return other;
    }

    return enqueue<int, Future<String>>(runHeld);
  }

  Future<Future<String>> loose(SoloContext<int, int> ctx) async =>
      sync(9).value;

  Job<Object> asObject() {
    Future<Object> runLoose(SoloContext<int, int> ctx) =>
        ctx.run(ctx.child<Future<String>>(loose));
    return enqueue<int, Object>(runLoose);
  }

  Job<Future<String>> disposed() {
    Future<Future<String>> runIt(SoloContext<int, int> ctx) => ctx.run(
      ctx.child<Future<String>>((c) async => sync(10).value),
      dispose: (f) async {
        await f;
      },
    );
    return enqueue<int, Future<String>>(runIt);
  }

  Job<Future<String>> readAgain() {
    Future<Future<String>> runIt(SoloContext<int, int> ctx) {
      final kid = ctx.child<Future<String>>((c) async => sync(11).value);
      ctx.onDispose(() async {
        await (await kid.value);
      });
      return ctx.run(kid);
    }

    return enqueue<int, Future<String>>(runIt);
  }

  Job<T> load<T>(T x) => enqueue<int, T>((ctx) async => x);

  Job<Future<Object>> send<T extends Object>(T x) {
    Future<Future<Object>> runIt(SoloContext<int, int> ctx) async =>
        load<T>(x).value;
    return enqueue<int, Future<Object>>(runIt);
  }

  Future<Future<String>> twice(SoloContext<int, int> c) async =>
      sync(12).value;

  Job<Future<String>> either() {
    Future<Future<String>> runIt(SoloContext<int, int> ctx) {
      if (flag) return ctx.run(ctx.child<Future<String>>(twice));
      return ctx.run(ctx.child<Future<String>>(twice));
    }

    return enqueue<int, Future<String>>(runIt);
  }

  Job<Future<String>> picked() => enqueue<int, Future<String>>(
    (ctx) => flag
        ? ctx.run(ctx.child<Future<String>>((c) async => sync(14).value))
        : other,
  );

  Job<Future<String>> awaited() => enqueue<int, Future<String>>(
    (ctx) async =>
        await ctx.run(ctx.child<Future<String>>((c) async => sync(15).value)),
  );

  Job<Future<String>> keptName() {
    Future<Future<String>> runIt(SoloContext<int, int> ctx) async =>
        sync(16).value;
    final kept = runIt;
    return enqueue<int, Future<String>>(kept);
  }

  var flag = true;
  late Future<Future<String>> other;
}
''',
    [
      'async => [[sync(4)]]',
      '(child) async => [[sync(5)]]',
      'async => [[sync(6)]]',
      '[[fail()]].value;',
      'async =>\n      [[sync(8)]]',
      'async =>\n      [[sync(9)]]',
      '(c) async => [[sync(10)]]',
      '(c) async => [[sync(11)]]',
      '[[load<T>(x)]].value',
    ],
  );

  // A check of `isClosed` does not quiet the rule: while the queue drains, a
  // job taken before, `close()` and `cancelAll()` still wait for the running
  // job.
  Future<void> test_wait_under_a_check_of_is_closed() => assertAt(
    '''
$_syncer
  Job<void> start() => enqueue<int, void>((ctx) async {
    final taken = sync(1);
    if (isClosed) {
      await taken.done;
      await cancelAll();
      await close(mode: SoloCloseMode.drain);
      await enqueue<int, int>((child) async => 1).done;
    }
    if (isClosed case false) {
      await sync(2).value;
    }
  });
}
''',
    [
      'await [[taken.done]]',
      'await [[cancelAll()]]',
      'await [[close(mode: SoloCloseMode.drain)]]',
      'await [[enqueue<int, int>((child) async => 1)]]',
      'await [[sync(2)]]',
    ],
  );

  Future<void> test_unstarted_job() => assertAt(
    '''
$_syncer
  Job<void> syncTwice(int item) => enqueue<int, void>((ctx) async {
    await this._sync(item).done;
  });
}
''',
    ['await [[this._sync(item)]]'],
  );

  // The message names the call that queues the job the body waits for, or the
  // one that makes it when nothing starts it.
  Future<void> test_name_of_a_made_job() {
    const code =
        '''
$_syncer
  Job<void> queued() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    enqueueJob(kid);
    await kid.done;
  });

  Job<void> unstarted() => enqueue<int, void>((ctx) async {
    await job<int, void>((c) async {}).done;
  });
}
''';
    const unstarted = 'job<int, void>((c) async {})';
    return assertDiagnostics(code, [
      lint(
        code.indexOf('kid.done'),
        'kid.done'.length,
        messageContainsAll: ["'enqueueJob' waits for the running job"],
      ),
      lint(
        code.indexOf(unstarted),
        unstarted.length,
        messageContainsAll: ["'job' waits for the running job"],
      ),
    ]);
  }

  Future<void> test_close_and_cancel_all() => assertAt(
    '''
$_syncer
  Job<void> stop() => enqueue<int, void>((ctx) async {
    await cancelAll();
    await this.close();
  });
}
''',
    ['cancelAll()', 'this.close()'],
  );

  // A member of solo declared again by the user's controller is still that
  // member: Dart has no overloads, and the body it takes runs on this queue.
  // Task 23 of the tracker, round 3 of its review.
  Future<void> test_member_declared_again() => assertAt(
    '''
import 'dart:async';
import 'package:solo/solo.dart';

final class Logged extends Solo<int> {
  Logged() : super(0);

  @override
  SoloJob<T> enqueue<W extends int, T>(
    Future<T> Function(SoloContext<int, W> ctx) body, {
    Object? key,
    bool Function(W state)? canStart,
    bool Function(W state)? keepWhile,
    bool cancellable = true,
    Duration? timeout,
    String Function()? describe,
    Policy policy = Policy.sequential,
    int Function(int state, Object error, StackTrace stackTrace)? ifFailed,
    bool Function(Object error)? isExpectedError,
    int Function(int state, Cancelled cancelled)? ifCancelled,
  }) => super.enqueue<W, T>(body, key: key);

  Job<void> stop() => enqueue<int, void>((ctx) async {
    await close();
  });
}
''',
    ['close()'],
  );

  // `super` calls the same controller as `this`.
  Future<void> test_close_and_cancel_all_through_super() => assertAt(
    '''
$_syncer
  Job<void> stop() => enqueue<int, void>((ctx) async {
    await super.cancelAll();
    await super.close();
  });
}
''',
    ['super.cancelAll()', 'super.close()'],
  );

  Future<void> test_body_queued_through_super() => assertAt(
    '''
$_syncer
  Job<void> stop() => super.enqueue<int, void>((ctx) async {
    await close();
  });
}
''',
    ['await [[close()]]'],
  );

  Future<void> test_actions_the_body_waits_for() => assertAt(
    '''
$_syncer
  Job<void> syncAll(int item) => enqueue<int, void>((ctx) async {
    await ctx.join(() => sync(item).value);
    await ctx.abandonable(() async {
      return recordPath('').done;
    });
    ctx.unattended(() async {
      await sync(item).done;
    });
  });
}
''',
    ['=> [[sync(item)]].value', "return [[recordPath('')]]"],
  );

  Future<void> test_method_with_a_block_body() => assertAt(
    '''
$_syncer
  Job<int> count() {
    return enqueue<int, int>((ctx) async => 1);
  }

  Job<void> countTwice() => enqueue<int, void>((ctx) async {
    await count().value;
  });
}
''',
    ['await [[count()]]'],
  );

  Future<void> test_core_job_starts_at_once() => assertAt('''
$_syncer
  Job<int> tick() => Job((ctx) async => 1);

  Job<void> ticks() => enqueue<int, void>((ctx) async {
    await tick().value;
  });

  Job<void> outside() => Job((ctx) async {
    await sync(1).value;
  });
}
''', []);

  Future<void> test_another_controller() => assertAt('''
$_syncer
  late final Syncer other;

  Job<void> syncOther(int item) => enqueue<int, void>((ctx) async {
    await other.sync(item).value;
    await other.close();
  });
}
''', []);

  Future<void> test_getter() => assertAt('''
$_syncer
  SoloJob<String> get first => _sync(1);

  Job<void> syncFirst() => enqueue<int, void>((ctx) async {
    await first.value;
  });
}
''', []);

  // cancellation.md of solo: close() awaited from the job's cleanup waits
  // the same way.
  Future<void> test_cleanup() => assertAt(
    '''
$_syncer
  Job<void> logout() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() async {
      await close();
    });
  });
}
''',
    ['await [[close()]]'],
  );

  // A wait in a cleanup is told apart: a cleanup takes no child, so the
  // advice there is not ctx.run, which would trade the deadlock for a
  // StateError. A wait in the body keeps the advice. Task 26 of the tracker,
  // finding 10 of its review.
  Future<void> test_cleanup_advice() {
    const code =
        '''
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() async {
      await sync(1).value;
    });
    await ctx.join(() async => 0, dispose: (_) => sync(2).value);
    await sync(3).value;
    ctx.onDispose(flag ? () => sync(4).value : () => sync(5).value);
    ctx.onDispose(() => flag ? sync(6).done : sync(7).done);
  });

  var flag = false;
}
''';
    const advice = {
      'sync(1)': "Don't wait for 'sync' in a cleanup",
      'sync(2)': "Don't wait for 'sync' in a cleanup",
      'sync(3)': "Run the job with 'ctx.run' instead of the queue",
      'sync(4)': "Don't wait for 'sync' in a cleanup",
      'sync(5)': "Don't wait for 'sync' in a cleanup",
      'sync(6)': "Don't wait for 'sync' in a cleanup",
      'sync(7)': "Don't wait for 'sync' in a cleanup",
    };
    return assertDiagnostics(code, [
      for (final MapEntry(key: span, value: text) in advice.entries)
        lint(code.indexOf(span), span.length, correctionContains: text),
    ]);
  }

  // A method runs where a literal written in its place would, and where the
  // reading of the queue puts it when the graph does not know the place: a
  // child started in a callback, each place by the one that knows it. A
  // generator method runs for who listens, and one called with a context it
  // is handed, here in a cleanup, is not followed (decision 117). Tasks 47 and
  // 50 of the tracker.
  Future<void> test_method_read_as_a_literal_in_its_place() {
    const code =
        '''
$_syncer
  Job<void> later() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>(_work);
    await Future.microtask(() => ctx.run(kid));
  });

  Future<void> _work(SoloContext<int, int> c) async {
    final first = sync(1).done;
    final alias = first;
    await alias;
  }

  Job<Stream<int>> listened() {
    Future<Stream<int>> step(SoloContext<int, int> ctx) async => _items(ctx);
    return enqueue<int, Stream<int>>(step);
  }

  Stream<int> _items(SoloContext<int, int> c) async* {
    await sync(2).done;
    yield 1;
  }

  Job<void> tidy() {
    Future<void> step(SoloContext<int, int> ctx) async {
      ctx.onDispose(() => _finish(ctx));
    }

    return enqueue<int, void>(step);
  }

  Future<void> _finish(SoloContext<int, int> c) async {
    await sync(3).done;
  }

  Job<void> deferred() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>(_both);
    await Future.microtask(() => ctx.run(kid));
  });

  Job<void> direct() {
    Future<void> step(SoloContext<int, int> ctx) async {
      await ctx.run(ctx.child<void>(_both));
    }

    return enqueue<int, void>(step);
  }

  Future<void> _both(SoloContext<int, int> c) async {
    await sync(4).done;
  }
}
''';
    return assertDiagnostics(code, [
      lint(
        code.indexOf('await alias') + 'await '.length,
        'alias'.length,
        correctionContains: "Run the job with 'ctx.run'",
      ),
      lint(
        code.indexOf('sync(4)'),
        'sync(4)'.length,
        correctionContains: "Run the job with 'ctx.run'",
      ),
    ]);
  }

  // An action and a cleanup in parentheses wait all the same: positional and
  // named, one level of parentheses or more. Task 29 of the tracker.
  Future<void> test_parenthesized_action_and_cleanup() => assertAt(
    '''
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    await ctx.join((() async {
      await sync(1).value;
    }));
    await ctx.join(((() => sync(2).value)));
    ctx.onDispose((() async {
      await sync(3).value;
    }));
    await ctx.join(
      () async => 0,
      dispose: ((_) async {
        await sync(4).value;
      }),
    );
    ctx.onDiscard(((() async {
      await sync(5).value;
    })));
    await ctx.join(
      () async => 0,
      discard: (((_) async {
        await sync(6).value;
      })),
    );
  });
}
''',
    [
      'await [[sync(1)]]',
      '((() => [[sync(2)]]',
      'await [[sync(3)]]',
      'await [[sync(4)]]',
      'await [[sync(5)]]',
      'await [[sync(6)]]',
    ],
  );

  // A function in parentheses that is neither an action of a waiting call
  // nor a cleanup runs on its own, as it does without them. Task 29 of the
  // tracker.
  Future<void> test_parenthesized_unattended() => assertAt('''
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    ctx.unattended(() async {
      await sync(1).value;
    });
    ctx.unattended((() async {
      await sync(2).value;
    }));
    ctx.unattended(((() async {
      await sync(3).value;
    })));
  });
}
''', []);

  // A cleanup that hands back a future of the own queue instead of awaiting
  // it waits for it all the same: the job waits for its cleanup. A function
  // given to `unattended` runs on its own, and a body on another controller
  // waits for nobody behind it. Task 26 of the tracker.
  Future<void> test_cleanup_returns_the_future() => assertAt(
    '''
$_syncer
  Job<void> run() => enqueue<int, void>((ctx) async {
    final early = sync(1).value;
    ctx.onDispose(() => early);
    ctx.onDispose(() => close());
    ctx.onDiscard(() {
      return sync(2).value;
    });
    await ctx.join(() async => 0, dispose: (_) => sync(3).value);
    ctx.onDispose((() => sync(4).value));
    ctx.unattended(() => sync(5).value);
  });

  late final Syncer other;

  Job<void> theirs() => other.enqueue<int, void>((ctx) async {
    ctx.onDispose(() => sync(6).value);
  });
}
''',
    [
      'onDispose(() => [[early]])',
      'onDispose(() => [[close()]])',
      'return [[sync(2)]]',
      'dispose: (_) => [[sync(3)]]',
      '((() => [[sync(4)]]',
    ],
  );

  Future<void> test_body_returns_the_job() => assertAt(
    '''
$_syncer
  Job<String> again(int item) =>
      enqueue<int, String>((ctx) => sync(item).value);
}
''',
    ['(ctx) => [[sync(item)]]'],
  );

  // A method of this controller that hands on a job of another controller
  // is not a wait for this queue: every value the method returns has to be
  // a job of this controller.
  Future<void> test_job_not_queued_here() => assertAt('''
import 'package:solo/solo.dart';

final class Storage extends Solo<int> {
  Storage() : super(0);

  SoloJob<void> save() => enqueue<int, void>((ctx) async {});
}

final class Syncer extends Solo<int> {
  Syncer(this._storage) : super(0);

  final Storage _storage;

  Job<void> saveThere() => _storage.save();

  SoloJob<void> saveTyped() => _storage.save();


  SoloJob<void> either(bool here) =>
      here ? enqueue<int, void>((ctx) async {}) : _storage.save();

  Job<void> run() => enqueue<int, void>((ctx) async {
    await ctx.abandonable(() => saveThere().value);
    await ctx.abandonable(() => saveTyped().value);
    await ctx.abandonable(() => either(true).value);
  });
}
''', []);

  // An accumulator this controller makes queues its jobs here.
  Future<void> test_accumulator_of_this_controller() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Syncer extends Solo<int> {
  Syncer() : super(0);

  late final SoloAccumulator<int, void> _batch =
      collect<int, int, void>((ctx, events) async {});

  Job<void> push(int event) => _batch.add(event);

  Job<void> run() => enqueue<int, void>((ctx) async {
    await push(1).value;
  });
}
''',
    ['await [[push(1)]]'],
  );

  Future<void> test_body_queued_on_another_controller() => assertAt('''
$_syncer
  late final Syncer other;

  Job<void> relay(int item) => other.enqueue<int, void>((ctx) async {
    await sync(item).value;
  });
}
''', []);

  Future<void> test_mixin_on_solo() => assertAt(
    '''
import 'package:solo/solo.dart';

mixin Steps on Solo<int> {
  Job<String> sync(int item) =>
      enqueueJob(job<int, String>((ctx) async => 'x'));

  Job<void> twice(int item) => enqueue<int, void>((ctx) async {
    await sync(item).value;
  });
}
''',
    ['await [[sync(item)]]'],
  );

  Future<void> test_lane() => _assertLane(
    '''
$_feed
  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    '_likes.enqueue<int, void>((ctx) async {})',
    'enqueue',
  );

  // A child its parent queues by `enqueueJob` runs as a job of its own,
  // after what the parent queued before it, which is not its own: only a
  // child the parent runs itself waits for that. Task 28 of the tracker.
  Future<void> test_child_queued_by_its_parent() => assertAt(
    '''
$_syncer
  Job<void> queued() => enqueue<int, void>((ctx) async {
    final syncing = sync(1);
    final kid = ctx.child<void>((c) async {
      await syncing.done;
    });
    enqueueJob(kid);
  });

  Job<void> queuedFresh() => enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await sync(2).done;
    });
    enqueueJob(kid);
  });

  Job<void> run() => enqueue<int, void>((ctx) async {
    final syncing = sync(3);
    final kid = ctx.child<void>((c) async {
      await syncing.done;
    });
    await ctx.run(kid);
  });
}
''',
    ['await [[sync(2)]]', 'await [[syncing.done]]'],
  );

  // A child queued by `enqueueJob` of a lane field runs in that lane.
  Future<void> test_child_queued_in_a_lane() => _assertLane(
    '''
$_feed
  Job<void> likedLater() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await like().done;
    });
    _likes.enqueueJob(kid);
  });

  Job<void> reloadedLater() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {
      await reload().done;
    });
    _likes.enqueueJob(kid);
    _reload.enqueueJob(ctx.child<void>((c) async {
      await like().done;
    }));
  });
}
''',
    'like()',
    'like',
  );

  // A child the body queues itself waits behind the body, in its own lane
  // only. Task 44 of the tracker.
  Future<void> test_child_queued_in_the_own_lane_and_awaited() => _assertLane(
    '''
$_feed
  Job<void> liked() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    _likes.enqueueJob(kid);
    await kid.done;
  });

  Job<void> reloaded() => _likes.enqueue<int, void>((ctx) async {
    final next = _reload.job<int, void>((c) async {});
    _reload.enqueueJob(next);
    await next.done;
  });
}
''',
    'kid.done',
    'enqueueJob',
  );

  Future<void> test_child_queued_in_the_own_pool_and_awaited() => _assertPool(
    '''
$_pools
  Job<void> liked() => _likes.enqueue<int, void>((ctx) async {
    final kid = ctx.child<void>((c) async {});
    _likes.enqueueJob(kid);
    await kid.done;
  });
}
''',
    'kid.done',
    'enqueueJob',
  );

  // A body that does not name its context waits for its own queue and its
  // own lane all the same. Task 23 of the tracker.
  Future<void> test_body_without_a_name_for_its_context() => assertAt(
    '''
$_syncer
  Job<void> run() => enqueue<int, void>((_) async {
    await sync(1).value;
  });

  Future<void> _record(SoloContext<int, int> _) async {
    await sync(2).value;
  }

  Job<void> record() => enqueue<int, void>(_record);

  Job<String> answer() => enqueue<int, String>((_) async => sync(3).value);
}
''',
    ['await [[sync(1)]]', 'await [[sync(2)]]', '=> [[sync(3)]]'],
  );

  Future<void> test_lane_body_without_a_name_for_its_context() => _assertLane(
    '''
$_feed
  Job<void> likeTwice() => _likes.enqueue<int, void>((_) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    '_likes.enqueue<int, void>((ctx) async {})',
    'enqueue',
  );

  Future<void> test_another_lane() => assertAt('''
$_feed
  Job<void> reloadAndLike() => _reload.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
    await like().value;
  });
}
''', []);

  // The lane of a method is read in its body, the declared SoloJob too.
  Future<void> test_method_of_the_lane() => _assertLane(
    '''
$_feed
  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await this.like().value;
    await reload().done;
  });
}
''',
    'this.like()',
    'like',
  );

  Future<void> test_job_from_a_parameter() => assertAt('''
$_feed
  Job<void> after(SoloJob<void> job) => _likes.enqueue<int, void>((ctx) async {
    await job.done;
  });
}
''', []);

  // A child runs in the lane of its parent and a handler in the lane of the
  // accumulator.
  Future<void> test_child_and_handler() => assertAt(
    '''
$_feed
  late final _batch = _likes.collect<int, int, void>((ctx, events) async {
    await like().done;
  });

  Job<void> nested() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(ctx.child((child) async {
      await like().done;
    }));
  });
}
''',
    [
      '  await [[like()]].done;\n  });\n\n  Job<void> nested',
      '[[like()]].done;\n    }));',
    ],
  );

  // A child runs where its parent runs: a child of a job of this controller
  // waits for its close, a child of a job of another controller does not.
  Future<void> test_child_of_this_and_of_another_controller() => assertAt(
    '''
$_feed
  late final Desk desk;

  Job<void> stop() => _likes.enqueue<int, void>((ctx) async {
    await ctx.run(ctx.child((child) async {
      await close();
    }));
  });

  Job<void> relay() => desk.hand((outer) async {
    await outer.run(outer.child((child) async {
      await close();
    }));
  });
}

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> hand(Future<void> Function(SoloContext<int, int> ctx) body) =>
      enqueue(body);
}
''',
    ['await [[close()]]'],
  );

  Future<void> test_body_queued_in_a_lane_of_another_controller() =>
      assertAt('''
$_feed
  late final Feed other;

  Job<void> relay() => other._likes.enqueue<int, void>((ctx) async {
    await like().done;
  });
}
''', []);

  // A getter is no lane field: which lane it gives is not seen.
  Future<void> test_lane_from_a_getter() => assertAt('''
$_feed
  SoloLane<int> get current => _likes;

  Job<void> likeTwice() => current.enqueue<int, void>((ctx) async {
    await current.enqueue<int, void>((ctx) async {}).done;
    await like().done;
  });

  Job<void> likeAgain() => _likes.enqueue<int, void>((ctx) async {
    await current.enqueue<int, void>((ctx) async {}).done;
  });
}
''', []);

  // A lane assigned through this is declared all the same.
  Future<void> test_lane_assigned_through_this() => _assertLane(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    this._likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    '_likes.enqueue<int, void>((ctx) async {})',
    'enqueue',
  );

  // A lane declared in the body of a primary constructor is declared all
  // the same.
  Future<void> test_lane_declared_in_a_primary_constructor() => _assertLane(
    '''
// @dart=3.13
import 'package:solo/solo.dart';

final class Feed(int seed) extends SoloLanes<int> {
  this : super(seed) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    '_likes.enqueue<int, void>((ctx) async {})',
    'enqueue',
  );

  // A lane the controller takes rather than declares by lane(...) may be
  // another controller's: its body is not seen as queued here.
  Future<void> test_injected_lane() => assertAt('''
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
''', []);

  // Only a constructor body declares a lane: a late initializer and a
  // method throw when they call lane(...), so the lane is not seen.
  Future<void> test_lane_declared_outside_the_constructor_body() => assertAt('''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0);

  late final SoloLane<int> _reload = lane('reload');
  late final SoloLane<int> _likes;

  void declare() {
    _likes = lane('likes');
  }

  Job<void> reloadTwice() => _reload.enqueue<int, void>((ctx) async {
    await _reload.enqueue<int, void>((ctx) async {}).done;
  });

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''', []);

  Future<void> test_injected_lane_of_a_solo() => assertAt('''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> {
  Desk(this.foreign) : super(0);

  final SoloLane<int> foreign;

  Job<void> record() => foreign.enqueue<int, void>((ctx) async {
    await close();
  });
}
''', []);

  Future<void> test_close_of_lanes() => assertAt(
    '''
$_feed
  Job<void> stop() => _likes.enqueue<int, void>((ctx) async {
    await cancelAll();
    await this.close();
  });
}
''',
    ['cancelAll()', 'this.close()'],
  );

  Future<void> test_close_of_lanes_through_super() => assertAt(
    '''
$_feed
  Job<void> stop() => _likes.enqueue<int, void>((ctx) async {
    await super.cancelAll();
    await super.close();
  });
}
''',
    ['super.cancelAll()', 'super.close()'],
  );

  Future<void> test_close_of_a_solo_stream() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Desk extends Solo<int> with SoloStream<int> {
  Desk() : super(0);

  Job<void> logout() => enqueue<int, void>((ctx) async {
    await close();
  });
}
''',
    ['await [[close()]]'],
  );

  Future<void> test_close_of_lanes_with_a_stream() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> with SoloStream<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  Job<void> logout() => _likes.enqueue<int, void>((ctx) async {
    await close();
  });
}
''',
    ['await [[close()]]'],
  );

  // A job of the same pool waits for a free place or for its key, and with
  // every place taken by such waits it never starts: the wait is reported
  // whatever the key, with the message of a pool.
  Future<void> test_await_own_pool() => _assertPool(
    '''
$_pools
  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    '_likes.enqueue<int, void>((ctx) async {})',
    'enqueue',
  );

  // The pool of a method is read in its body, as the lane of one is.
  Future<void> test_method_of_the_pool() => _assertPool(
    '''
$_pools
  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await like().value;
    await save().done;
  });
}
''',
    'like()',
    'like',
  );

  // A job of another pool or of a lane runs on its own pump.
  Future<void> test_await_other_pool() => assertAt('''
$_pools
  Job<void> likeAndSave() => _likes.enqueue<int, void>((ctx) async {
    await save().done;
    await _saves.enqueue<int, void>((ctx) async {}).done;
    await reload().done;
  });

  Job<void> reloadAndLike() => _reload.enqueue<int, void>((ctx) async {
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''', []);

  // A field typed SoloQueueOwner holds what declared it: the message follows
  // the declaration, pool(...) or lane(...), not the type.
  Future<void> test_queue_owner_fields() {
    const code = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = pool('likes', concurrency: 4);
    _reload = lane('reload');
  }

  late final SoloQueueOwner<int> _likes;
  late final SoloQueueOwner<int> _reload;

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });

  Job<void> reloadTwice() => _reload.enqueue<int, void>((ctx) async {
    await _reload.enqueue<int, void>((ctx) async {}).done;
  });
}
''';
    const pool = '_likes.enqueue<int, void>((ctx) async {})';
    const lane = '_reload.enqueue<int, void>((ctx) async {})';
    return assertDiagnostics(code, [
      lint(
        code.indexOf('await $pool') + 'await '.length,
        pool.length,
        messageContainsAll: ["'enqueue' waits for a job of the pool '_likes'"],
      ),
      lint(
        code.indexOf('await $lane') + 'await '.length,
        lane.length,
        messageContainsAll: ["the running job of the lane '_reload'"],
      ),
    ]);
  }

  // close and cancelAll wait for every lane and pool: from a body of a pool
  // they are reported as from a body of a lane.
  Future<void> test_close_of_lanes_from_a_pool() => assertAt(
    '''
$_pools
  Job<void> stop() => _likes.enqueue<int, void>((ctx) async {
    await cancelAll();
    await this.close();
  });
}
''',
    ['cancelAll()', 'this.close()'],
  );

  /// Asserts one diagnostic at [span], the first one awaited in [code],
  /// that names [member] and the pool `_likes`.
  Future<void> _assertPool(String code, String span, String member) =>
      assertDiagnostics(code, [
        lint(
          code.indexOf('await $span') + 'await '.length,
          span.length,
          messageContainsAll: [
            "'$member' waits for a job of the pool '_likes' this job runs in",
          ],
        ),
      ]);

  /// Asserts one diagnostic at [span], the first one awaited in [code],
  /// that names [member] and the lane `_likes`.
  Future<void> _assertLane(String code, String span, String member) =>
      assertDiagnostics(code, [
        lint(
          code.indexOf('await $span') + 'await '.length,
          span.length,
          messageContainsAll: ["'$member' waits", "the lane '_likes'"],
        ),
      ]);
}

/// A controller of two lanes, to be completed: `reload` queues in `_reload`
/// and `like` in `_likes`.
const _feed = '''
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
''';

/// A controller of a lane and two pools, to be completed: `reload` queues in
/// the lane `_reload`, `like` in the pool `_likes` and `save` in the pool
/// `_saves`.
const _pools = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = pool('likes', concurrency: 4);
    _saves = pool('saves', concurrency: 2);
  }

  late final SoloLane<int> _reload;
  late final SoloPool<int> _likes;
  late final SoloPool<int> _saves;

  Job<void> reload() => _reload.enqueue<int, void>((ctx) async {});

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  SoloJob<void> save() => _saves.enqueue<int, void>((ctx) async {});
''';
