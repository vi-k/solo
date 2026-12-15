// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:async_job_lints/src/fixes/add_check.dart';
import 'package:async_job_lints/src/rules/catch_without_check.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/fix_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AddCheckFixTest);
  });
}

const _hardware = '''
import 'package:async_job/async_job.dart';

abstract interface class Hardware {
  Future<void> open();

  Future<void> reset();
}

late final Hardware hw;
''';

@reflectiveTest
class AddCheckFixTest extends FixTest {
  @override
  AbstractAnalysisRule get underTest => CatchWithoutCheck();

  @override
  ResolvedCorrectionProducer Function({
    required CorrectionProducerContext context,
  })
  get producer => AddCheck.new;

  Future<void> test_on_object() => assertFix(
    '''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Object catch (error) {
    await hw.reset();
    ctx.log(error);
  }
});
''',
    'on [[Object]] catch',
    '''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Object catch (error) {
    ctx.check();
    await hw.reset();
    ctx.log(error);
  }
});
''',
  );

  Future<void> test_bare_catch() => assertFix(
    '''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } catch (e) {
    await hw.reset();
  }
});
''',
    '} [[catch]] (e) {',
    '''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } catch (e) {
    ctx.check();
    await hw.reset();
  }
});
''',
  );

  Future<void> test_empty_block() => assertFix(
    '''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Object catch (_) {}
});
''',
    'on [[Object]] catch',
    '''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Object catch (_) {
    ctx.check();
  }
});
''',
  );

  Future<void> test_context_named_otherwise() => assertFix(
    '''
$_hardware
final job = Job<void>((c) async {
  try {
    await c.join(hw.open);
  } on Object {
    await hw.reset();
  }
});
''',
    'on [[Object]] {',
    '''
$_hardware
final job = Job<void>((c) async {
  try {
    await c.join(hw.open);
  } on Object {
    c.check();
    await hw.reset();
  }
});
''',
    arguments: ['c'],
  );

  Future<void> test_stack_trace_named_as_the_context() => assertNoFix('''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } catch (e, ctx) {
    print(ctx);
  }
});
''', '} [[catch]] (e, ctx) {');

  Future<void> test_error_named_as_the_context() => assertNoFix('''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } catch (ctx) {
    print(ctx);
  }
});
''', '} [[catch]] (ctx) {');

  Future<void> test_local_named_as_the_context() => assertNoFix('''
$_hardware
final job = Job<void>((ctx) async {
  try {
    await ctx.join(hw.open);
  } on Object {
    await hw.reset();
    final ctx = 'reset';
    print(ctx);
  }
});
''', 'on [[Object]] {');

  // A context that may be `null` is checked with `?.`, and the fix says so.
  // Task 23 of the tracker.
  Future<void> test_nullable_context() => assertFix(
    '''
$_hardware
Future<void> body(JobContext? ctx) async {
  try {
    await ctx?.join(hw.open);
  } on Object {
    await hw.reset();
  }
}
''',
    'on [[Object]] {',
    '''
$_hardware
Future<void> body(JobContext? ctx) async {
  try {
    await ctx?.join(hw.open);
  } on Object {
    ctx?.check();
    await hw.reset();
  }
}
''',
    arguments: ['ctx?'],
  );

  // Between the body and the catch the name of the context may stand for
  // something else: a parameter or a local of a function declared in the
  // body. Task 23 of the tracker.
  Future<void> test_parameter_of_a_local_function_named_as_the_context() =>
      assertNoFix('''
$_hardware
final job = Job<void>((ctx) async {
  final own = ctx;
  Future<void> step(String ctx) async {
    try {
      await own.join(hw.open);
    } on Object {
      print(ctx);
    }
  }
  await step('open');
});
''', 'on [[Object]] {');

  Future<void> test_local_of_a_local_function_named_as_the_context() =>
      assertNoFix('''
$_hardware
final job = Job<void>((ctx) async {
  final own = ctx;
  Future<void> step() async {
    const ctx = 'open';
    try {
      await own.join(hw.open);
    } on Object {
      print(ctx);
    }
  }
  await step();
});
''', 'on [[Object]] {');

  // A variable of a pattern stands for the name too, in `if case` and in a
  // case of `switch`: the check would go to it. Task 23 of the tracker.
  Future<void> test_pattern_variable_named_as_the_context() => assertNoFix('''
$_hardware
Future<void> body(JobContext? ctx, Object label) async {
  final own = ctx;
  if (label case String ctx) {
    try {
      await own?.join(hw.open);
    } on Object {
      print(ctx);
    }
  }
}
''', 'on [[Object]] {');

  Future<void> test_case_variable_named_as_the_context() => assertNoFix('''
$_hardware
final job = Job<void>((ctx) async {
  final own = ctx;
  switch ('open' as Object) {
    case String ctx:
      try {
        await own.join(hw.open);
      } on Object {
        print(ctx);
      }
  }
});
''', 'on [[Object]] {');

  // A type parameter stands for the name too: `ctx` at the catch is a type.
  // Task 23 of the tracker, round 2 of its review.
  Future<void> test_type_parameter_named_as_the_context() => assertNoFix('''
$_hardware
Future<void> body(JobContext? ctx) async {
  final own = ctx;

  Future<void> step<ctx>() async {
    try {
      await own?.join(hw.open);
    } on Object {
      print(ctx);
    }
  }

  await step<int>();
}
''', 'on [[Object]] {');
}
