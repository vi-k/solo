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
  /// The own queue of a `Solo` is silenced in any body, awaited or not, also
  /// where `await_own_queue` does not see the body queued; the own lane only
  /// awaited in a body queued in it, where `await_own_queue` reports it. A
  /// future of a group, `Future.wait([...])` or a list or a record before
  /// `.wait`, is silenced only where `await_own_queue` reports the group.
  @override
  bool silencesWait(Expression waited, {required bool awaited}) {
    final strict =
        awaited &&
        queuedBodyOf(waited) != null &&
        queueLaneOf(waited) == QueueLane.own;
    if (_inGroup(waited)) return strict;
    return ownQueueCall(waited) != null || strict;
  }

  /// Whether [waited] is an element of a list or a record: `?waited`, a
  /// branch of an `if` and the body of a `for` included.
  static bool _inGroup(Expression waited) {
    AstNode at = waited;
    while (true) {
      final parent = at.parent;
      switch (parent) {
        case ParenthesizedExpression() || NullAwareElement():
          at = parent!;
        case IfElement(:final thenElement, :final elseElement)
            when identical(thenElement, at) || identical(elseElement, at):
          at = parent;
        case ForElement(:final body) when identical(body, at):
          at = parent;
        default:
          return parent is ListLiteral || parent is RecordLiteral;
      }
    }
  }

  /// Where the body does not name its context, or the body or its cleanup
  /// returns the `done`, only a wait `await_own_queue` reports: awaited, for
  /// the own queue, the own lane or the own pool, in a body queued there.
  @override
  bool silencesOutcome(Expression waited, {required bool awaited}) =>
      awaited &&
      queuedBodyOf(waited) != null &&
      queueLaneOf(waited) == QueueLane.own;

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
