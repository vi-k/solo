import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:async_job_lints/plugin_api.dart';

import 'context.dart';

/// What the rules of async_job_lints ask about solo.
final class SoloAnswers extends PluginOnTop {
  /// Creates the answers.
  const SoloAnswers();

  /// A wait for the own queue, the own lane or the own pool never ends:
  /// `await_own_queue` says so where `bare_await` and `discarded_outcome`
  /// would speak of the context and of the outcome.
  ///
  /// The wait is silenced only where `await_own_queue` reports it: awaited,
  /// for the own queue, the own lane or the own pool, in a body queued there.
  /// A wait in a body `await_own_queue` does not see queued there, a body of
  /// another controller say, and an outcome nothing awaits are left to the
  /// rules that ask. `silencesOutcome` gets the same answer.
  ///
  /// A condition, `flag ? save(1).done : save(2).done`, written there or held
  /// in a final variable of the job, is silenced when a branch of it is:
  /// `await_own_queue` reports that branch. So is a group held in a final
  /// variable of another function of the job, the parent of a child say,
  /// when a future of it is.
  ///
  /// The graph of the unit adds waits in functions given by a closed local
  /// name and in literals under them, as `await_own_queue` adds them
  /// (`runningOf`). Where the core rules asked before, the answer is the one
  /// without the graph or the one with it; where they ask only now, about a
  /// `done` another function returns or one out of any body, it is the one
  /// the graph adds. A waiting call or a call of a body that hands back what
  /// a function given by its name returns, `await ctx.join(finish)` or a
  /// final variable that holds it, is silenced when each value the function
  /// returns is, or is such a call itself: `await_own_queue` reports the
  /// value.
  @override
  bool silencesWait(Expression waited, {required bool awaited}) {
    final before = _askedBefore(waited);
    return _silences(waited, awaited, {}, before: before) ||
        (awaited && _handsBack(waited, {}));
  }

  /// Whether the core rules asked about [waited] before the graph: a wait or
  /// a statement in a job body, or a value a body, or a cleanup or an action
  /// written right there, returns.
  static bool _askedBefore(Expression waited) {
    AstNode at = waited;
    while (at.parent is ParenthesizedExpression ||
        at.parent is AwaitExpression) {
      at = at.parent!;
    }
    final parent = at.parent;
    if (parent is ExpressionStatement) {
      return bodyContextAround(parent, wildcard: true) != null;
    }
    final body = switch (parent) {
      final ExpressionFunctionBody body => body,
      final ReturnStatement statement =>
        statement.thisOrAncestorOfType<FunctionBody>(),
      _ => null,
    };
    if (body == null) return true;
    return switch (body.parent) {
      final FunctionExpression function =>
        jobContextOf(function, wildcard: true) != null ||
            waitingContext(function) != null ||
            cleanupContext(function) != null,
      final MethodDeclaration method =>
        jobContextOfMethod(method, wildcard: true) != null,
      _ => false,
    };
  }

  /// [silencesWait] for [waited]; [seen] holds the conditions and the groups
  /// held in variables already asked about. One asked again answered `false`
  /// the first time, as a `true` ends the walk, so a chain of conditions that
  /// name the ones before is taken apart once per variable.
  static bool _silences(
    Expression waited,
    bool awaited,
    Set<Object> seen, {
    required bool before,
  }) {
    final held = heldCondition(waited);
    if (held != null && !seen.add(held)) return false;
    final node = held ?? waited.unParenthesized;
    if (node is ConditionalExpression) {
      return _silences(node.thenExpression, awaited, seen, before: before) ||
          _silences(node.elseExpression, awaited, seen, before: before);
    }
    final group = heldGroupOf(node);
    if (group.isNotEmpty && seen.add(node)) {
      if (group.any((part) => _silences(part, awaited, seen, before: before))) {
        return true;
      }
    }
    if (!awaited) return false;
    final known =
        queuedBodyOf(node) != null && queueLaneOf(node) == QueueLane.own;
    final added =
        runningOf(node) != null &&
        queueLaneOf(node, byGraph: true) == QueueLane.own;
    return before ? known || added : added && !known;
  }

  /// Whether [waited] hands back what a function given by a closed name
  /// returns, and each value it returns is silenced or hands back so in
  /// turn; [seen] holds the names followed, so a ring of them ends.
  static bool _handsBack(Expression waited, Set<Element> seen) {
    var node = waited.unParenthesized;
    if (node is SimpleIdentifier) {
      final value = finalLocalValue(node)?.unParenthesized;
      if (value == null) return false;
      node = value;
    }
    final action = node is MethodInvocation && node.target != null
        ? firstPositional(node.argumentList)
        : null;
    final given = switch (node) {
      MethodInvocation() when action != null =>
        waitingContext(action) == null ? null : action.unParenthesized,
      MethodInvocation(:final methodName, target: null) => methodName,
      FunctionExpressionInvocation(:final function) => function.unParenthesized,
      _ => null,
    };
    if (given is! SimpleIdentifier) return false;
    final name = given.element;
    if (name == null || !seen.add(name)) return false;
    final functions = functionsNamed(given);
    return functions.isNotEmpty &&
        functions.every((function) {
          final values = returnedValues(function.body);
          return values.isNotEmpty &&
              values.every((value) {
                var returned = value.unParenthesized;
                if (returned is AwaitExpression) {
                  returned = returned.expression.unParenthesized;
                }
                return _silences(returned, true, {}, before: false) ||
                    _handsBack(returned, seen);
              });
        });
  }

  /// `emit`, `state` and `stateAs` of a `SoloContext`; a `state` declared
  /// again by a subtype of `SoloContext` counts too.
  @override
  bool isCheckpoint(Element member, DartType context) {
    if (!isSoloContext(context)) return false;
    if (member is GetterElement) return member.name == 'state';
    return const {'emit', 'stateAs'}.contains(member.name) &&
        isFromJobPackages(member);
  }

  /// `job(...)` of a controller, a lane or a pool makes a job that is not
  /// queued yet, and `child(...)` of a `SoloContext` a child not started yet;
  /// any other `SoloJob` is taken for one the queue starts, a type parameter
  /// bounded by `SoloJob` too.
  @override
  bool? startsLater(Expression made) {
    if (made is MethodInvocation &&
        (isSoloMember(made.methodName.element, 'Solo', 'job') ||
            isSoloMember(made.methodName.element, 'SoloContext', 'child'))) {
      return true;
    }
    return isSoloJob(_boundOf(made)) ? false : null;
  }

  /// The type of [made], a type parameter taken to its bound.
  static DartType? _boundOf(Expression made) {
    final type = made.staticType;
    final unit = made.root;
    if (type == null || unit is! CompilationUnit) return type;
    final library = unit.declaredFragment?.element;
    return library == null ? type : library.typeSystem.resolveToBound(type);
  }
}
