import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:async_job_lints/plugin_api.dart';

import 'context.dart';
import 'rules/ignore_failure_hides_bugs.dart';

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
  /// ([graphRunOf]). The answer is the one without the graph or the one with
  /// it where `await_own_queue` reads the wait both ways, and the one the
  /// graph adds for a `done` another function returns.
  ///
  /// A waiting call or a call of a body that hands back what a function given
  /// by its name returns, `await ctx.join(finish)` or a final variable that
  /// holds it, is silenced when each value the function returns is, or is
  /// such a call itself: `await_own_queue` reports the value.
  @override
  bool silencesWait(Expression waited, {required bool awaited}) {
    if (!awaited || nobodyWaitsAt(waited)) return false;
    return _silences(waited, {}, site: waited, inText: _readInText(waited)) ||
        _handsBack(waited, {});
  }

  /// `ignore_failure_hides_bugs` reports `ignoreFailure()` on the job of
  /// [dropped], `job.done`, where the job names the errors it expects, as that
  /// rule follows it: a method or a function that returns it, `enqueue` or
  /// `job` with `isExpectedError`, `add` of such an accumulator.
  ///
  /// The rule is asked within the unit of [dropped]: a job made in another
  /// part of its library is not followed.
  @override
  bool reportsIgnoreFailure(Expression dropped) {
    final job = switch (dropped.unParenthesized) {
      PropertyAccess(:final realTarget, :final propertyName)
          when propertyName.name == 'done' =>
        realTarget,
      _ => null,
    };
    final unit = dropped.root;
    final library = unit is CompilationUnit
        ? unit.declaredFragment?.element
        : null;
    if (job == null || library == null) return false;
    return hidesBugsWhenIgnored(
      job,
      typeSystem: library.typeSystem,
      units: [unit as CompilationUnit],
    );
  }

  /// A wait for the own queue, the own lane or the own pool, as
  /// `await_own_queue` would report it once [dropped] is awaited.
  @override
  bool waitNeverEnds(Expression dropped) =>
      silencesWait(dropped, awaited: true);

  /// Whether `await_own_queue` reads [waited] without the graph too, once it
  /// is awaited there: an `await` anywhere, and a value returned by a body, by
  /// a cleanup or an action written right there, or by a function the graph
  /// knows.
  static bool _readInText(Expression waited) {
    var parent = waited.parent;
    while (parent is ParenthesizedExpression) {
      parent = parent.parent;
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
            cleanupContext(function) != null ||
            graphRunOf(function.body) != null,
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
  /// [site] is where the wait is, which the graph of the unit judges a future
  /// written elsewhere by, as `await_own_queue` does. [inText] is whether the
  /// reading without the graph takes [waited], as there.
  static bool _silences(
    Expression waited,
    Set<Object> seen, {
    required Expression site,
    required bool inText,
  }) {
    final node = waited.unParenthesized;
    if (node is ConditionalExpression) {
      return [
        node.thenExpression,
        node.elseExpression,
      ].any((branch) => _silences(branch, seen, site: site, inText: inText));
    }
    final held = heldCondition(node);
    if (held != null) {
      final here = inText && held.inText;
      return seen.add((held.condition, here)) &&
          _silences(held.condition, seen, site: site, inText: here);
    }
    if (inText &&
            queuedBodyOf(node) != null &&
            queueLaneOf(node) == QueueLane.own ||
        ownWaitByGraph(node, site) != null) {
      return true;
    }
    // The rules of the core ask about the futures of a group themselves, but
    // only of one they see at the wait: not of one another function makes or
    // a condition picks.
    final asked = identical(node, site.unParenthesized);
    final together = asked ? const <Expression>[] : waitedTogether(node);
    final parts = [
      for (final part in together) (part, inText),
      if (together.isEmpty)
        for (final part in heldGroupOf(node)) (part, false),
    ];
    return parts.any(
      (part) =>
          seen.add(part) &&
          _silences(part.$1, seen, site: site, inText: part.$2),
    );
  }

  /// Whether [waited] hands back what a function given by a closed name or
  /// written right there returns, a condition picking such functions included,
  /// and each value each of them returns is silenced or hands back so in turn.
  /// A condition of such calls hands back when each of them does. [answers]
  /// holds the functions and the conditions answered, so one met again on
  /// another way is answered once, and `null` for one still being answered, so
  /// a ring ends.
  static bool _handsBack(Expression waited, Map<Object, bool?> answers) {
    var node = waited.unParenthesized;
    if (node is SimpleIdentifier) {
      final value = heldValue(node);
      if (value == null) return false;
      node = value;
    }
    if (node is ConditionalExpression) {
      if (answers.containsKey(node)) return answers[node] ?? false;
      answers[node] = null;
      return answers[node] =
          _handsBack(node.thenExpression, answers) &&
          _handsBack(node.elseExpression, answers);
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
    final functions = <FunctionExpression>{};
    return given != null &&
        _functionsPicked(given, functions) &&
        functions.every((function) => _returnsBack(function, answers));
  }

  /// Adds to [functions] those [given] is, names or picks by a condition,
  /// with type arguments or without; `false` when it gives anything else.
  static bool _functionsPicked(
    Expression given,
    Set<FunctionExpression> functions,
  ) {
    switch (given.unParenthesized) {
      case final FunctionExpression literal:
        functions.add(literal);
        return true;
      case final SimpleIdentifier name:
        final named = functionsNamed(name);
        functions.addAll(named);
        return named.isNotEmpty;
      case FunctionReference(:final function):
        return _functionsPicked(function, functions);
      case ConditionalExpression(:final thenExpression, :final elseExpression):
        return _functionsPicked(thenExpression, functions) &&
            _functionsPicked(elseExpression, functions);
      default:
        return false;
    }
  }

  /// Whether [function] returns only values silenced or handing back so, as
  /// [_handsBack] asks.
  static bool _returnsBack(
    FunctionExpression function,
    Map<Object, bool?> answers,
  ) {
    if (answers.containsKey(function)) return answers[function] ?? false;
    answers[function] = null;
    final values = returnedValues(function.body);
    return answers[function] =
        values.isNotEmpty &&
        values.every((value) {
          var returned = value.unParenthesized;
          if (returned is AwaitExpression) {
            returned = returned.expression.unParenthesized;
          }
          return _silences(
                returned,
                {},
                site: returned,
                inText: _readInText(returned),
              ) ||
              _handsBack(returned, answers);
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
