import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_provider.dart';
import 'package:analyzer/error/error.dart';
import 'package:async_job_lints/plugin_api.dart';

import '../context.dart';

/// Reports a job of a controller that waits for a job of the same
/// controller's queue or of the lane or the pool the job runs in, or for its
/// `close` or `cancelAll`.
class AwaitOwnQueue extends MultiAnalysisRule {
  /// The diagnostic for a wait for the queue of a `Solo`, and for `close`
  /// or `cancelAll` of any controller.
  static const LintCode code = LintCode(
    'await_own_queue',
    "'{0}' waits for the running job, and the running job waits for '{0}'.",
    correctionMessage:
        "Run the job with 'ctx.run' instead of the queue; don't wait for "
        "'close' or 'cancelAll' from a job.",
    severity: DiagnosticSeverity.WARNING,
  );

  /// The diagnostic for a wait for the lane of a `SoloLanes` the job runs
  /// in.
  static const LintCode laneCode = LintCode(
    'await_own_queue',
    "'{0}' waits for the running job of the lane '{1}', and the running job "
        "waits for '{0}'.",
    correctionMessage:
        "Run the job with 'ctx.run' instead of the lane, or queue it in "
        'another lane.',
    severity: DiagnosticSeverity.WARNING,
    uniqueName: 'LintCode.await_own_queue_lane',
  );

  /// The diagnostic for a wait for the pool of a `SoloLanes` the job runs
  /// in.
  static const LintCode poolCode = LintCode(
    'await_own_queue',
    "'{0}' waits for a job of the pool '{1}' this job runs in: a job of the "
        'same key never starts while this one runs, and with every place '
        'taken no job of the pool does.',
    correctionMessage:
        "Run the job with 'ctx.run' instead of the pool, or queue it in "
        'another lane or pool.',
    severity: DiagnosticSeverity.WARNING,
    uniqueName: 'LintCode.await_own_queue_pool',
  );

  /// The diagnostic for a wait for the own queue, lane or pool in a cleanup
  /// of the job, which the job waits for and where `ctx.run` is refused.
  static const LintCode cleanupCode = LintCode(
    'await_own_queue',
    "'{0}' waits for the running job, and the running job waits for this "
        "cleanup, which waits for '{0}'.",
    correctionMessage:
        "Don't wait for '{0}' in a cleanup: start it there without waiting "
        "for it, or run it with 'ctx.run' before the body ends.",
    severity: DiagnosticSeverity.WARNING,
    uniqueName: 'LintCode.await_own_queue_cleanup',
  );

  /// Creates the rule.
  AwaitOwnQueue()
    : super(
        name: 'await_own_queue',
        description:
            "A job that waits for its own controller's queue or lane waits "
            'for itself.',
      );

  /// How many futures of groups the rule has taken apart, the waits
  /// themselves included: a test reads it to see that a group named again
  /// is not taken apart again.
  int steps = 0;

  @override
  List<DiagnosticCode> get diagnosticCodes => const [
    code,
    laneCode,
    poolCode,
    cleanupCode,
  ];

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Visitor(this, context);
    registry
      ..addAwaitExpression(this, visitor)
      ..addFunctionExpression(this, visitor)
      ..addMethodDeclaration(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final AwaitOwnQueue rule;

  _Visitor(this.rule, this.context);

  final RuleContext context;

  @override
  void visitAwaitExpression(AwaitExpression node) => _check(node.expression);

  /// A job body, the action of a waiting call and a cleanup are waited for
  /// through what they return: the job waits for its cleanup too. So is a
  /// function the graph of the unit shows to run in the queue, at each of
  /// its places.
  @override
  void visitFunctionExpression(FunctionExpression node) {
    if (waitingContext(node) == null &&
        cleanupContext(node) == null &&
        jobContextOf(node, wildcard: true) == null &&
        graphRunOf(node.body) == null) {
      return;
    }
    _waitedReturns(node, node.body).forEach(_check);
  }

  /// A job body written as a method too.
  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (jobContextOfMethod(node, wildcard: true, assigned: true) == null) {
      return;
    }
    _waitedReturns(node, node.body).forEach(_check);
  }

  /// The values [function] returns that its job waits for. An async body
  /// whose value is a future, `Future<Future<int>> step(...) async`, waits
  /// for a returned value only when it is a future of that value, as Dart
  /// does: a returned `Future<int>` is the value itself. Taken so only for
  /// a body given to `enqueue`, as [valueLeavesTheQueue] tells: a parent may
  /// wait for the value of a child. Each branch of a condition is taken by
  /// its own type.
  Iterable<Expression> _waitedReturns(AstNode function, FunctionBody body) {
    final values = returnedValues(body);
    final returned = switch (function) {
      FunctionExpression() => function.declaredFragment?.element.returnType,
      MethodDeclaration() => function.declaredFragment?.element.returnType,
      _ => null,
    };
    final value = _valueOf(returned);
    if (!body.isAsynchronous ||
        body.isGenerator ||
        !_isFuture(returned) ||
        !_isFuture(value) ||
        !valueLeavesTheQueue(function)) {
      return values;
    }
    final lowest = _Lowest(context.typeProvider);
    final waited = context.typeProvider.futureType(value!);
    return [
      for (final returnedValue in values)
        for (final branch in _branches(returnedValue))
          if (_mayBe(branch.staticType, waited, lowest)) branch,
    ];
  }

  /// [value] or, for a condition, each branch of it.
  static Iterable<Expression> _branches(Expression value) sync* {
    final node = value.unParenthesized;
    if (node is ConditionalExpression) {
      yield* _branches(node.thenExpression);
      yield* _branches(node.elseExpression);
    } else {
      yield node;
    }
  }

  /// Whether a value of [type] may be a [waited] future at run time: its
  /// type is one, `Future<Never>` included, or a type above it says
  /// nothing, `Future<Object>` or `dynamic`. A type parameter in [type] is
  /// taken as the lowest type it may stand for, as [_Lowest] puts it:
  /// `Future<T>` may be one, `List<T>` and `Future<T?>` may not.
  bool _mayBe(DartType? type, DartType waited, _Lowest lowest) {
    if (type == null || type is DynamicType) return true;
    final least = lowest.of(type);
    final types = context.typeSystem;
    return types.isSubtypeOf(least, waited) || types.isSubtypeOf(waited, least);
  }

  static bool _isFuture(DartType? type) =>
      type is InterfaceType && type.isDartAsyncFuture;

  static DartType? _valueOf(DartType? future) =>
      future is InterfaceType ? future.typeArguments.firstOrNull : null;

  void _check(Expression waited) {
    final node = waited.unParenthesized;
    _checkIn(_Wait(node), node, held: false, inText: true);
  }

  /// Checks [node], waited for at [wait] directly or, [held], as a branch of a
  /// condition or a part of a group held in a variable; [inText] while the
  /// reading without the graph of the unit takes it: a condition or a group
  /// made elsewhere only the graph does.
  void _checkIn(
    _Wait wait,
    Expression node, {
    required bool held,
    required bool inText,
  }) {
    rule.steps++;
    // A condition waits for the branch it takes: each of them is waited for.
    // One held in a variable is reported at the wait, once.
    if (node is ConditionalExpression) {
      for (final branch in [node.thenExpression, node.elseExpression]) {
        _checkIn(wait, branch.unParenthesized, held: held, inText: inText);
      }
      return;
    }
    // A condition held in a variable is taken apart once per wait: a chain
    // of them naming the ones before is not walked anew at each name.
    final picked = heldCondition(node);
    if (picked != null) {
      final here = inText && picked.inText;
      if (wait.taken.add((picked.condition, here))) {
        _checkIn(wait, picked.condition, held: true, inText: here);
      }
      return;
    }
    // Futures waited for together: each of them is waited for. A group held
    // in a variable gives futures outside [node], reported at the wait once;
    // a variable named again is taken apart once.
    final together = waitedTogether(node);
    for (final (parts, here) in [
      (together, inText),
      if (together.isEmpty) (heldGroupOf(node), false),
    ]) {
      for (final part in parts) {
        final inside = part.offset >= node.offset && part.end <= node.end;
        final through = held || !inside;
        final key = part is SimpleIdentifier ? part.element ?? part : part;
        if (through && !wait.taken.add((key, here))) continue;
        _checkIn(wait, part.unParenthesized, held: through, inText: here);
      }
    }
    if (held && wait.reported) return;
    _report(wait, node, held: held, inText: inText);
  }

  /// Reports [node] where the reading without the graph of the unit does,
  /// as before it, or where the graph finds a wait for the own queue in it.
  void _report(
    _Wait wait,
    Expression node, {
    required bool held,
    required bool inText,
  }) {
    var found = inText ? _ownWaitInText(node) : null;
    if (found == null) {
      final added = ownWaitByGraph(node, wait.at);
      if (added == null) return;
      found = (
        queued: added.queued,
        lane: added.run.lane,
        inCleanup: added.run.cleanup,
      );
    }
    if (nobodyWaitsAt(wait.at)) return;
    final (:queued, :lane, :inCleanup) = found;
    final call = queued.call;
    // A job made here and queued by `enqueueJob` waits in the queue by that.
    final name = queued.held && makesTheJob(call)
        ? 'enqueueJob'
        : call.methodName.name;
    // A job held in a variable is reported at the wait, not at the call
    // that made it lines before; so is a group held in one, once.
    final at = held ? wait.at : (queued.held ? node : call);
    if (held) wait.reported = true;
    // A cleanup takes no child: the advice to run the job with ctx.run
    // there would trade the deadlock for a StateError.
    if (inCleanup) {
      rule.reportAtNode(
        at,
        diagnosticCode: AwaitOwnQueue.cleanupCode,
        arguments: [name],
      );
      return;
    }
    // close and cancelAll wait for every lane, not only for this one.
    if (lane == null || !queued.job) {
      rule.reportAtNode(
        at,
        diagnosticCode: AwaitOwnQueue.code,
        arguments: [name],
      );
    } else {
      // A pool waits for its key or a free place rather than for one
      // running job, and says so. The declaration tells a pool, since a
      // field typed SoloQueueOwner holds a lane or a pool alike.
      final pool = isPoolField(lane, node);
      rule.reportAtNode(
        at,
        diagnosticCode: pool ? AwaitOwnQueue.poolCode : AwaitOwnQueue.laneCode,
        arguments: [name, lane.displayName],
      );
    }
  }
}

/// The wait for the own queue, the own lane or the own pool [node] is in the
/// body it is written in, told without the graph of the unit.
({QueueWait queued, Element? lane, bool inCleanup})? _ownWaitInText(
  Expression node,
) {
  if (queueLaneOf(node) != QueueLane.own) return null;
  final body = queuedBodyOf(node);
  final queued = body == null ? null : queueWaitOf(node);
  return queued == null
      ? null
      : (queued: queued, lane: body!.lane, inCleanup: _inCleanup(node));
}

/// Whether [node] is in a cleanup of the job whose body is around it: in a
/// function given to `onDispose`, `onDiscard`, `dispose:` or `discard:`
/// before the body, an action of a waiting call in between included.
bool _inCleanup(AstNode node) {
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) return false;
    if (at is! FunctionExpression) continue;
    if (jobContextOf(at, wildcard: true) != null) return false;
    if (cleanupContext(at) != null) return true;
  }
  return false;
}

/// One wait the rule checks: the expression waited for, where a group held in
/// a variable is reported, and what of such groups has been taken apart.
class _Wait {
  final Expression at;

  /// The variables and futures of groups held in variables, and the
  /// conditions held in variables, taken apart for this wait, each with
  /// whether the reading without the graph of the unit took it.
  final taken = <Object>{};

  /// Whether a future of such a group has been reported at [at].
  bool reported = false;

  _Wait(this.at);
}

/// A type with each type parameter in it put as the lowest type it may stand
/// for, whatever its bound: `Never` for `T`, `Null` for `T?`.
///
/// The bounds are not read, and a type object met again is not walked
/// again, so the work is linear in the distinct types written, however
/// `Map<D, D>` nests.
class _Lowest {
  _Lowest(this._types);

  final TypeProvider _types;
  final Map<DartType, DartType> _done = Map.identity();

  DartType of(DartType type) => _done[type] ??= switch (type) {
    TypeParameterType() =>
      type.nullabilitySuffix == NullabilitySuffix.none
          ? _types.neverType
          : _types.nullType,
    InterfaceType(:final element, :final typeArguments)
        when typeArguments.isNotEmpty =>
      element.instantiate(
        typeArguments: [for (final argument in typeArguments) of(argument)],
        nullabilitySuffix: type.nullabilitySuffix,
      ),
    _ => type,
  };
}
