// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:async_job_lints/src/rules/async_on_cancel.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AsyncOnCancelTest);
  });
}

const _device = '''
import 'package:async_job/async_job.dart';

abstract interface class Device {
  Future<void> stop();

  void halt();

  Future<int> read();
}

late final Device device;
''';

@reflectiveTest
class AsyncOnCancelTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => AsyncOnCancel();

  // The future of an async callback, of an arrow that returns one and of a
  // method torn off that returns one is awaited by nobody.
  Future<void> test_on_cancel() => assertAt(
    '''
$_device
final job = Job<void>((ctx) async {
  ctx.onCancel(() async {
    await device.stop();
  });
  ctx.onCancel(() => device.stop());
  ctx.onCancel(device.stop);
});
''',
    [
      'ctx.onCancel(() [[async]] {',
      'ctx.onCancel([[() => device.stop()]]);',
      'ctx.onCancel([[device.stop]]);',
    ],
  );

  Future<void> test_on_cancel_of_join() => assertAt(
    '''
$_device
final job = Job<int>((ctx) async {
  return ctx.join(device.read, onCancel: () async => device.stop());
});
''',
    ['onCancel: () [[async]] =>'],
  );

  // A synchronous callback, and an async stop handed to the core.
  Future<void> test_sync_callbacks() => assertAt('''
$_device
final job = Job<int>((ctx) async {
  ctx.onCancel(device.halt);
  ctx.onCancel(() {
    device.stop();
  });
  ctx.onCancel(() => ctx.unattended(device.stop));
  return ctx.join(device.read, onCancel: device.halt);
});
''', []);

  // A method of the same name outside the core is not the one.
  Future<void> test_method_of_another_class() => assertAt('''
abstract interface class Device {
  Future<void> stop();
}

late final Device device;

final class Token {
  void onCancel(Future<void> Function() callback) {}
}

void listen(Token token) {
  token.onCancel(() async => device.stop());
}
''', []);
}
