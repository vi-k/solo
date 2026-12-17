// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:async_job_lints/src/rules/catch_without_check.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/fake_on_top.dart';
import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(CatchWithoutCheckTest);
    defineReflectiveTests(CatchWithoutCheckOnTopTest);
  });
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

const _solo =
    '''
import 'package:solo/solo.dart';

$_hardware
final class Camera extends Solo<Object> {
  Camera() : super(0);
''';

@reflectiveTest
class CatchWithoutCheckTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => CatchWithoutCheck();

  Future<void> test_mistakes_page_wrong() => assertAt(
    '''
$_solo
  Job<void> zoom(int zoom) => enqueue<Object, void>((ctx) async {
    try {
      await ctx.join(hw.open);
      await ctx.join(() => hw.setZoom(zoom));
    } on Object catch (error) {
      await hw.reset();
      ctx.emit(error);
      rethrow;
    }
  });
}
''',
    ['on [[Object]] catch'],
  );

  // The context in parentheses is the context. Round 1 of the review of task
  // 45 of the tracker.
  Future<void> test_context_in_parentheses() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Object {
    if ((ctx).job.isCancelled) rethrow;
    await hw.reset();
  }
  try {
    await ctx.join(hw.open);
  } on Object {
    if (((ctx).job).isCancelled) rethrow;
    await hw.reset();
  }
  try {
    await (ctx).join(hw.open);
  } on Object {
    (ctx).check();
    await hw.reset();
  }
  try {
    await (ctx).join(hw.open);
  } on Object {
    await hw.reset(); // Unchecked.
  }
});
''',
    ['[[Object]] {\n    await hw.reset(); // Unchecked.'],
  );

  // The body around is another job's, and so is its context. Round 1 of the
  // review of task 38.
  Future<void> test_context_assigned_to_in_a_local_body() => assertAt('''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((parent) async {
  Future<void> step(JobContext ctx) async {
    try {
      await ctx.join(hw.open);
    } on Object {
      ctx.check();
      await hw.reset();
    }
    ctx = parent;
    ctx.check();
  }

  await parent.run(parent.child<void>(step));
});
''', []);

  // A method whose first parameter is the context is a body too.
  Future<void> test_method_body() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final class Zoom {
  Future<void> apply(JobContext ctx, int zoom) async {
    try {
      await ctx.join(hw.open);
    } on Object {
      await hw.reset();
      rethrow;
    }
  }
}
''',
    ['on [[Object]]'],
  );

  Future<void> test_mistakes_page_right() => assertAt('''
$_solo
  Job<void> zoom(int zoom) => enqueue<Object, void>((ctx) async {
    try {
      await ctx.join(hw.open);
      await ctx.join(() => hw.setZoom(zoom));
    } on Object catch (error) {
      ctx.check();
      await hw.reset();
      ctx.emit(error);
      rethrow;
    }
  });
}
''', []);

  Future<void> test_clauses_that_take_cancelled() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  try {
    await hw.open();
  } catch (_) {
    await hw.reset();
  }
  try {
    await hw.open();
  } on Exception {
    await hw.reset();
  }
  try {
    await hw.open();
  } on Outcome<Object?> {
    await hw.reset();
  }
  try {
    await hw.open();
  } catch (_) {}
});
''',
    [
      '} [[catch]] (_) {',
      'on [[Exception]] {',
      'on [[Outcome<Object?>]] {',
      '} [[catch]] (_) {}',
    ],
  );

  Future<void> test_clauses_that_miss_cancelled() => assertAt('''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  try {
    await hw.open();
  } on DeviceError {
    await hw.reset();
  } on Cancelled {
    await hw.reset();
    rethrow;
  }
});
''', []);

  Future<void> test_try_that_cannot_cancel() => assertAt('''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  try {
    ctx.log('opening');
  } on Object {
    await hw.reset();
  }
});
''', []);

  Future<void> test_checkpoint_in_try_without_await() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  try {
    ctx.check();
  } on Object {
    await hw.reset();
  }
});
''',
    ['on [[Object]] {'],
  );

  // The core alone does not know that emit and state of a SoloContext ask
  // the job.
  Future<void> test_first_statements_that_ask() => assertAt(
    '''
$_solo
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
''',
    [
      'on [[Object]] catch (error) {\n      ctx.emit(error)',
      'on [[Object]] {\n      final state = ctx.state',
    ],
  );

  Future<void> test_clause_for_cancelled_first_is_not_enough() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Cancelled {
    rethrow;
  } on Object {
    await hw.reset();
  }
});
''',
    ['on [[Object]] {'],
  );

  Future<void> test_catch_in_cleanup() => assertAt('''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  ctx.onDispose(() async {
    try {
      await hw.reset();
    } on Object catch (error) {
      ctx.log(error);
    }
  });
});
''', []);

  Future<void> test_catch_outside_a_job() => assertAt('''
$_hardware
Future<void> open() async {
  try {
    await hw.open();
  } on Object {
    await hw.reset();
  }
}
''', []);

  Future<void> test_catch_in_a_nested_function() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  await ctx.join(() async {
    try {
      await hw.open();
    } on Object {
      await hw.reset();
    }
  });
});
''',
    ['on [[Object]] {'],
  );

  // An action in parentheses is the action all the same. Task 29 of the
  // tracker.
  Future<void> test_catch_in_a_parenthesized_action() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
final job = Job<void>((ctx) async {
  await ctx.join((() async {
    try {
      await hw.open();
    } on Object {
      await hw.reset();
    }
  }));
  await ctx.join(((() async {
    try {
      await hw.open();
    } on Exception {
      await hw.reset();
    }
  })));
});
''',
    ['on [[Object]] {', 'on [[Exception]] {'],
  );

  // An action a condition picks is the action all the same. Task 34 of the
  // tracker.
  Future<void> test_catch_in_an_action_picked_by_a_condition() => assertAt(
    '''
import 'package:async_job/async_job.dart';

$_hardware
var quick = false;

final job = Job<void>((ctx) async {
  await ctx.join(
    quick
        ? () async {
            try {
              await hw.open();
            } on Object {
              await hw.reset();
            }
          }
        : () async {
            try {
              await hw.open();
            } on Exception {
              await hw.reset();
            }
          },
  );
});
''',
    ['on [[Object]] {', 'on [[Exception]] {'],
  );

  // errors.md of solo, "A pause between attempts".
  Future<void> test_rethrow_if_before_a_checkpoint() => assertAt('''
$_solo
  Job<void> open() => enqueue<Object, void>((ctx) async {
    for (var attempt = 1; ; attempt++) {
      try {
        await ctx.abandonable(hw.open);
      } on Object {
        if (attempt == 3) rethrow;
        await ctx.pause(Duration(seconds: attempt));
        continue;
      }
      return;
    }
  });
}
''', []);

  // groups.md of async_job, "A list the body hands out": the release has to
  // run for a cancellation too.
  Future<void> test_release_on_the_way_out() => assertAt('''
import 'package:async_job/async_job.dart';

abstract interface class Source {
  void close();
}

late final List<ChildJob<Source>> branches;

Future<void> writeArchive(List<Source> sources) async {}

final exported = Job.deferred<List<Source>>((ctx) async {
  final sources = await ctx.runAll(branches);
  try {
    await ctx.join(() => writeArchive(sources));
  } on Object catch (error) {
    ctx.log(error);
    for (final source in sources) {
      source.close();
    }
    rethrow;
  }
  return sources;
});
''', []);

  Future<void> test_catch_that_keeps_the_cancellation() => assertAt(
    '''
$_solo
  Job<void> open(bool quiet) => enqueue<Object, void>((ctx) async {
    try {
      await ctx.join(hw.open);
    } on Object catch (error) {
      ctx.log(error);
    }
    try {
      await ctx.join(hw.open);
    } on Object {
      if (quiet) return;
      rethrow;
    }
    try {
      await ctx.join(hw.open);
    } on Object {
      await hw.reset();
      rethrow;
    }
  });
}
''',
    ['on [[Object]] catch', 'on [[Object]] {', 'on [[Object]] {'],
  );

  Future<void> test_work_the_body_does_not_wait_for() => assertAt('''
$_solo
  Job<void> open() => enqueue<Object, void>((ctx) async {
    ctx.unattended(() async {
      try {
        await hw.open();
      } on Object catch (error) {
        ctx.log(error);
      }
    });
    await ctx.run(
      ctx.child((_) async {
        try {
          await ctx.join(hw.open);
        } on Object {
          await hw.reset();
        }
      }),
    );
  });
}
''', []);
}

/// `catch_without_check` with a plugin on top that knows a context of its
/// own.
@reflectiveTest
class CatchWithoutCheckOnTopTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest =>
      CatchWithoutCheck(onTop: const FakeOnTop());

  // A checkpoint the plugin adds asks the job as one of the core does.
  Future<void> test_added_checkpoints_first() => assertAt('''
$deskApi
Future<void> body(DeskContext ctx) async {
  try {
    await ctx.join(commit);
  } on Object {
    ctx.tick();
    print('tick');
  }
  try {
    await ctx.join(commit);
  } on Object {
    final level = ctx.level;
    print(level);
  }
}
''', []);

  // Neither a method torn off nor a getter of the user's own asks it.
  Future<void> test_members_that_do_not_ask() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  try {
    await ctx.join(commit);
  } on Object {
    final tick = ctx.tick;
    tick();
  }
  try {
    await ctx.join(commit);
  } on Object {
    final wait = ctx.wait;
    print(wait);
  }
}
''',
    ['on [[Object]] {\n    final tick', 'on [[Object]] {\n    final wait'],
  );

  // A method is asked about with the type the context is declared with, a
  // getter with the one an `is` narrowed it to; a getter of a cascade and one
  // read with `?.` in the block are asked about too, a property only written
  // there is not. Task 23 of the tracker.
  Future<void> test_what_is_asked() => assertAt(
    '''
$deskApi
Future<void> body(JobContext ctx) async {
  if (ctx is! DeskContext) return;
  try {
    ctx.tick();
  } on Object {
    print('method');
  }
  try {
    print(ctx.level);
  } on Object {
    print('getter');
  }
  try {
    ctx..level;
  } on Object {
    print('cascade');
  }
  try {
    ctx..level = 1;
  } on Object {
    print('cascade written');
  }
}

Future<void> maybe(DeskContext? ctx) async {
  try {
    print(ctx?.level);
  } on Object {
    print('maybe');
  }
  try {
    ctx?.level = 1;
  } on Object {
    print('maybe written');
  }
}
''',
    [
      "on [[Object]] {\n    print('getter",
      "on [[Object]] {\n    print('cascade')",
      "on [[Object]] {\n    print('maybe')",
    ],
  );

  // A getter asks at the head of the catch as the whole expression and
  // where the head reads it to write it, `ctx.level++` or `ctx.level += 1`;
  // not where the head only writes it, nor in a late initializer, which runs
  // later. Task 23 of the tracker.
  Future<void> test_property_written_first() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  try {
    await ctx.join(commit);
  } on Object {
    ctx.level;
    print('read');
  }
  try {
    await ctx.join(commit);
  } on Object {
    ctx.level++;
  }
  try {
    await ctx.join(commit);
  } on Object {
    ctx.level = 1;
  }
  try {
    await ctx.join(commit);
  } on Object {
    ctx.level += 1;
  }
  try {
    await ctx.join(commit);
  } on Object {
    --ctx.level;
  }
  try {
    await ctx.join(commit);
  } on Object {
    final level = ctx.level--;
    print(level);
  }
  try {
    await ctx.join(commit);
  } on Object {
    late final level = ctx.level++;
    print(level);
  }
}
''',
    ['on [[Object]] {\n    ctx.level = 1', 'on [[Object]] {\n    late final'],
  );

  // A checkpoint of another context asks another job.
  Future<void> test_checkpoints_of_another_context() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx, DeskContext other) async {
  try {
    await ctx.join(commit);
  } on Object {
    other.tick();
  }
  try {
    await ctx.join(commit);
  } on Object {
    final level = other.level;
    print(level);
  }
}
''',
    ['on [[Object]] {\n    other.tick', 'on [[Object]] {\n    final level'],
  );

  // A checkpoint the plugin adds throws the cancellation in the block too.
  Future<void> test_added_checkpoint_in_the_block() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  try {
    ctx.tick();
  } on Object {
    print('tick');
  }
  try {
    print(ctx.level);
  } on Object {
    print('level');
  }
  try {
    print(ctx.wait);
  } on Object {
    print('wait');
  }
}
''',
    ["on [[Object]] {\n    print('tick", "on [[Object]] {\n    print('level"],
  );
}
