/// Recognizers for the shapes of async_job in a syntax tree.
///
/// The plugin does not depend on async_job: a type is recognized by its name
/// and the library it comes from, so a renamed class leaves a rule silent
/// rather than wrong.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';

import 'plugin_on_top.dart';

const _asyncJob = 'package:async_job/';
const _solo = 'package:solo/';

/// The members of `JobContext` that throw the job's `Cancelled` once the job
/// has accepted one.
const coreCheckpoints = {
  'check',
  'join',
  'abandonable',
  'wait',
  'uncancellable',
  'pause',
  'run',
  'runAll',
};

/// The waiting calls whose `dispose:` and `discard:` take a cleanup.
const releasingCalls = {'join', 'abandonable', 'wait', 'run'};

/// The calls on a context whose action the body waits for.
const waitingCalls = {'join', 'abandonable', 'wait', 'uncancellable'};

/// Whether [element] comes from a library of async_job or solo.
///
/// The context of solo declares `each`, `child` and other members of
/// `JobContext` again, so a member of a context counts from either package.
bool isFromJobPackages(Element? element) {
  final uri = element?.library?.uri.toString();
  if (uri == null) return false;
  return uri.startsWith(_asyncJob) || uri.startsWith(_solo);
}

bool _named(InterfaceElement element, String name, String package) =>
    element.name == name &&
    (element.library.uri.toString().startsWith(package));

/// Whether [type] is the class [name] of [package] or one of its subtypes.
bool _isA(DartType? type, String name, String package) {
  if (type is! InterfaceType) return false;
  return _named(type.element, name, package) ||
      type.allSupertypes.any((t) => _named(t.element, name, package));
}

/// Whether [type] is the class [name] of the package [package] or one of its
/// subtypes.
///
/// A `?` on [type] does not matter. A type parameter is neither, whatever its
/// bound: for `T extends Job<int>` the answer is `false`.
bool isTypeFrom(DartType? type, String name, String package) =>
    _isA(type, name, 'package:$package/');

/// Whether [type] is `JobContext` of async_job or one of its subtypes.
bool isJobContext(DartType? type) => _isA(type, 'JobContext', _asyncJob);

/// Whether [type] is `Job` of async_job or one of its subtypes.
bool isJob(DartType? type) => _isA(type, 'Job', _asyncJob);

/// Whether [type] is a job that does not run until it is started: `ChildJob`
/// of async_job or a subtype.
bool isDeferredJob(DartType? type) => _isA(type, 'ChildJob', _asyncJob);

/// Whether [element] is the class [name] declared in async_job.
bool isCoreClass(Element? element, String name) =>
    element is InterfaceElement && _named(element, name, _asyncJob);

/// Whether [element] is the class [name] declared in `dart:core`.
bool isDartCoreClass(Element? element, String name) =>
    element is InterfaceElement &&
    element.name == name &&
    element.library.uri.toString() == 'dart:core';

/// Whether a catch clause on [type] takes `Cancelled`, which is an
/// `Outcome<Never>` and an `Exception`.
bool takesCancelled(DartType? type) {
  if (type == null || type is DynamicType) return true;
  final element = type.element;
  return isDartCoreClass(element, 'Object') ||
      isDartCoreClass(element, 'Exception') ||
      isCoreClass(element, 'Outcome');
}

/// The context of [node] when it is a job body: its first parameter, if that
/// is typed `JobContext` or a subtype.
FormalParameterElement? jobContextOf(FunctionExpression node) =>
    _contextIn(node.parameters);

/// The context of [node] when it is a method that is a job body: its first
/// parameter, if that is typed `JobContext` or a subtype.
///
/// An instance method, a static one and one of an extension count alike, as a
/// function declared at the top level does for [jobContextOf]. A method whose
/// context may be `null` is not a body: a body is always handed one.
FormalParameterElement? jobContextOfMethod(MethodDeclaration node) {
  final ctx = _contextIn(node.parameters);
  return ctx != null && !isNullable(ctx.type) ? ctx : null;
}

/// Whether [type] admits `null` by its `?`.
bool isNullable(DartType type) =>
    type.nullabilitySuffix == NullabilitySuffix.question;

FormalParameterElement? _contextIn(FormalParameterList? list) {
  final parameters = list?.parameters;
  if (parameters == null || parameters.isEmpty) return null;
  // A wildcard names no context: nothing in the body can call on it.
  if (parameters.first.name?.lexeme == '_') return null;
  final element = parameters.first.declaredFragment?.element;
  return isJobContext(element?.type) ? element : null;
}

/// The context [target] names: the element of a simple identifier typed
/// `JobContext` or a subtype, otherwise `null`.
///
/// A final local variable that holds another name of a context,
/// `final own = child;`, names that context.
Element? contextNamed(Expression? target) {
  if (target is! SimpleIdentifier || !isJobContext(target.staticType)) {
    return null;
  }
  var element = target.element;
  // A chain of synonyms ends in a parameter; the bound keeps a cycle in
  // broken code from looping.
  for (var hops = 0; hops < 8; hops++) {
    if (element is! LocalVariableElement || !element.isFinal) break;
    final value = _initializerOf(element, target.root)?.unParenthesized;
    if (value is! SimpleIdentifier || !isJobContext(value.staticType)) break;
    element = value.element;
  }
  return element;
}

/// The initializer of the local variable [variable], declared in [root].
Expression? _initializerOf(LocalVariableElement variable, AstNode root) {
  final finder = _InitializerFinder(variable);
  root.accept(finder);
  return finder.found;
}

class _InitializerFinder extends RecursiveAstVisitor<void> {
  final Element variable;

  VariableDeclaration? declaration;

  Expression? get found => declaration?.initializer;

  _InitializerFinder(this.variable);

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element == variable) {
      declaration = node;
      return;
    }
    super.visitVariableDeclaration(node);
  }
}

/// Whether [node] calls a member of async_job or solo named one of [names] on
/// the context [ctx].
bool callsOn(MethodInvocation node, Element ctx, Set<String> names) =>
    names.contains(node.methodName.name) &&
    contextNamed(node.realTarget) == ctx &&
    isFromJobPackages(node.methodName.element);

/// Whether [node] calls on [ctx], typed [type], a method [onTop] takes for a
/// checkpoint.
bool callsAddedCheckpoint(
  MethodInvocation node,
  Element ctx,
  DartType? type,
  PluginOnTop onTop,
) {
  final member = node.methodName.element;
  return member != null &&
      type != null &&
      contextNamed(node.realTarget) == ctx &&
      onTop.isCheckpoint(member, type);
}

/// The name of the getter [node] names on [ctx], when [onTop] takes that
/// getter for a checkpoint; otherwise `null`.
///
/// Where the property is written, `ctx.state++` or `ctx.state = 1`, the name
/// resolves to a setter or to nothing, and the getter is looked up by it.
String? checkpointRead(AstNode node, Element ctx, PluginOnTop onTop) {
  final (target, name) = switch (node) {
    PrefixedIdentifier(:final prefix, :final identifier) => (
      prefix,
      identifier,
    ),
    PropertyAccess(:final realTarget, :final propertyName) => (
      realTarget,
      propertyName,
    ),
    _ => (null, null),
  };
  final type = target?.staticType;
  if (type is! InterfaceType || contextNamed(target) != ctx) return null;
  final library = ctx.library;
  final getter = switch (name?.element) {
    final GetterElement read => read,
    _ when name != null && library != null => type.lookUpGetter(
      name.name,
      library,
    ),
    _ => null,
  };
  return getter != null && onTop.isCheckpoint(getter, type)
      ? getter.name
      : null;
}

/// Whether [expression], with any `await` and parentheses taken off, is a
/// checkpoint on [ctx]: a call of one of [coreCheckpoints], or a method or a
/// getter [onTop] takes for one.
bool isCheckpoint(Expression expression, Element ctx, PluginOnTop onTop) {
  var node = expression.unParenthesized;
  if (node is AwaitExpression) node = node.expression.unParenthesized;
  if (node is! MethodInvocation) {
    return checkpointRead(node, ctx, onTop) != null;
  }
  // The type the body declares, not one an `is` narrowed it to.
  final type = ctx is VariableElement ? ctx.type : null;
  return callsOn(node, ctx, coreCheckpoints) ||
      callsAddedCheckpoint(node, ctx, type, onTop);
}

// analyzer 12 calls a named argument `NamedExpression`, analyzer 13 and
// later `NamedArgument`, and only the later ones type the list of arguments
// as `Argument`. The plugin supports both, so it names neither: a positional
// argument is an `Expression` in both, and a named one is told by its tokens.

/// The name of [argument] in an [ArgumentList] when it is named, otherwise
/// `null`.
String? argumentName(AstNode argument) {
  final name = argument.beginToken;
  final colon = name.next;
  return name.isIdentifier && colon != null && colon.type == TokenType.COLON
      ? name.lexeme
      : null;
}

/// The value of [argument] in an [ArgumentList], named or positional.
Expression argumentValue(AstNode argument) => argumentName(argument) == null
    ? argument as Expression
    : argument.childEntities.whereType<Expression>().last;

/// The value of the first positional argument of [list], if there is one.
Expression? firstPositional(ArgumentList list) {
  for (final AstNode argument in list.arguments) {
    if (argumentName(argument) == null) return argument as Expression;
  }
  return null;
}

/// The value of the argument [name] of [list], if it is given.
Expression? namedValue(ArgumentList list, String name) {
  for (final AstNode argument in list.arguments) {
    if (argumentName(argument) == name) return argumentValue(argument);
  }
  return null;
}

/// The context [node] is registered as cleanup on, if it is one.
///
/// A cleanup is the function passed to `ctx.onDispose` or `ctx.onDiscard`, or
/// the `dispose:` or `discard:` argument of `ctx.join`, `ctx.abandonable`,
/// `ctx.wait` and `ctx.run`.
Element? cleanupContext(Expression node) {
  final parent = node.parent;
  final argument = parent is ArgumentList ? node : parent;
  final list = argument?.parent;
  if (argument == null || list is! ArgumentList) return null;
  final call = list.parent;
  if (call is! MethodInvocation) return null;
  final ctx = contextNamed(call.realTarget);
  if (ctx == null || !isFromJobPackages(call.methodName.element)) return null;
  final name = call.methodName.name;
  final label = argumentName(argument);
  if (label == null) {
    return firstPositional(list) == node &&
            (name == 'onDispose' || name == 'onDiscard')
        ? ctx
        : null;
  }
  return (label == 'dispose' || label == 'discard') &&
          releasingCalls.contains(name)
      ? ctx
      : null;
}

/// The context of the waiting call whose action [node] is, otherwise `null`.
Element? waitingContext(FunctionExpression node) {
  final list = node.parent;
  if (list is! ArgumentList || firstPositional(list) != node) return null;
  final call = list.parent;
  if (call is! MethodInvocation) return null;
  final ctx = contextNamed(call.realTarget);
  if (ctx == null || !callsOn(call, ctx, waitingCalls)) return null;
  return ctx;
}

/// The context of the job body around [node], unless [node] is in a cleanup,
/// where a checkpoint throws `StateError`, or in a function that runs on its
/// own: unattended work, a listener, a timer.
Element? bodyContextAround(AstNode node) {
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) return jobContextOfMethod(at);
    if (at is! FunctionExpression) continue;
    if (cleanupContext(at) != null) return null;
    final ctx = jobContextOf(at);
    if (ctx != null) return ctx;
    // A local function runs when the body calls it, and the action of a
    // waiting call while the body waits for it.
    if (at.parent is! FunctionDeclaration && waitingContext(at) == null) {
      return null;
    }
  }
  return null;
}

/// The function [argument] stands for: a literal, the declaration of the
/// local function it names or the literal a final local variable it names
/// holds; `null` for anything else.
FunctionExpression? functionOf(Expression argument) {
  final node = argument.unParenthesized;
  if (node is FunctionExpression) return node;
  if (node is! SimpleIdentifier) return null;
  final element = node.element;
  final named =
      element is LocalFunctionElement ||
      (element is LocalVariableElement && element.isFinal);
  if (!named) return null;
  final finder = _FunctionFinder(element!);
  node.root.accept(finder);
  return finder.found;
}

class _FunctionFinder extends RecursiveAstVisitor<void> {
  final Element element;

  FunctionExpression? found;

  _FunctionFinder(this.element);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.declaredFragment?.element == element) {
      found = node.functionExpression;
      return;
    }
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element == element) {
      final value = node.initializer?.unParenthesized;
      if (value is FunctionExpression) found = value;
      return;
    }
    super.visitVariableDeclaration(node);
  }
}

/// The value of the final local variable [node] names, when the
/// declaration ends before [node]: a variable read in its own initializer,
/// which only code with errors does, would lead back to it.
Expression? finalLocalValue(SimpleIdentifier node) {
  final element = node.element;
  if (element is! LocalVariableElement || !element.isFinal) return null;
  final finder = _InitializerFinder(element);
  node.root.accept(finder);
  final declaration = finder.declaration;
  if (declaration == null || declaration.end > node.offset) return null;
  return declaration.initializer;
}

/// The futures [waited] waits for together: the elements of the list given
/// to `Future.wait`, or of a literal list or record before `.wait`; empty
/// for anything else.
///
/// A `Future.wait` told `eagerError: true` may end by the failure of another
/// future, and its futures are not given. Neither are they for any other
/// `eagerError` than the literal `false`: the value of a constant is not
/// read. An element `?future` of a list is left out, while
/// `if (future != null) future` is given.
List<Expression> waitedTogether(Expression waited) {
  final node = waited.unParenthesized;
  if (node is MethodInvocation &&
      node.methodName.name == 'wait' &&
      _isDartAsyncFuture(node.realTarget)) {
    final eager = namedValue(node.argumentList, 'eagerError')?.unParenthesized;
    if (eager != null && !(eager is BooleanLiteral && !eager.value)) {
      return const [];
    }
    final list = firstPositional(node.argumentList)?.unParenthesized;
    return list is ListLiteral ? _expressionsOf(list.elements) : const [];
  }
  final (target, name) = switch (node) {
    PropertyAccess(:final propertyName) => (
      node.realTarget.unParenthesized,
      propertyName.name,
    ),
    _ => (null, null),
  };
  // `.wait` of a literal list or record: the extension of dart:async waits
  // for every element, and an extension of another library for what it
  // says.
  if (name != 'wait' || !_ofDartAsync(node)) return const [];
  if (target is ListLiteral) return _expressionsOf(target.elements);
  if (target is RecordLiteral) {
    final List<AstNode> fields = target.fields;
    return [for (final field in fields) argumentValue(field)];
  }
  return const [];
}

/// Whether [node] reads a member declared in dart:async.
bool _ofDartAsync(Expression node) {
  final element = node is PropertyAccess ? node.propertyName.element : null;
  return element?.library?.uri.toString() == 'dart:async';
}

/// The futures [elements] put in a list: a loop over an empty literal puts
/// none.
List<Expression> _expressionsOf(Iterable<CollectionElement?> elements) => [
  for (final element in elements)
    ...switch (element) {
      final Expression value => [value],
      ForElement(forLoopParts: ForEachParts(:final iterable))
          when isEmptyLiteral(iterable) =>
        const <Expression>[],
      ForElement(:final body) => _expressionsOf([body]),
      IfElement(:final thenElement, :final elseElement) => _expressionsOf([
        thenElement,
        elseElement,
      ]),
      _ => const <Expression>[],
    },
];

/// Whether [iterable] is a literal list, set or map with no elements: a
/// loop over it never runs.
bool isEmptyLiteral(Expression iterable) => switch (iterable.unParenthesized) {
  ListLiteral(:final elements) => elements.isEmpty,
  SetOrMapLiteral(:final elements) => elements.isEmpty,
  _ => false,
};

bool _isDartAsyncFuture(Expression? target) {
  if (target is! Identifier) return false;
  final element = target.element;
  return element is InterfaceElement &&
      element.name == 'Future' &&
      element.library.uri.toString() == 'dart:async';
}

/// The values [body] returns: its expression, or the values of the return
/// statements of its block outside the functions declared in it.
List<Expression> returnedValues(FunctionBody body) {
  if (body is ExpressionFunctionBody) return [body.expression];
  if (body is! BlockFunctionBody) return const [];
  final returns = _Returns();
  body.block.accept(returns);
  return returns.values;
}

class _Returns extends RecursiveAstVisitor<void> {
  final values = <Expression>[];

  @override
  void visitFunctionExpression(FunctionExpression node) {}

  @override
  void visitReturnStatement(ReturnStatement node) {
    final value = node.expression;
    if (value != null) values.add(value);
  }
}

/// The statement by which the catch [body] asks the job of [ctx] whether it
/// was cancelled before it acts: `if (ctx.job.isCancelled) rethrow;` first,
/// or a checkpoint first after any `if (...) rethrow;` lines; `null` when the
/// catch acts first.
Statement? askingStatement(Block body, Element ctx, PluginOnTop onTop) {
  final statements = body.statements;
  if (statements.isEmpty) return null;
  final first = statements.first;
  if (first is IfStatement &&
      _isCancelledOf(first.expression, ctx) &&
      isRethrowIf(first)) {
    return first;
  }
  // `if (attempt == 3) rethrow;` passes the cancellation on unchanged, so
  // the statement after it is the first that acts.
  for (final statement in statements) {
    if (isRethrowIf(statement)) continue;
    return _isCheckpointStatement(statement, ctx, onTop) ? statement : null;
  }
  return null;
}

/// Whether [statement] is a checkpoint of [ctx], as an expression or as the
/// value of a variable.
bool _isCheckpointStatement(
  Statement statement,
  Element ctx,
  PluginOnTop onTop,
) {
  if (statement is ExpressionStatement) {
    return isCheckpoint(statement.expression, ctx, onTop);
  }
  if (statement is VariableDeclarationStatement) {
    final initializer = statement.variables.variables.first.initializer;
    return initializer != null && isCheckpoint(initializer, ctx, onTop);
  }
  return false;
}

/// Whether [statement] is `if (...) rethrow;` with no else.
bool isRethrowIf(Statement statement) =>
    statement is IfStatement &&
    statement.elseStatement == null &&
    isRethrow(statement.thenStatement);

/// Whether [statement] is `rethrow;` or a block of nothing else.
bool isRethrow(Statement statement) {
  if (statement is Block) {
    return statement.statements.length == 1 &&
        isRethrow(statement.statements.single);
  }
  return statement is ExpressionStatement &&
      statement.expression is RethrowExpression;
}

/// Whether [condition] is `ctx.job.isCancelled`.
bool _isCancelledOf(Expression condition, Element ctx) {
  final node = condition.unParenthesized;
  if (node is! PropertyAccess || node.propertyName.name != 'isCancelled') {
    return false;
  }
  final job = node.realTarget;
  return job is PrefixedIdentifier &&
      job.identifier.name == 'job' &&
      contextNamed(job.prefix) == ctx;
}
