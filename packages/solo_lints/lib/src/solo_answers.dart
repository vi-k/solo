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
    return _silences(waited, awaited, {}, before: before, site: waited) ||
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
  ///
  /// [site] is where the wait is: the graph of the unit judges a future
  /// written elsewhere, a branch of a held condition or a future of a held
  /// group, by the function that waits for it, as `await_own_queue` does.
  /// [outer] marks the futures of a group held in another function of the
  /// job, which only the graph takes.
  static bool _silences(
    Expression waited,
    bool awaited,
    Set<Object> seen, {
    required bool before,
    required AstNode site,
    bool outer = false,
  }) {
    final held = heldCondition(waited);
    if (held != null && !seen.add(held)) return false;
    final node = held ?? waited.unParenthesized;
    if (node is ConditionalExpression) {
      return _silences(
            node.thenExpression,
            awaited,
            seen,
            before: before,
            site: site,
            outer: outer,
          ) ||
          _silences(
            node.elseExpression,
            awaited,
            seen,
            before: before,
            site: site,
            outer: outer,
          );
    }
    final group = heldGroupOf(node);
    if (group.isNotEmpty && seen.add(node)) {
      final silenced = group.any(
        (part) => _silences(
          part,
          awaited,
          seen,
          before: before,
          site: site,
          outer: true,
        ),
      );
      if (silenced) return true;
    }
    if (!awaited) return false;
    final known =
        !outer &&
        queuedBodyOf(node) != null &&
        queueLaneOf(node) == QueueLane.own;
    final added =
        runningOf(site) != null &&
        queueLaneOf(node, byGraph: true, site: site) == QueueLane.own;
    return before ? known || added : added && !known;
  }

  /// Whether [waited] hands back what a function given by a closed name
  /// returns, a condition picking such names included, and each value each
  /// of them returns is silenced or hands back so in turn. [answers] holds
  /// the names answered, so a name met again on another way is answered
  /// once, and `null` for a name still being answered, so a ring ends.
  static bool _handsBack(Expression waited, Map<Element, bool?> answers) {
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
    final names = <SimpleIdentifier>[];
    return given != null &&
        _namesPicked(given, names) &&
        names.every((name) => _nameHandsBack(name, answers));
  }

  /// Adds to [names] the names [given] is or picks by a condition; `false`
  /// when it picks anything else.
  static bool _namesPicked(Expression given, List<SimpleIdentifier> names) {
    final node = given.unParenthesized;
    if (node is SimpleIdentifier) {
      names.add(node);
      return true;
    }
    return node is ConditionalExpression &&
        _namesPicked(node.thenExpression, names) &&
        _namesPicked(node.elseExpression, names);
  }

  /// Whether each function the closed name [given] holds returns only
  /// values silenced or handing back so, as [_handsBack] asks.
  static bool _nameHandsBack(
    SimpleIdentifier given,
    Map<Element, bool?> answers,
  ) {
    final name = given.element;
    if (name == null) return false;
    if (answers.containsKey(name)) return answers[name] ?? false;
    answers[name] = null;
    final functions = functionsNamed(given);
    final answer =
        functions.isNotEmpty &&
        functions.every((function) {
          final values = returnedValues(function.body);
          return values.isNotEmpty &&
              values.every((value) {
                var returned = value.unParenthesized;
                if (returned is AwaitExpression) {
                  returned = returned.expression.unParenthesized;
                }
                return _silences(
                      returned,
                      true,
                      {},
                      before: false,
                      site: returned,
                    ) ||
                    _handsBack(returned, answers);
              });
        });
    return answers[name] = answer;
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
