// `packages/async_job/test/compile_errors_test.dart` is a copy of this file:
// the packages share no test code. A change to one goes to the other.

import 'package:test/test.dart';

import 'support/compile_errors.dart';

void main() {
  const line =
      'ERROR|COMPILE_TIME_ERROR|ARGUMENT_TYPE_NOT_ASSIGNABLE|'
      '/tmp/compile_errors/attempt.dart|5|20|8|'
      "The argument type 'Job<void>' can't be assigned.";

  group('the machine format of dart analyze', () {
    test('a line the analyzer repeats whole is taken once', () {
      // As the analyzer of Dart 3.10.0 once printed it under load.
      expect(machineMessages('$line\n$line\n', 'ERROR'), [
        "The argument type 'Job<void>' can't be assigned.",
      ]);
    });

    test('the same message at another place is another error', () {
      final elsewhere = line.replaceFirst('|5|20|', '|6|20|');
      expect(machineMessages('$line\n$elsewhere\n', 'ERROR'), hasLength(2));
    });

    test('a warning keeps its code, and an escaped bar is a bar', () {
      const warning =
          'WARNING|STATIC_WARNING|UNUSED_RESULT|/tmp/a.dart|1|1|1|'
          r'a \| b';
      expect(machineMessages('$line\n$warning\n', 'WARNING', withCode: true), [
        'unused_result: a | b',
      ]);
    });
  });
}
