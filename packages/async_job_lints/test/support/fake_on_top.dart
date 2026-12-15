import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:async_job_lints/plugin_api.dart';

/// A plugin on top of the core rules that knows the members of [deskApi].
final class FakeOnTop extends PluginOnTop {
  const FakeOnTop();

  /// The wait for `own()`, and for a `done` of it only awaited.
  @override
  bool silencesWait(Expression waited, {required bool awaited}) =>
      awaited && waited.toSource().startsWith('own()');

  /// `tick()`, `level` and `tock` of `DeskContext`.
  @override
  bool isCheckpoint(Element member, DartType context) =>
      context.element?.name == 'DeskContext' &&
      const {'tick', 'level', 'tock'}.contains(member.name);

  /// `later()` is started by hand, `queued()` by somebody else.
  @override
  bool? startsLater(Expression made) =>
      switch (made is MethodInvocation ? made.methodName.name : null) {
        'later' => true,
        'queued' => false,
        _ => null,
      };
}

/// The code of a package [FakeOnTop] is written for, with a context and jobs
/// of its own.
const deskApi = '''
import 'dart:async';

import 'package:async_job/async_job.dart';

Future<int> commit() async => 1;

abstract interface class DeskContext implements JobContext {
  int get level;

  set level(int next);

  void tick();
}

extension on JobContext {
  int get wait => 1;
}

Job<int> own() => Job<int>((ctx) => ctx.join(commit));

Job<int> other() => Job<int>((ctx) => ctx.join(commit));

Job<int> later() => Job<int>((ctx) => ctx.join(commit));

ChildJob<int> queued() => Job.deferred<int>((ctx) => ctx.join(commit));
''';
