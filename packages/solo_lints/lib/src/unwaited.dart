part of 'context.dart';

/// Whether nobody waits for the function [node] is written in, as the file
/// shows it: a wait there keeps no job.
///
/// Told only of what is seen to be dropped: an action whose waiting call is,
/// `unawaited(ctx.join(() async {...}))`, a local function every use of which
/// is a call that is, a function given where one that returns `void` is
/// expected, as to a timer, and a generator given as an action, whose body
/// runs while its stream is listened to, unless one who is waited for is seen
/// to hear it out. Of anything else the answer is `false`, so a rule that
/// keeps quiet here loses no wait it cannot tell. A body given to `child` and
/// a cleanup given to `onDispose` are waited for by their job, wherever they
/// are given.
bool nobodyWaitsAt(AstNode node) {
  final function = _functionOfPlace(node);
  return function != null &&
      (_unwaited[function] ??= _isUnwaited(function, {}));
}

/// The answers of [nobodyWaitsAt] by the function.
final _unwaited = Expando<bool>();

/// The function around [node], or `null` in the body of a method.
FunctionExpression? _functionOfPlace(AstNode node) {
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) return null;
    if (at is FunctionExpression) return at;
  }
  return null;
}

/// Whether no way out of [function] leads to one who waits for it; [seen]
/// holds the functions on the ways walked, so each is walked once, and a
/// function only its own calls wait for is one nobody does.
bool _isUnwaited(FunctionExpression function, Set<AstNode> seen) {
  if (!seen.add(function)) return true;
  final parent = function.parent;
  if (parent is FunctionDeclaration) {
    return _everyCallDropped(parent.declaredFragment?.element, parent, seen);
  }
  final given = _asGiven(function);
  final holder = given.parent;
  if (holder is VariableDeclaration) {
    return _everyCallDropped(holder.declaredFragment?.element, holder, seen);
  }
  if (waitingContext(function) != null) {
    final call = given.thisOrAncestorOfType<MethodInvocation>()!;
    return function.body.isGenerator
        ? !_isHeard(call, seen)
        : _isDropped(call, seen);
  }
  final expected = given.correspondingParameter?.type;
  return expected is FunctionType && expected.returnType is VoidType;
}

/// Whether [element], a local function or a local variable that holds one
/// and is declared by [declaration], is used only by calls whose futures
/// nobody waits for, or by none.
bool _everyCallDropped(
  Element? element,
  AstNode declaration,
  Set<AstNode> seen,
) {
  final uses = _usesOf(element, declaration);
  return uses != null &&
      uses.every((use) {
        final call = use.parent;
        return switch (call) {
          MethodInvocation(:final methodName, target: null) =>
            identical(methodName, use) && _isDropped(call, seen),
          FunctionExpressionInvocation(:final function) =>
            identical(function, use) && _isDropped(call, seen),
          _ => false,
        };
      });
}

/// The uses of the local [element] in the body that has [declaration] in it;
/// `null` when it is not a local one.
List<SimpleIdentifier>? _usesOf(Element? element, AstNode declaration) {
  final scope = declaration.parent?.thisOrAncestorOfType<FunctionBody>();
  if (element == null || scope == null) return null;
  final uses = _References(element);
  scope.accept(uses);
  return uses.found;
}

/// Whether nobody waits for [future]: it is a statement of its own or given
/// to `unawaited`, what is made of it is dropped so, or the function that
/// waits for it or returns it is one nobody waits for.
bool _isDropped(Expression future, Set<AstNode> seen) {
  var at = future;
  while (true) {
    final parent = at.parent;
    switch (parent) {
      case ExpressionStatement():
        return true;
      case AwaitExpression() || ReturnStatement() || ExpressionFunctionBody():
        final function = _functionOfPlace(at);
        return function != null && _isUnwaited(function, seen);
      case ParenthesizedExpression():
        at = parent;
      case ConditionalExpression(:final condition) when condition != at:
        at = parent;
      // `then`, `whenComplete` and the like give the future on.
      case MethodInvocation(:final methodName) when parent.realTarget == at:
        if (methodName.name == 'ignore') return true;
        if (!_isFuture(parent.staticType)) return false;
        at = parent;
      case ListLiteral(parent: ArgumentList(:final parent))
          when parent is MethodInvocation &&
              waitedTogether(parent).contains(at):
        at = parent;
      case VariableDeclaration():
        final uses = _usesOf(parent.declaredFragment?.element, parent);
        return uses != null && uses.every((use) => _isDropped(use, seen));
      case ArgumentList(parent: MethodInvocation(:final methodName)):
        return methodName.name == 'unawaited' &&
            (methodName.element?.library?.isDartAsync ?? false);
      default:
        return false;
    }
  }
}

bool _isFuture(DartType? type) =>
    type != null && (type.isDartAsyncFuture || type.isDartAsyncFutureOr);

/// Whether the stream [call] gives is heard to its end by one who is waited
/// for: `await for (final x in await ctx.join(() async* {...}))`, or a future
/// made of the stream, `(await ...).toList()`, nobody drops.
bool _isHeard(Expression call, Set<AstNode> seen) {
  var at = call;
  while (true) {
    final parent = at.parent;
    switch (parent) {
      case AwaitExpression() || ParenthesizedExpression():
        at = parent! as Expression;
      case ForEachParts():
        final function = _functionOfPlace(at);
        return function == null || !_isUnwaited(function, seen);
      case MethodInvocation(realTarget: final Expression? target) ||
              PropertyAccess(realTarget: final Expression? target) ||
              PrefixedIdentifier(prefix: final Expression? target)
          when target == at:
        final made = parent! as Expression;
        if (_isFuture(made.staticType)) return !_isDropped(made, seen);
        if (!(made.staticType?.isDartAsyncStream ?? false)) return false;
        at = made;
      case VariableDeclaration():
        return _usesOf(
              parent.declaredFragment?.element,
              parent,
            )?.any((use) => _isHeard(use, seen)) ??
            true;
      default:
        return false;
    }
  }
}
