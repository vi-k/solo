// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:async_job_lints/src/rules/ctx_in_cleanup.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/fake_on_top.dart';
import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CtxInCleanupTest);
    defineReflectiveTests(CtxInCleanupOnTopTest);
  });
}

const _core = '''
import 'package:async_job/async_job.dart';

abstract interface class Device {
  Future<void> flush();
}

late final Device device;
late final Stream<int> events;
''';

const _solo = '''
import 'package:solo/solo.dart';

final class Counter extends Solo<int> {
  Counter() : super(0);
''';

@reflectiveTest
class CtxInCleanupTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => CtxInCleanup();

  // The cleanup of the child checks the parent, which runs. Round 1 of the
  // review of task 38.
  Future<void> test_context_assigned_to() => assertAt('''
$_core
final job = Job<void>((parent) async {
  await parent.run(
    parent.child<void>((ctx) async {
      ctx.onDispose(() {
        ctx.check();
      });
      ctx = parent;
    }),
  );
});
''', []);

  Future<void> test_join_in_on_dispose() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  ctx.onDispose(() async {
    await ctx.join(() => device.flush());
  });
});
''',
    ['ctx.join(() => device.flush())'],
  );

  // The context in parentheses is the context. Task 45 of the tracker.
  Future<void> test_context_in_parentheses() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  (ctx).onDispose(() async {
    await (ctx).join(() => device.flush());
  });
});
''',
    ['(ctx).join(() => device.flush())'],
  );

  // A cleanup a condition picks is a cleanup all the same, in a cleanup or
  // on its own. Task 34 of the tracker.
  Future<void> test_cleanup_picked_by_a_condition() => assertAt(
    '''
$_core
var quick = false;

final job = Job<void>((ctx) async {
  ctx.onDispose(() {
    ctx.onDispose(quick ? () => ctx.check() : () => ctx.pause());
  });
  ctx.onDiscard(quick ? () => ctx.check() : () => device.flush());
});
''',
    [
      '? () => [[ctx.check()]] : () => ctx.pause()',
      ': () => [[ctx.pause()]]',
      'onDiscard(quick ? () => [[ctx.check()]]',
    ],
  );

  // A cleanup in parentheses, given by position or by name, is a cleanup
  // all the same. Task 29 of the tracker.
  Future<void> test_cleanup_in_parentheses() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  ctx.onDispose((() {
    ctx.check();
  }));
  await ctx.join(() => 1, dispose: (((_) => ctx.pause())));
});
''',
    ['ctx.check()', 'ctx.pause()'],
  );

  // `onCancel:` of a waiting call is no cleanup, in parentheses or not: a
  // context call in it is not reported. Task 29 of the tracker.
  Future<void> test_on_cancel_is_no_cleanup() => assertAt('''
$_core
final job = Job<void>((ctx) async {
  await ctx.join(
    () => 1,
    onCancel: () {
      ctx.check();
    },
  );
  await ctx.join(
    () => 2,
    onCancel: (() {
      ctx.check();
    }),
  );
});
''', []);

  Future<void> test_plain_await_in_on_dispose() => assertAt('''
$_core
final job = Job<void>((ctx) async {
  ctx.onDispose(() async {
    await device.flush();
  });
});
''', []);

  Future<void> test_every_throwing_member() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  ctx.onDiscard(() async {
    ctx.check();
    await ctx.abandonable(device.flush);
    await ctx.uncancellable(device.flush);
    await ctx.pause();
    ctx.onCancel(() {});
    await ctx.run(ctx.child((_) async {}));
    await ctx.runAll([ctx.child((_) async {})]);
    ctx.start(ctx.child<void>((_) async {}));
    ctx.each(events, (_, _) {});
  });
});
''',
    [
      'ctx.check()',
      'ctx.abandonable(device.flush)',
      'ctx.uncancellable(device.flush)',
      'ctx.pause()',
      'ctx.onCancel(() {})',
      'ctx.run(ctx.child((_) async {}))',
      'ctx.runAll([ctx.child((_) async {})])',
      'ctx.start(ctx.child<void>((_) async {}))',
      'ctx.each(events, (_, _) {})',
    ],
  );

  Future<void> test_members_legal_in_cleanup() => assertAt('''
$_core
final job = Job<void>((ctx) async {
  ctx.onDispose(() {
    ctx.onDispose(() {});
    ctx.onDiscard(() {});
    ctx.disown(device);
    ctx.log('flushing');
    ctx.unattended(device.flush);
  });
});
''', []);

  Future<void> test_release_of_a_waiting_call() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  await ctx.join(
    () => device,
    dispose: (device) => ctx.join(device.flush),
    discard: (device) async => ctx.check(),
  );
});
''',
    ['ctx.join(device.flush)', 'ctx.check()'],
  );

  Future<void> test_local_function_by_name() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  Future<void> flush() => ctx.join(device.flush);
  ctx.onDispose(flush);
});
''',
    ['ctx.join(device.flush)'],
  );

  Future<void> test_parent_context_in_child_cleanup() => assertAt('''
$_core
final job = Job<void>((ctx) async {
  await ctx.run(
    ctx.child((child) async {
      child.onDispose(() => ctx.join(device.flush));
    }),
  );
});
''', []);

  Future<void> test_nested_cleanup_reported_once() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  ctx.onDispose(() {
    ctx.onDispose(ctx.check);
    ctx.onDiscard(() => ctx.check());
  });
});
''',
    ['ctx.check()'],
  );

  Future<void> test_waiting_member_outside_cleanup() => assertAt('''
$_core
final job = Job<void>((ctx) async {
  await ctx.join(device.flush);
  ctx.onDispose(device.flush);
});
''', []);

  // The core alone does not know the members a SoloContext adds.
  Future<void> test_solo_members() => assertAt('''
$_solo
  Job<void> count() => enqueue<int, void>((ctx) async {
    ctx.onDispose(() {
      ctx.emit(ctx.state + 1);
      ctx.stateAs<int>();
    });
  });
}
''', []);

  Future<void> test_closure_in_a_final_variable() => assertAt(
    '''
$_core
final job = Job<void>((ctx) async {
  final flush = () => ctx.check();
  ctx.onDispose(flush);
});
''',
    ['() => [[ctx.check()]]'],
  );
}

/// `ctx_in_cleanup` with a plugin on top that knows a context of its own.
@reflectiveTest
class CtxInCleanupOnTopTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => CtxInCleanup(onTop: const FakeOnTop());

  // A method the plugin takes for a checkpoint is reported where it is
  // called, and a getter where it is read; a method torn off is neither.
  Future<void> test_added_checkpoints() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  ctx.onDispose(() {
    ctx.tick();
    print(ctx.level);
    print(ctx..level);
    print(ctx.tick);
  });
}
''',
    ['ctx.tick()', 'ctx.level', '..level'],
  );

  // A getter of the user's own by the name of a waiting member of old cores
  // is no checkpoint of the core.
  Future<void> test_getter_by_the_name_of_a_core_member() => assertAt('''
$deskApi
Future<void> body(DeskContext ctx) async {
  ctx.onDispose(() => print(ctx.wait));
}
''', []);

  // A property is asked about by its getter where it is written too, unless
  // an extension declares it. The extension applied by its name hides the
  // context.
  Future<void> test_forms_of_a_property() => assertAt(
    '''
$deskApi
extension Desk on DeskContext {
  int get tock {
    tick();
    return 1;
  }

  set tock(int next) {}
}

Future<void> body(DeskContext ctx) async {
  ctx.onDispose(() {
    ctx.level++;
    ctx.level = 1;
    ctx..level;
    print(ctx.tock);
    ctx.tock++;
    ctx.tock = 1;
    print(Desk(ctx).tock);
  });
}
''',
    [
      '[[ctx.level]]++',
      '[[ctx.level]] = 1',
      '[[..level]]',
      'print([[ctx.tock]])',
    ],
  );

  // A context of the user's own that declares a cleanup member of JobContext
  // again, by itself or in a class it extends, registers cleanup all the
  // same. Task 23 of the tracker.
  Future<void> test_registration_declared_again() => assertAt(
    '''
import 'dart:async';

import 'package:async_job/async_job.dart';

abstract interface class DeskContext implements JobContext {
  @override
  void Function() onDispose(FutureOr<void> Function() disposer);

  @override
  Future<T> join<T>(
    FutureOr<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    void Function()? onCancel,
  });

  void tick();
}

abstract class Base implements JobContext {
  @override
  void Function() onDiscard(FutureOr<void> Function() disposer) => () {};
}

abstract class Hooks extends Base {}

Future<void> body(DeskContext ctx) async {
  ctx.onDispose(() => ctx.tick());
  await ctx.join(() => 1, dispose: (_) => ctx.tick());
}

Future<void> hooked(Hooks ctx) async {
  ctx.onDiscard(() => ctx.check());
}
''',
    [
      'onDispose(() => [[ctx.tick()]]',
      'dispose: (_) => [[ctx.tick()]]',
      'onDiscard(() => [[ctx.check()]]',
    ],
  );

  // A method of another name, `wait` of a context of the user's own, or a
  // method of a receiver that is no context registers nothing. Task 23 of
  // the tracker.
  Future<void> test_registration_of_another_member() => assertAt('''
import 'dart:async';

import 'package:async_job/async_job.dart';

abstract interface class DeskContext implements JobContext {
  void onRelease(FutureOr<void> Function() release);

  Future<T> wait<T>(
    Future<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
  });

  void tick();
}

abstract interface class Registry {
  void onDispose(FutureOr<void> Function() disposer);
}

late final Registry registry;

Future<void> body(DeskContext ctx) async {
  ctx.onRelease(() => ctx.tick());
  await ctx.wait(() async => 1, dispose: (_) => ctx.tick());
  registry.onDispose(() => ctx.tick());
}
''', []);

  // The members of another context run in the cleanup of this one as they do
  // anywhere.
  Future<void> test_members_of_another_context() => assertAt('''
$deskApi
Future<void> body(DeskContext ctx, DeskContext other) async {
  ctx.onDispose(() {
    other.tick();
    print(other.level);
  });
}
''', []);

  // The context asked about is the one the member is called on, narrowed by
  // an `is` as it stands there.
  Future<void> test_narrowed_context() => assertAt(
    '''
$deskApi
Future<void> body(JobContext ctx) async {
  if (ctx is DeskContext) {
    ctx.onDispose(() => ctx.tick());
  }
}
''',
    ['ctx.tick()'],
  );
}
