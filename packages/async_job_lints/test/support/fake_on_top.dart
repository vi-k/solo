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

  /// A wait for `own()` and for `ownKept()` never ends.
  @override
  bool waitNeverEnds(Expression dropped) =>
      dropped.toSource().startsWith('own()') ||
      dropped.toSource().startsWith('ownKept()');

  /// `ignoreFailure()` on `kept()` and on `ownKept()` is reported.
  @override
  bool reportsIgnoreFailure(
    Expression dropped,
    Iterable<CompilationUnit> units,
  ) =>
      dropped.toSource().startsWith('kept()') ||
      dropped.toSource().startsWith('ownKept()');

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

/// [FakeOnTop] that silences no outcome a body drops where it does not name
/// its context or returns it: such a plugin reports the deadlock in a named
/// body alone.
final class NamedOnlyOnTop extends PluginOnTop {
  const NamedOnlyOnTop();

  @override
  bool silencesWait(Expression waited, {required bool awaited}) =>
      const FakeOnTop().silencesWait(waited, awaited: awaited);

  @override
  bool silencesOutcome(Expression waited, {required bool awaited}) => false;
}

/// [FakeOnTop] that writes down each question it is asked, with its answer,
/// in the order the rules ask them.
///
/// The questions are kept apart by the unit they are about: a test may
/// analyze its code more than once, in contexts of its own, and each pass
/// asks again.
final class RecordingOnTop extends PluginOnTop {
  final Map<AstNode, List<String>> _byUnit = Map.identity();

  /// The questions asked about [unit], in order.
  List<String> questionsIn(AstNode unit) => _byUnit[unit] ?? const [];

  @override
  bool silencesWait(Expression waited, {required bool awaited}) => _note(
    waited,
    'silencesWait(${waited.toSource()}, awaited: $awaited)',
    const FakeOnTop().silencesWait(waited, awaited: awaited),
  );

  @override
  bool silencesOutcome(Expression waited, {required bool awaited}) => _note(
    waited,
    'silencesOutcome(${waited.toSource()}, awaited: $awaited)',
    const FakeOnTop().silencesOutcome(waited, awaited: awaited),
  );

  @override
  bool waitNeverEnds(Expression dropped) => _note(
    dropped,
    'waitNeverEnds(${dropped.toSource()})',
    const FakeOnTop().waitNeverEnds(dropped),
  );

  @override
  bool reportsIgnoreFailure(
    Expression dropped,
    Iterable<CompilationUnit> units,
  ) => _note(
    dropped,
    'reportsIgnoreFailure(${dropped.toSource()})',
    const FakeOnTop().reportsIgnoreFailure(dropped, units),
  );

  @override
  bool isCheckpoint(Element member, DartType context) =>
      const FakeOnTop().isCheckpoint(member, context);

  @override
  bool? startsLater(Expression made) => _note(
    made,
    'startsLater(${made.toSource()})',
    const FakeOnTop().startsLater(made),
  );

  T _note<T>(AstNode about, String question, T answer) {
    (_byUnit[about.root] ??= []).add('$question -> $answer');
    return answer;
  }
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

Job<int> kept() => Job<int>((ctx) => ctx.join(commit));

Job<int> ownKept() => Job<int>((ctx) => ctx.join(commit));

ChildJob<int> queued() => Job.deferred<int>((ctx) => ctx.join(commit));
''';
