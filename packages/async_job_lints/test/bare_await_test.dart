// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';
import 'package:async_job_lints/plugin_api.dart';
import 'package:async_job_lints/src/rules/bare_await.dart';
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/fake_on_top.dart';
import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(BareAwaitTest);
    defineReflectiveTests(BareAwaitOnTopTest);
    defineReflectiveTests(BareAwaitAskedTest);
    defineReflectiveTests(BareAwaitByTypeTest);
  });
}

/// The calls a body waits for, plain or through its context.
const _api = '''
import 'dart:async';

import 'package:async_job/async_job.dart';

Future<int> commit() async => 1;

Future<void> reset() async {}

Stream<int> ticks() => Stream.value(1);

final class DeviceError implements Exception {}

final class Database {
  static Future<Database> open() async => Database();

  Future<void> close() async {}
}
''';

@reflectiveTest
class BareAwaitTest extends RuleTest {
  final bareAwait = BareAwait();

  @override
  AbstractAnalysisRule get underTest => bareAwait;

  Future<void> test_plain() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await commit();
});
''',
    ['[[await]] commit()'],
  );

  // The context in parentheses is the context. Task 45 of the tracker.
  Future<void> test_context_in_parentheses() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final kid = (ctx).child<void>((c) async {});
  await (ctx).run(kid);
  await ((ctx)).join(commit);
  await through((ctx));
  await named(context: (ctx));
  await reset();
});

Future<void> through(JobContext context) => context.join(commit);

Future<void> named({required JobContext context}) => context.join(commit);
''',
    ['[[await]] reset()'],
  );

  Future<void> test_expression_body() => assertAt(
    '''
$_api
final job = Job<int>((ctx) async => await commit());
''',
    ['[[await]] commit()'],
  );

  Future<void> test_solo_body() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await commit();
  });
}
''',
    ['[[await]] commit()'],
  );

  Future<void> test_top_level_function() => assertAt(
    '''
$_api
Future<void> body(JobContext ctx) async {
  await commit();
}
''',
    ['[[await]] commit()'],
  );

  // A method whose first parameter is the context is a body too, as a
  // function declared at the top level is: an instance method, a static one
  // and one of an extension. A context that is not first makes no body.
  Future<void> test_method_body() => assertAt(
    '''
$_api
final class Screen {
  Future<void> suggest(JobContext ctx, String text) async {
    await commit();
  }

  static Future<void> save(JobContext ctx) async {
    await commit();
  }

  Future<void> later(String text, JobContext ctx) async {
    await commit();
  }

  // A job body is always handed a context; a method that may get none is
  // the machinery around bodies.
  Future<void> execute(JobContext? ctx) async {
    await commit();
  }

  Future<void> write(JobContext ctx) async {
    await ctx.join(commit);
  }

  Job<void> run() => Job<void>((ctx) => suggest(ctx, 'a'));
}

extension on Database {
  Future<void> backup(JobContext ctx) async {
    await close();
  }
}
''',
    ['[[await]] commit();', '[[await]] commit();', '[[await]] close();'],
  );

  // A method every reference of which goes to a job made with
  // `cancellable: false` is left alone, as such a function is.
  Future<void> test_method_body_refused_cancellation() => assertAt('''
$_api
final class Backup {
  Future<void> _copy(JobContext ctx) async {
    await commit();
  }

  Job<void> run() => Job<void>(_copy, cancellable: false);
}
''', []);

  Future<void> test_delay() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await Future<void>.delayed(const Duration(seconds: 1));
});
''',
    ['[[await]] Future'],
  );

  Future<void> test_dynamic() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final dynamic pending = commit();
  await pending;
});
''',
    ['[[await]] pending'],
  );

  Future<void> test_await_for() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await for (final tick in ticks()) {
    print(tick);
  }
});
''',
    ['[[await]] for'],
  );

  Future<void> test_await_for_element() => assertAt(
    '''
$_api
final job = Job<List<int>>((ctx) async => [await for (final t in ticks()) t]);
''',
    ['[[await]] for'],
  );

  Future<void> test_conditional_with_a_plain_branch() => assertAt(
    '''
$_api
Job<int> load(bool fresh) => Job<int>((ctx) async {
  return await (fresh ? ctx.join(commit) : commit());
});
''',
    ['[[await]] (fresh'],
  );

  Future<void> test_future_wait_with_a_plain_part() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await Future.wait([ctx.join(commit), commit()]);
});
''',
    ['[[await]] Future'],
  );

  Future<void> test_variable_not_final() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  var pending = ctx.join(commit);
  pending = commit();
  await pending;
});
''',
    ['[[await]] pending'],
  );

  Future<void> test_release_of_another_value() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final kept = await ctx.join(Database.open);
  final other = await ctx.join(Database.open);
  ctx.disown(kept);
  await other.close();
});
''',
    ['[[await]] other'],
  );

  Future<void> test_release_before_disown() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final database = await ctx.join(Database.open);
  await database.close();
  ctx.disown(database);
});
''',
    ['[[await]] database'],
  );

  Future<void> test_context_members() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await ctx.join(commit);
  await ctx.abandonable(commit);
  await ctx.uncancellable(commit);
  await ctx.pause(const Duration(seconds: 1));
  await ctx.run(Job.deferred<int>((c) => c.join(commit)));
  await ctx.runAll([Job.deferred<int>((c) => c.join(commit))]);
});
''', []);

  Future<void> test_children() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  final counting = ctx.each(ticks(), (c, tick) => c.join(commit));
  await ctx.pause();
  await counting.cancel();
  await counting.done;
  await ctx.each(ticks(), (c, tick) => c.join(commit)).value;
  final rows = ctx.child((c) => c.join(commit));
  ctx.start(rows);
  await rows.value;
});

class Host {
  late final ChildJob<int> rows;

  Job<void> work() => Job<void>((ctx) async {
    rows = ctx.child((c) => c.join(commit));
    ctx.start(rows);
    await rows.value;
  });
}
''', []);

  // The value of a started child taken early and held with `..ignore()`, as
  // the advice of outcome_after_await writes it, is the child's all the
  // same. Task 33 of the tracker.
  Future<void> test_child_value_held_with_ignore() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  final rows = ctx.child((c) => c.join(commit));
  ctx.start(rows);
  final value = rows.value..ignore();
  await ctx.join(commit);
  await value;
  final counting = ctx.each(ticks(), (c, tick) => c.join(commit));
  final count = counting.value..ignore();
  await ctx.join(commit);
  await count;
});
''', []);

  Future<void> test_child_replaced_after_start() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  var rows = ctx.child((child) => child.join(commit));
  ctx.start(rows);
  rows = ctx.child((child) => child.join(commit));
  await rows.value;
});

Future<void> body(JobContext ctx, [ChildJob<int>? rows]) async {
  rows = ctx.child((child) => child.join(commit));
  ctx.start(rows);
  rows = ctx.child((child) => child.join(commit));
  await rows.value;
}

final second = Job<void>(body);

class Host {
  late ChildJob<int> rows;

  Job<void> work() => Job<void>((ctx) async {
    rows = ctx.child((child) => child.join(commit));
    ctx.start(rows);
    rows = ctx.child((child) => child.join(commit));
    await rows.value;
  });
}

ChildJob<int> get fresh => throw 0;

final third = Job<void>((ctx) async {
  ctx.start(fresh);
  await fresh.value;
});
''',
    [
      '[[await]] rows.value',
      '[[await]] rows.value',
      '[[await]] rows.value',
      '[[await]] fresh.value',
    ],
  );

  Future<void> test_unstarted_child() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final rows = ctx.child((c) => c.join(commit));
  await rows.value;
});
''',
    ['[[await]] rows'],
  );

  Future<void> test_together() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await Future.wait([ctx.join(commit), ctx.abandonable(commit)]);
  await [ctx.join(commit), ctx.join(commit)].wait;
  await (ctx.join(commit), ctx.abandonable(reset)).wait;
});
''', []);

  // A loop over an empty literal brings no future to the list.
  Future<void> test_loop_over_an_empty_literal() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await Future.wait([
    ctx.join(commit),
    for (final item in <int>[]) Future<void>.value(),
  ]);
});
''', []);
  Future<void> test_conditional_and_final_local() => assertAt('''
$_api
Job<int> load(bool fresh) => Job<int>((ctx) async {
  final pending = fresh ? ctx.join(commit) : ctx.abandonable(commit);
  return await pending;
});
''', []);

  Future<void> test_hands_over_the_context() => assertAt('''
$_api
Future<int> inIsolate(JobContext ctx, int Function() work) =>
    ctx.join(() async => work());

Future<int> named({required JobContext ctx}) => ctx.join(commit);

final job = Job<int>((ctx) async {
  await named(ctx: ctx);
  return await inIsolate(ctx, () => 1);
});
''', []);

  Future<void> test_release_after_disown() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  final database = await ctx.join(
    Database.open,
    dispose: (database) => database.close(),
  );
  ctx.disown(database);
  await database.close();
});
''', []);

  Future<void> test_not_a_future() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await null;
  await 42;
});
''', []);

  Future<void> test_catch_and_finally() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  try {
    await ctx.join(commit);
  } on Object {
    ctx.check();
    await reset();
    rethrow;
  } finally {
    await reset();
  }
});
''', []);

  Future<void> test_nested_functions() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await ctx.join(() async {
    final receipt = await commit();
    print(receipt);
  });
  await ctx.uncancellable(() async {
    await commit();
    await reset();
  });
  ctx.onDispose(() async {
    await reset();
  });
  ctx.unattended(() async {
    await reset();
  });
});
''', []);

  // Futures waited for through the context, a group named twice at each
  // level: each of the 21 variables is followed once in a pass of the
  // analysis. Followed anew at each reading, the walk doubled at every level
  // and took a minute here, past the time a test gets; a memory that keeps
  // only some of them doubles past it. Deeper, a broken walk would outlive
  // the timeout: the analysis does not stop for it. Task 25 of the tracker.
  Future<void> test_groups_through_the_context_named_again() async {
    await assertAt('''
$_api
final job = Job<void>((ctx) async {
  final a0 = ctx.join(commit);
${[for (var i = 1; i <= 20; i++) '  final a$i = Future.wait([a${i - 1}, a${i - 1}]);'].join('\n')}
  await a20;
});
''', []);
    expect(bareAwait.steps, lessThan(3 * 21));
  }

  Future<void> test_not_cancellable() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await commit();
}, cancellable: false);
''', []);

  Future<void> test_hands_over_to_an_object() => assertAt(
    '''
$_api
Future<void> track(Object anything) async {}

final job = Job<void>((ctx) async {
  await track(ctx);
});
''',
    ['[[await]] track'],
  );

  Future<void> test_release_later_than_disown() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final database = await ctx.join(Database.open);
  ctx.disown(database);
  print(database);
  await database.close();
});
''',
    ['[[await]] database'],
  );

  Future<void> test_release_after_disown_in_a_condition() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  final database = await ctx.join(Database.open);
  if (ctx.disown(database)) await database.close();
  if (ctx.disown(database)) {
    await database.close();
  }
});
''', []);

  Future<void> test_release_after_disown_in_a_cascade() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  final database = await ctx.join(Database.open);
  ctx
    ..check()
    ..disown(database);
  await database.close();
});
''', []);

  Future<void> test_retry_delay_in_a_catch() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  for (var attempt = 1; ; attempt++) {
    try {
      await ctx.abandonable(commit);
      return;
    } on DeviceError {
      if (attempt == 3) rethrow;
      await Future<void>.delayed(Duration(seconds: attempt));
    }
  }
});
''',
    ['[[await]] Future'],
  );

  Future<void> test_broad_catch_that_goes_on() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  try {
    await ctx.join(commit);
  } on Object {
    await reset();
  }
  await for (final tick in ticks()) {
    print(tick);
  }
});
''',
    ['[[await]] reset', '[[await]] for'],
  );

  Future<void> test_await_for_in_a_catch() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  try {
    await ctx.join(commit);
  } on DeviceError {
    await for (final tick in ticks()) {
      print(tick);
    }
  }
});
''',
    ['[[await]] for'],
  );

  Future<void> test_catch_that_handles_a_cancellation() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  try {
    await ctx.join(commit);
  } on Cancelled {
    await reset();
    return;
  } on Object {
    ctx.check();
    await reset();
    rethrow;
  }
  try {
    await ctx.join(commit);
  } catch (_) {
    for (var i = 0; i < 2; i++) {
      if (i == 1) break;
      await reset();
    }
    rethrow;
  }
  try {
    await ctx.join(commit);
  } on Exception {
    void skip() {
      return;
    }

    skip();
    await reset();
    rethrow;
  }
  try {
    await ctx.join(commit);
  } on Outcome<Object?> {
    await reset();
    rethrow;
  }
});
''', []);

  // A check hears a cancellation that has come, not one that comes during
  // the wait after it; a narrow catch does not take a cancellation, so its
  // release waits as the body does.
  Future<void> test_catch_that_lets_a_cancellation_wait() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  for (var attempt = 1; ; attempt++) {
    try {
      await ctx.abandonable(commit);
      return;
    } on DeviceError {
      await reset();
      rethrow;
    } on Exception {
      if (ctx.job.isCancelled) rethrow;
      await reset();
    } on Object {
      ctx.check();
      if (attempt == 3) rethrow;
      await Future<void>.delayed(Duration(seconds: attempt));
    }
  }
});
''',
    ['[[await]] reset', '[[await]] reset', '[[await]] Future'],
  );

  // A catch that ends in `rethrow;` but goes on before it, by `continue` or
  // `return`, waits on the way there, not on the way out.
  Future<void> test_catch_that_goes_on_before_rethrow() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  for (var attempt = 1; ; attempt++) {
    try {
      await ctx.abandonable(commit);
      return;
    } on Object {
      ctx.check();
      if (attempt < 3) {
        await Future<void>.delayed(Duration(seconds: attempt));
        continue;
      }
      rethrow;
    }
  }
});

final fallback = Job<int>((ctx) async {
  try {
    return await ctx.join(commit);
  } on Exception {
    if (!ctx.job.isCancelled) {
      await reset();
      return 0;
    }
    rethrow;
  }
});
''',
    ['[[await]] Future', '[[await]] reset'],
  );

  Future<void> test_wildcard_context() async {
    const code =
        '''
$_api
final job = Job<void>((_) async {
  await commit();
});
''';
    await assertDiagnostics(code, [
      lint(
        code.indexOf('await'),
        'await'.length,
        messageContainsAll: ["through 'ctx'"],
      ),
    ]);
  }

  // The name may stand for the context of another job: task 38 of the tracker.
  Future<void> test_context_assigned_to() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) async {
    child = ctx;
    await child.join(commit);
    await commit();
  }).value;
});
''', []);

  Future<void> test_context_of_the_parent() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) async {
    await ctx.join(commit);
  }).value;
});
''',
    ['[[await]] ctx.join(commit);'],
  );

  Future<void> test_context_of_the_parent_handed_back() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) => ctx.abandonable(commit)).value;
  await ctx.each(ticks(), (child, tick) async {
    return ctx.join(commit);
  }).value;
  await ctx.run(ctx.child((step) => ctx.pause(Duration.zero)));
});
''',
    [
      'ctx.[[abandonable]](commit)).value;',
      'return ctx.[[join]](commit);',
      'ctx.[[pause]](Duration.zero)',
    ],
  );

  Future<void> test_context_of_the_parent_checked() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) async {
    ctx.check();
    await child.join(commit);
  }).value;
});
''',
    ['ctx.[[check]]();'],
  );

  Future<void> test_context_of_the_parent_handed_back_in_a_conditional() =>
      assertAt(
        '''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(
    ticks(),
    (child, tick) =>
        tick > 0 ? ctx.abandonable(commit) : child.abandonable(commit),
  ).value;
});
''',
        ['ctx.[[abandonable]](commit) :'],
      );

  Future<void>
  test_context_of_the_parent_checked_in_an_unnamed_callback() async {
    const code =
        '''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (_, tick) {
    ctx.check();
  }).value;
});
''';
    await assertDiagnostics(code, [
      lint(
        code.indexOf('check();'),
        'check'.length,
        messageContainsAll: ["'ctx'", 'this callback'],
        correctionContains: 'Name',
      ),
    ]);
  }

  // A final variable that holds the context of the child names that
  // context; one that holds the context of the parent names the parent's.
  Future<void> test_synonym_of_a_context() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) async {
    final own = child;
    own.check();
    await own.abandonable(commit);
  }).value;
  await ctx.each(ticks(), (child, tick) {
    final own = child;
    return own.abandonable(commit);
  }).value;
  await ctx.each(ticks(), (child, tick) async {
    final parent = ctx;
    parent.check();
    await child.join(commit);
  }).value;
});
''',
    ['parent.[[check]]();'],
  );

  // A function with a context declared in a body may be called with the
  // context it captures: which job it runs for is not seen at its place.
  Future<void> test_context_captured_by_a_local_function() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) async {
    void read(JobContext same) {
      child.check();
    }

    Future<int> write(JobContext same) => child.join(commit);

    final note = (JobContext same) => child.check();
    Future<void> wait(JobContext same) async {
      await child.join(commit);
    }

    Future<void> held(JobContext same) async {
      final pending = child.join(commit);
      await pending;
    }

    read(child);
    note(child);
    await write(child);
    await wait(child);
    await held(child);
    await child.join(commit);
  }).value;
});
''', []);

  // A future of the parent held in a variable and awaited in its child is
  // still a wait past the child.
  Future<void> test_parent_future_held_and_awaited_in_a_child() => assertAt(
    '''
$_api
final job = Job<void>((parent) async {
  final pending = parent.pause(const Duration(seconds: 30));
  await parent.run(parent.child<void>((child) async {
    await pending;
  }));
});
''',
    ['[[await]] pending;'],
  );

  Future<void> test_own_context_handed_back_is_quiet() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  await ctx.each(ticks(), (child, tick) => child.abandonable(commit)).value;
  await ctx.each(ticks(), (child, tick) {
    ctx.start(ctx.child((step) => step.join(commit)));
    unawaited(ctx.run(ctx.child((step) => step.join(commit))));
    child.check();
  }).value;
  await ctx.run(ctx.child((step) => step.pause(Duration.zero)));
  ctx.check();
});
final other = Job<void>((ctx) => ctx.join(commit));
''', []);

  Future<void> test_hidden_futures() => assertAt(
    '''
$_api
Job<void> wait<F extends Future<void>>(F pending) => Job<void>((ctx) async {
  await pending;
  final Object saving = commit();
  await saving;
});
''',
    ['[[await]] pending', '[[await]] saving'],
  );

  // A variable read in its own initializer is an error, but the editor
  // analyzes the code while it is typed, so the rule must not loop on it.
  Future<void> test_read_in_its_own_initializer() async {
    const code =
        '''
$_api
final job = Job<void>((ctx) async {
  late final Future<void> pending = pending;
  await pending;
});
''';
    testFile.writeAsStringSync(code);
    result = await resolveFile(testFile.path);
    assertDiagnosticsIn(
      [
        for (final diagnostic in result.diagnostics)
          if (diagnostic.diagnosticCode is LintCode) diagnostic,
      ],
      [lint(code.indexOf('await pending;'), 'await'.length)],
    );
  }

  Future<void> test_body_declared_at_the_top_level() => assertAt('''
$_api
const refuse = false;

Future<void> backup(JobContext ctx) async {
  await commit();
}

final first = Job<void>(backup, cancellable: false);

final second = Job<void>((ctx) async {
  await commit();
}, cancellable: refuse);
''', []);

  Future<void> test_body_declared_at_the_top_level_and_passed_twice() =>
      assertAt(
        '''
$_api
Future<void> backup(JobContext ctx) async {
  await commit();
}

final first = Job<void>(backup, cancellable: false);

final second = Job<void>(backup);
''',
        ['[[await]] commit()'],
      );

  Future<void> test_collection_elements() => assertAt('''
$_api
Job<void> runAll(List<ChildJob<int>> jobs) => Job<void>((ctx) async {
  await Future.wait([
    for (final job in jobs) ctx.run(job),
    if (jobs.isEmpty) ctx.join(commit),
  ]);
  await Future.wait(<Future<void>>[]);
});
''', []);

  Future<void> test_prefixed_future() => assertAt('''
import 'dart:async' as async;

import 'package:async_job/async_job.dart';

Future<int> commit() async => 1;

final job = Job<void>((ctx) async {
  await async.Future.wait([ctx.join(commit)]);
});
''', []);

  // The core alone does not know whose queue a wait is for: a wait in a body
  // of solo is a wait as any other.
  Future<void> test_own_queue() => assertAt(_ownQueue, ['[[await]] close()']);

  Future<void> test_lanes() => assertAt(_lanes, _lanesAwaits);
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

/// Every wait of [_lanes].
const _lanesAwaits = [
  '[[await]] reload()',
  '[[await]] like()',
  '[[await]] _likes',
  '[[await]] close()',
];

/// `bare_await` with a plugin on top that names some of the waits itself.
@reflectiveTest
class BareAwaitOnTopTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => BareAwait(onTop: const FakeOnTop());

  Future<void> test_silenced_wait() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  await own().value;
  await other().value;
}
''',
    ['[[await]] other().value'],
  );

  // A group, a list and a record held in final variables of the body are
  // taken apart; so is a group told eagerError: false through a constant,
  // and an element `?future` is asked about as `future`. A list named
  // anywhere else may hold other futures, and a group declared outside the
  // body is asked about as it stands. Task 23 of the tracker.
  Future<void> test_group_in_a_variable() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  final both = Future.wait([own().value]);
  await both;
  final list = [own().value];
  await Future.wait(list);
  final pair = (own().value, own().value);
  await pair.wait;
  await Future.wait([own().value], eagerError: false);
  const early = false;
  await Future.wait([own().value], eagerError: early);
  final changed = [own().value];
  changed.add(other().value);
  await Future.wait(changed);
}

Future<void> maybe(DeskContext ctx, Job<int>? Function() own) async {
  await Future.wait([?own()?.value]);
  await Future.wait([if (own() != null) own()!.value]);
}

Future<void> outer() async {
  final group = Future.wait([own().value]);
  await Job<void>((ctx) async {
    await group;
  }).done;
}
''',
    ['[[await]] Future.wait(changed)', '[[await]] group'],
  );

  // One silenced future among those waited for together silences the wait:
  // the plugin on top names it at the same await.
  Future<void> test_silenced_wait_among_others() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  await Future.wait([other().value, own().value]);
  await Future.wait([other().value, other().value]);
}
''',
    ['[[await]] Future.wait([other().value, other()'],
  );
}

/// What [BareAwait] asks the plugin on top, and in which order.
@reflectiveTest
class BareAwaitAskedTest extends RuleTest {
  final onTop = RecordingOnTop();

  @override
  AbstractAnalysisRule get underTest => BareAwait(onTop: onTop);

  // The futures of a group are asked about in their order, each before the
  // group, and the asking stops at the first that is silenced. Task 23 of
  // the tracker.
  Future<void> test_group_in_order() async {
    await assertAt('''
$deskApi
Future<void> body(DeskContext ctx) async {
  await Future.wait([other().value, own().value, later().value]);
}
''', []);
    expect(onTop.questionsIn(result.unit), [
      'silencesWait(other().value, awaited: true) -> false',
      'silencesWait(own().value, awaited: true) -> true',
    ]);
  }

  // A group named twice at each level is asked about once per group: taken
  // apart anew each time, the questions would double at every level. Task
  // 23 of the tracker.
  Future<void> test_group_named_again_at_every_level() async {
    await assertAt(
      '''
$deskApi
Future<void> body(DeskContext ctx) async {
  final a0 = Future.wait<void>([other().done]);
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
}
''',
      ['[[await]] a12'],
    );
    expect(onTop.questionsIn(result.unit), [
      'silencesWait(other().done, awaited: true) -> false',
      'silencesWait(a0, awaited: true) -> false',
      'silencesWait(a1, awaited: true) -> false',
      'silencesWait(a2, awaited: true) -> false',
      'silencesWait(a3, awaited: true) -> false',
      'silencesWait(a4, awaited: true) -> false',
      'silencesWait(a5, awaited: true) -> false',
      'silencesWait(a6, awaited: true) -> false',
      'silencesWait(a7, awaited: true) -> false',
      'silencesWait(a8, awaited: true) -> false',
      'silencesWait(a9, awaited: true) -> false',
      'silencesWait(a10, awaited: true) -> false',
      'silencesWait(a11, awaited: true) -> false',
      'silencesWait(a12, awaited: true) -> false',
    ]);
  }
}

/// A plugin on top that knows its own futures by their type.
final class _ByType extends PluginOnTop {
  const _ByType();

  @override
  bool silencesWait(Expression waited, {required bool awaited}) =>
      waited.staticType?.element?.name == 'OwnFuture';
}

/// [BareAwait] with a plugin on top that answers by the type of a future.
@reflectiveTest
class BareAwaitByTypeTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => BareAwait(onTop: const _ByType());

  // A variable that is not final holds another value at each read: the
  // plugin is asked about each read, as its type there says. Task 23 of the
  // tracker, round 2 of its review.
  Future<void> test_variable_read_again_after_a_write() => assertAt('''
import 'package:async_job/async_job.dart';

abstract interface class OwnFuture implements Future<int> {}

Future<void> body(
  JobContext ctx,
  Future<int> other,
  Future<int> next,
) async {
  var f = other;
  final first = Future.wait([f]);
  f = next;
  await Future.wait<void>([first, if (f is OwnFuture) f]);
}
''', []);

  // A final variable promoted by a check has another type at the read
  // after it: the plugin is asked about that read as well. Task 23 of the
  // tracker, round 3 of its review.
  Future<void> test_final_variable_promoted_after_a_read() => assertAt('''
import 'package:async_job/async_job.dart';

abstract interface class OwnFuture implements Future<int> {}

Future<void> body(JobContext ctx, Future<int> other) async {
  final f = other;
  final first = Future.wait([f]);
  await Future.wait<void>([first, if (f is OwnFuture) f]);
}
''', []);
}
