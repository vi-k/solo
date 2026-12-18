import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';

import '../context.dart';
import '../plugin_on_top.dart';

/// Reports an outcome of a job that is waited for and dropped: reading
/// `done` takes the failure off its route, so nothing answers for it.
class DiscardedOutcome extends MultiAnalysisRule {
  /// The diagnostic this rule reports.
  static const LintCode code = LintCode(
    'discarded_outcome',
    "The outcome is dropped here, and reading 'done' took the failure off its "
        'route: nothing answers for a failure of this job.',
    correctionMessage:
        "Read the outcome, await 'value' to have the failure thrown, or call "
        "'ignoreFailure()' on the job if its failure is not wanted.",
    severity: DiagnosticSeverity.WARNING,
  );

  /// The diagnostic for an outcome dropped where a wait for it may never end,
  /// as [PluginOnTop.waitNeverEnds] tells: it advises no wait.
  static const LintCode noWaitCode = LintCode(
    'discarded_outcome',
    "The outcome is dropped here, and reading 'done' took the failure off its "
        'route: nothing answers for a failure of this job.',
    correctionMessage:
        "Don't read 'done', so that the failure goes its route, or call "
        "'ignoreFailure()' on the job if its failure is not wanted; a wait "
        'for the job here may never end.',
    severity: DiagnosticSeverity.WARNING,
    uniqueName: 'LintCode.discarded_outcome_no_wait',
  );

  /// The diagnostic for an outcome of a job on which the plugin on top
  /// reports `ignoreFailure()`, as [PluginOnTop.reportsIgnoreFailure] tells:
  /// it does not advise the call.
  static const LintCode keptCode = LintCode(
    'discarded_outcome',
    "The outcome is dropped here, and reading 'done' took the failure off its "
        'route: nothing answers for a failure of this job.',
    correctionMessage:
        "Read the outcome, await 'value' to have the failure thrown, or don't "
        "read 'done', so that the failure goes its route.",
    severity: DiagnosticSeverity.WARNING,
    uniqueName: 'LintCode.discarded_outcome_kept',
  );

  /// [noWaitCode] for a job on which the plugin on top reports
  /// `ignoreFailure()`: it advises neither a wait nor the call.
  static const LintCode noWaitKeptCode = LintCode(
    'discarded_outcome',
    "The outcome is dropped here, and reading 'done' took the failure off its "
        'route: nothing answers for a failure of this job.',
    correctionMessage:
        "Don't read 'done', so that the failure goes its route; a wait for the "
        'job here may never end.',
    severity: DiagnosticSeverity.WARNING,
    uniqueName: 'LintCode.discarded_outcome_no_wait_kept',
  );

  /// Creates the rule.
  ///
  /// A wait in a job body that [onTop] silences is left alone.
  DiscardedOutcome({this.onTop = const PluginOnTop()})
    : super(
        name: 'discarded_outcome',
        description:
            "An outcome of 'done' that nobody reads: the failure of the job "
            'reaches no answerer.',
      );

  /// What the plugin on top knows of the waits of its package.
  final PluginOnTop onTop;

  @override
  List<DiagnosticCode> get diagnosticCodes => const [
    code,
    noWaitCode,
    keptCode,
    noWaitKeptCode,
  ];

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Visitor(this, context);
    registry
      ..addExpressionStatement(this, visitor)
      ..addReturnStatement(this, visitor)
      ..addExpressionFunctionBody(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  final DiscardedOutcome rule;

  /// The context of the library under analysis.
  final RuleContext context;

  _Visitor(this.rule, this.context);

  @override
  void visitExpressionStatement(ExpressionStatement node) {
    var dropped = node.expression.unParenthesized;
    final awaited = dropped is AwaitExpression;
    if (dropped is AwaitExpression) {
      dropped = dropped.expression.unParenthesized;
    }
    if (!_isOutcomeFuture(dropped.staticType)) return;
    // A plugin on top may name the wait itself, where the job waits for
    // its own queue. A body that does not name its context is asked apart:
    // the nearest context around counts, a local function's own `_` too.
    // Out of any body it is asked as one that does not name its context.
    final ctx = bodyContextAround(node, wildcard: true);
    final named = ctx != null && bodyContextAround(node) == ctx;
    final silenced = named
        ? rule.onTop.silencesWait(dropped, awaited: awaited)
        : rule.onTop.silencesOutcome(dropped, awaited: awaited);
    if (silenced) return;
    if (_handsBackSilenced(dropped)) return;
    _check(dropped);
  }

  /// Whether [dropped] is a waiting call that hands back what its action,
  /// written right there, returns, `ctx.join(() => job.done)`, and a plugin
  /// on top names the wait for each value the action returns, or each is
  /// such a call itself. A condition that picks the action, `ctx.join(flag ?
  /// () => a.done : () => b.done)`, asks the same of each branch.
  bool _handsBackSilenced(Expression dropped) {
    if (dropped is! MethodInvocation) return false;
    final given = firstPositional(dropped.argumentList);
    final actions = given == null ? null : _actionsIn(given);
    if (actions == null) return false;
    return actions.every((action) {
      if (waitingContext(action) == null) return false;
      final values = returnedValues(action.body);
      return values.isNotEmpty &&
          values.every((value) {
            var returned = value.unParenthesized;
            if (returned is AwaitExpression) {
              returned = returned.expression.unParenthesized;
            }
            return rule.onTop.silencesOutcome(returned, awaited: true) ||
                _handsBackSilenced(returned);
          });
    });
  }

  /// The functions written right there that [given] is, itself or the
  /// branches of a condition, or `null` when any of it is something else.
  static List<FunctionExpression>? _actionsIn(Expression given) {
    final node = given.unParenthesized;
    if (node is FunctionExpression) return [node];
    if (node is! ConditionalExpression) return null;
    final then = _actionsIn(node.thenExpression);
    final otherwise = _actionsIn(node.elseExpression);
    return then == null || otherwise == null ? null : [...then, ...otherwise];
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    final value = node.expression;
    final body = node.thisOrAncestorOfType<FunctionBody>();
    if (value == null || body == null) return;
    _checkReturned(value, body);
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) =>
      _checkReturned(node.expression, node);

  /// Checks [value], returned from [body], when the function drops it: its
  /// return type is `void`, `Future<void>` or `FutureOr<void>`. An awaited
  /// value counts too: `() async => await job.done` drops the outcome all the
  /// same.
  void _checkReturned(Expression value, FunctionBody body) {
    var returned = value.unParenthesized;
    if (returned is AwaitExpression) {
      returned = returned.expression.unParenthesized;
    }
    if (!_isOutcomeFuture(returned.staticType)) return;
    if (!_returnTypesOf(body).any(_isVoid)) return;
    // The job awaits what its body and its cleanup return, and a waiting
    // call what its action returns: a plugin on top may name that wait
    // itself, and so where it knows another function to be one of these.
    if (rule.onTop.silencesOutcome(returned, awaited: true) ||
        ((_isBody(body) || _isAction(body) || _isCleanup(body)) &&
            _handsBackSilenced(returned))) {
      return;
    }
    _check(returned);
  }

  /// Whether [body] is the body of a job body itself, a literal or a
  /// function or method declared with a context.
  static bool _isBody(FunctionBody body) => switch (body.parent) {
    final FunctionExpression function =>
      jobContextOf(function, wildcard: true) != null,
    final MethodDeclaration method =>
      jobContextOfMethod(method, wildcard: true) != null,
    _ => false,
  };

  /// Whether [body] is the body of the action of a waiting call written
  /// right there, `ctx.join(() => job.done)`; an action given by its name is
  /// a function like any other.
  static bool _isAction(FunctionBody body) => switch (body.parent) {
    final FunctionExpression function => waitingContext(function) != null,
    _ => false,
  };

  /// Whether [body] is the body of a cleanup written right there,
  /// `ctx.onDispose(() => job.done)`, which the job awaits.
  static bool _isCleanup(FunctionBody body) => switch (body.parent) {
    final FunctionExpression function => cleanupContext(function) != null,
    _ => false,
  };

  /// Reports [dropped] unless its job is read later or told to drop its
  /// failure earlier.
  void _check(Expression dropped) {
    if (_keptByThen(dropped)) return;
    final job = _jobOf(dropped);
    if (job != null && _answeredNearby(job, dropped)) return;
    final onTop = rule.onTop;
    final noWait = _askedOfChain(dropped, onTop.waitNeverEnds);
    final units = [for (final unit in context.allUnits) unit.unit];
    final kept = _askedOfChain(
      dropped,
      (future) => onTop.reportsIgnoreFailure(future, units),
      intoActions: units,
    );
    rule.reportAtNode(
      _doneName(dropped) ?? dropped,
      diagnosticCode: switch ((noWait, kept)) {
        (true, true) => DiscardedOutcome.noWaitKeptCode,
        (true, false) => DiscardedOutcome.noWaitCode,
        (false, true) => DiscardedOutcome.keptCode,
        (false, false) => DiscardedOutcome.code,
      },
    );
  }

  /// Whether the plugin on top answers [question] with `true` about
  /// [dropped], or about a future of an outcome it goes on from, `job.done`
  /// of `job.done.whenComplete(...)`: who waits for the one waits for the
  /// other, and both are of the same job.
  ///
  /// With [intoActions], the units of the library, it goes on also into the
  /// one value each action of a waiting call may be returns, `job.done` of
  /// `ctx.join(() => job.done)`, the call handing back the outcome of that
  /// job, and into both branches of a `?:`. [seen] holds the expressions
  /// asked about, so a recursive action, one that returns `ctx.join` of
  /// itself, ends the walk.
  static bool _askedOfChain(
    Expression dropped,
    bool Function(Expression future) question, {
    Iterable<CompilationUnit>? intoActions,
    Set<Expression>? seen,
  }) {
    final asked = seen ?? <Expression>{};
    var future = dropped;
    while (true) {
      if (!asked.add(future)) return false;
      if (question(future)) return true;
      final from = future is MethodInvocation ? future.realTarget : null;
      if (from != null && _isOutcomeFuture(from.staticType)) {
        future = from.unParenthesized;
        continue;
      }
      if (intoActions == null) return false;
      final next = future is ConditionalExpression
          ? [future.thenExpression, future.elseExpression]
          : _returnedByActions(future, intoActions);
      return next.any(
        (value) => _askedOfChain(
          _unAwaited(value),
          question,
          intoActions: intoActions,
          seen: asked,
        ),
      );
    }
  }

  /// [node] without the parentheses and the `await` around it.
  static Expression _unAwaited(Expression node) {
    var at = node.unParenthesized;
    while (at is AwaitExpression) {
      at = at.expression.unParenthesized;
    }
    return at;
  }

  /// The one value the action written right there of the waiting call
  /// [node] returns, `job.done` of `ctx.join(() => job.done)`.
  static Expression? _returnedByAction(Expression node) {
    final argument = _actionOf(node);
    final action = argument == null ? null : functionOf(argument);
    if (action == null) return null;
    final values = returnedValues(action.body);
    return values.length == 1 ? values.single.unParenthesized : null;
  }

  /// The action given to the waiting call [node] of a context.
  static Expression? _actionOf(Expression node) {
    if (node is! MethodInvocation) return null;
    final ctx = contextNamed(node.realTarget);
    if (ctx == null || !callsOn(node, ctx, waitingCalls)) return null;
    return firstPositional(node.argumentList)?.unParenthesized;
  }

  /// The values the actions the waiting call [node] may run return, one for
  /// each action that returns one alone: an action written right there or
  /// given by the name of a local function, of a method or of a function
  /// of [units], or each branch of a `?:` that picks among such.
  static List<Expression> _returnedByActions(
    Expression node,
    Iterable<CompilationUnit> units,
  ) {
    final found = <Expression>[];
    void take(Expression action) {
      if (action is ConditionalExpression) {
        take(action.thenExpression.unParenthesized);
        take(action.elseExpression.unParenthesized);
        return;
      }
      final body = functionOf(action)?.body ?? _bodyNamed(action, units);
      if (body == null) return;
      final values = returnedValues(body);
      if (values.length == 1) found.add(values.single);
    }

    final action = _actionOf(node);
    if (action != null) take(action);
    return found;
  }

  /// The body of the method or the function of [units] [name] tears off.
  static FunctionBody? _bodyNamed(
    Expression name,
    Iterable<CompilationUnit> units,
  ) {
    final element = switch (name) {
      SimpleIdentifier() => name.element,
      PrefixedIdentifier() => name.identifier.element,
      PropertyAccess() => name.propertyName.element,
      _ => null,
    };
    if (element is! MethodElement && element is! TopLevelFunctionElement) {
      return null;
    }
    final finder = _BodyOf(element!.baseElement);
    for (final unit in units) {
      unit.accept(finder);
      if (finder.found != null) return finder.found;
    }
    return null;
  }

  /// Whether [dropped] is `then` on a future of an outcome whose callback
  /// reads the outcome: names its parameter anywhere but as the whole value
  /// it returns, `(o) => kept = o` or `(o) => record(o)`. A callback that
  /// hands the outcome back unread, `(o) => o`, drops it with the future.
  static bool _keptByThen(Expression dropped) {
    if (dropped is! MethodInvocation || dropped.methodName.name != 'then') {
      return false;
    }
    if (!_isOutcomeFuture(dropped.realTarget?.staticType)) return false;
    final callback = firstPositional(dropped.argumentList)?.unParenthesized;
    if (callback is! FunctionExpression) return false;
    final parameters = callback.parameters?.parameters;
    if (parameters == null || parameters.isEmpty) return false;
    final outcome = parameters.first.declaredFragment?.element;
    if (outcome == null) return false;
    final handedBack = {
      for (final value in returnedValues(callback.body)) value.unParenthesized,
    };
    final reads = _Reads(outcome, handedBack);
    callback.body.accept(reads);
    return reads.found;
  }

  /// Whether the scope of [job] reads its outcome after [dropped] or calls
  /// `ignoreFailure()` on it before.
  static bool _answeredNearby(Element job, Expression dropped) {
    final scope = _scopeOf(job, dropped);
    if (scope == null) return false;
    final uses = _Uses(job, dropped);
    scope.accept(uses);
    return uses.answered;
  }

  /// The innermost function around [node] that declares [job].
  static AstNode? _scopeOf(Element job, AstNode node) {
    for (var at = node.parent; at != null; at = at.parent) {
      if (at is! FunctionBody) continue;
      final function = at.parent;
      if (function == null) continue;
      final finder = _Declaration(job);
      function.accept(finder);
      if (finder.found) return function;
    }
    return null;
  }

  /// The local variable or parameter whose `done` [dropped] reads, directly
  /// or as the action of a waiting call.
  static Element? _jobOf(Expression dropped) {
    final direct = _receiverOfDone(dropped);
    if (direct != null) return direct;
    final returned = _returnedByAction(dropped);
    return returned == null ? null : _receiverOfDone(returned);
  }

  /// The local variable or parameter [node] reads `done` of.
  static Element? _receiverOfDone(Expression node) {
    final target = switch (node) {
      PrefixedIdentifier(:final prefix, :final identifier)
          when identifier.name == 'done' =>
        prefix,
      PropertyAccess(:final propertyName) when propertyName.name == 'done' =>
        node.realTarget.unParenthesized,
      _ => null,
    };
    if (target is! SimpleIdentifier) return null;
    final element = target.element;
    return element is LocalVariableElement || element is FormalParameterElement
        ? element
        : null;
  }

  /// The name `done` when [node] ends with it.
  static SimpleIdentifier? _doneName(Expression node) => switch (node) {
    PrefixedIdentifier(:final identifier) when identifier.name == 'done' =>
      identifier,
    PropertyAccess(:final propertyName) when propertyName.name == 'done' =>
      propertyName,
    _ => null,
  };

  /// The return types the function of [body] has: its own, and the one the
  /// parameter it is passed to, or the variable it initializes or is
  /// assigned to, expects.
  static Iterable<DartType> _returnTypesOf(FunctionBody body) sync* {
    final function = body.parent;
    if (function is FunctionExpression) {
      final type = function.staticType;
      if (type is FunctionType) yield type.returnType;
      final slot = _slotOf(function);
      for (final expected in [
        slot.correspondingParameter?.type,
        _namedParameterType(slot),
        _variableType(slot),
        _assignedType(slot),
      ]) {
        if (expected is FunctionType) yield expected.returnType;
      }
    } else if (function is MethodDeclaration) {
      final type = function.declaredFragment?.element.returnType;
      if (type != null) yield type;
    }
  }

  /// The expression whose place decides the type [function] is expected to
  /// have: [function] itself, or the parentheses, the branch of `?:` or the
  /// operand of `??` around it.
  static Expression _slotOf(FunctionExpression function) {
    Expression slot = function;
    while (true) {
      final parent = slot.parent;
      if (parent is! Expression) return slot;
      final passes = switch (parent) {
        ParenthesizedExpression() => true,
        ConditionalExpression(:final condition) => condition != slot,
        BinaryExpression(:final operator) =>
          operator.type == TokenType.QUESTION_QUESTION,
        _ => false,
      };
      if (!passes) return slot;
      slot = parent;
    }
  }

  /// The type of the named parameter [slot] is passed to.
  ///
  /// A named argument has no `correspondingParameter` on its value, and its
  /// own node is `NamedExpression` in analyzer 12 and `NamedArgument` later,
  /// so the parameter is found by name in the type of the invocation: of the
  /// constructor for `super(...)`, `this(...)` and `.new(...)`, whose
  /// invocation has no type of its own.
  static DartType? _namedParameterType(Expression slot) {
    final argument = slot.parent;
    if (argument == null) return null;
    final name = argumentName(argument);
    final list = argument.parent;
    if (name == null || list is! ArgumentList) return null;
    final invoked = switch (list.parent) {
      ConstructorReferenceNode(:final element) => element?.type,
      InvocationExpression(:final staticInvokeType) => staticInvokeType,
      InstanceCreationExpression(:final constructorName) =>
        constructorName.element?.type,
      _ => null,
    };
    if (invoked is! FunctionType) return null;
    for (final parameter in invoked.formalParameters) {
      if (parameter.isNamed && parameter.name == name) return parameter.type;
    }
    return null;
  }

  /// The declared type of the variable [slot] initializes.
  static DartType? _variableType(Expression slot) {
    final variable = slot.parent;
    return variable is VariableDeclaration
        ? variable.declaredFragment?.element.type
        : null;
  }

  /// The type of what [slot] is assigned to with `=` or `??=`.
  static DartType? _assignedType(Expression slot) {
    final assignment = slot.parent;
    if (assignment is! AssignmentExpression ||
        assignment.rightHandSide != slot) {
      return null;
    }
    return switch (assignment.operator.type) {
      TokenType.EQ || TokenType.QUESTION_QUESTION_EQ => assignment.writeType,
      _ => null,
    };
  }

  /// Whether [type] is `void`, `Future<void>` or `FutureOr<void>`.
  static bool _isVoid(DartType type) {
    if (type is VoidType) return true;
    return type is InterfaceType &&
        (type.isDartAsyncFuture || type.isDartAsyncFutureOr) &&
        type.typeArguments.single is VoidType;
  }

  /// Whether [type] is a `Future` of `Outcome` of async_job.
  static bool _isOutcomeFuture(DartType? type) {
    if (type is! InterfaceType || !type.isDartAsyncFuture) return false;
    final value = type.typeArguments.single;
    return value is InterfaceType && isCoreClass(value.element, 'Outcome');
  }
}

/// Finds the declaration of a local variable or parameter.
/// Looks for the body of the method or the function [element].
class _BodyOf extends RecursiveAstVisitor<void> {
  final Element element;

  FunctionBody? found;

  _BodyOf(this.element);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.declaredFragment?.element == element) {
      found = node.functionExpression.body;
    }
    if (found == null) super.visitFunctionDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.declaredFragment?.element == element) found = node.body;
    if (found == null) super.visitMethodDeclaration(node);
  }
}

class _Declaration extends RecursiveAstVisitor<void> {
  final Element element;

  bool found = false;

  _Declaration(this.element);

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element == element) found = true;
    super.visitVariableDeclaration(node);
  }

  // analyzer 12 and 14 name the node of a parameter differently, so the
  // list is visited instead.
  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final parameter in node.parameters) {
      if (parameter.declaredFragment?.element == element) found = true;
    }
    super.visitFormalParameterList(node);
  }
}

/// Looks for an answer to the failure of a job around the dropped outcome:
/// a read of `outcome`, `value` or `done` after it, or `ignoreFailure()`
/// before it, as a call or in a cascade of the declaration.
class _Uses extends RecursiveAstVisitor<void> {
  final Element job;

  final Expression dropped;

  bool answered = false;

  _Uses(this.job, this.dropped);

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final value = node.initializer;
    if (node.declaredFragment?.element == job &&
        value is CascadeExpression &&
        value.cascadeSections.any(_isIgnoreFailure)) {
      answered = true;
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element != job) return;
    final member = _memberOn(node);
    if (member == null) return;
    if (member == 'ignoreFailure' && node.offset < dropped.offset) {
      answered = true;
    }
    if (const {'outcome', 'value', 'done'}.contains(member) &&
        node.offset >= dropped.end) {
      answered = true;
    }
  }

  static bool _isIgnoreFailure(Expression section) =>
      section is MethodInvocation &&
      section.methodName.name == 'ignoreFailure' &&
      isFromJobPackages(section.methodName.element);

  /// The member read or called on [node], if [node] is the target.
  static String? _memberOn(SimpleIdentifier node) => switch (node.parent) {
    PrefixedIdentifier(:final prefix, :final identifier) when prefix == node =>
      identifier.name,
    PropertyAccess(:final target, :final propertyName) when target == node =>
      propertyName.name,
    MethodInvocation(:final target, :final methodName) when target == node =>
      methodName.name,
    _ => null,
  };
}

/// Finds a read of [element] other than one of [skipped].
class _Reads extends RecursiveAstVisitor<void> {
  final Element element;

  final Set<Expression> skipped;

  bool found = false;

  _Reads(this.element, this.skipped);

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element == element && !skipped.contains(node)) found = true;
  }
}
