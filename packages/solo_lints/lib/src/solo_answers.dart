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
  /// `await_own_queue` reports that branch.
  @override
  bool silencesWait(Expression waited, {required bool awaited}) =>
      _silences(waited, awaited, {});

  /// [silencesWait] for [waited]; [seen] holds the conditions held in
  /// variables already asked about. One asked again answered `false` the
  /// first time, as a `true` ends the walk, so a chain of conditions that
  /// name the ones before is taken apart once per variable.
  static bool _silences(
    Expression waited,
    bool awaited,
    Set<ConditionalExpression> seen,
  ) {
    final held = heldCondition(waited);
    if (held != null && !seen.add(held)) return false;
    final node = held ?? waited.unParenthesized;
    if (node is ConditionalExpression) {
      return _silences(node.thenExpression, awaited, seen) ||
          _silences(node.elseExpression, awaited, seen);
    }
    return awaited &&
        queuedBodyOf(node) != null &&
        queueLaneOf(node) == QueueLane.own;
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
