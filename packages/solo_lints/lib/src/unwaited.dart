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
      (_unwaited[function] ??= _isUnwaited(function, _Search()));
}

/// One search of [nobodyWaitsAt]: the functions on the ways walked, and the
/// answers for the variables that hold a future, so a variable met again on
/// another way is walked once.
final class _Search {
  final seen = <AstNode>{};

  final dropped = <VariableDeclaration, bool>{};
}

/// How many steps [nobodyWaitsAt] has taken up from a future: a test reads
/// it to see that a variable met on many ways is walked once.
int unwaitedSteps = 0;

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

/// Whether no way out of [function] leads to one who waits for it; [search]
/// holds the functions on the ways walked, so each is walked once, and a
/// function only its own calls wait for is one nobody does.
bool _isUnwaited(FunctionExpression function, _Search search) {
  if (!search.seen.add(function)) return true;
  final parent = function.parent;
  if (parent is FunctionDeclaration) {
    return _everyCallDropped(parent.declaredFragment?.element, parent, search);
  }
  final given = _asGiven(function);
  final holder = given.parent;
  if (holder is VariableDeclaration) {
    return _everyCallDropped(holder.declaredFragment?.element, holder, search);
  }
  if (waitingContext(function) != null) {
    final call = given.thisOrAncestorOfType<MethodInvocation>()!;
    return function.body.isGenerator
        ? !_isHeard(call, search)
        : _isDropped(call, search);
  }
  final expected = given.correspondingParameter?.type;
  return expected is FunctionType && expected.returnType is VoidType;
}

/// Whether [element], a local function or a local variable that holds one
/// and is declared by [declaration], is used only by calls whose futures
/// nobody waits for, or by none.
bool _everyCallDropped(Element? element, AstNode declaration, _Search search) {
  final uses = _usesOf(element, declaration);
  return uses != null &&
      uses.every((use) {
        final call = use.parent;
        return switch (call) {
          MethodInvocation(:final methodName, target: null) =>
            identical(methodName, use) && _isDropped(call, search),
          FunctionExpressionInvocation(:final function) =>
            identical(function, use) && _isDropped(call, search),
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
bool _isDropped(Expression future, _Search search) {
  var at = future;
  while (true) {
    unwaitedSteps++;
    final parent = at.parent;
    switch (parent) {
      case ExpressionStatement():
        return true;
      case AwaitExpression() || ReturnStatement() || ExpressionFunctionBody():
        final function = _functionOfPlace(at);
        return function != null && _isUnwaited(function, search);
      case ParenthesizedExpression():
        at = parent;
      case ConditionalExpression(:final condition) when condition != at:
        at = parent;
      // `then`, `whenComplete` and the like give the future on.
      case MethodInvocation(:final methodName) when parent.realTarget == at:
        if (methodName.name == 'ignore') return true;
        if (!_isFuture(parent.staticType)) return false;
        at = parent;
      // An element of a list or a record goes on with the collection, and
      // the collection with the group it is waited in.
      case final ListLiteral group:
        at = group;
      case final RecordLiteral group:
        at = group;
      case IfElement() || ForElement() || NullAwareElement():
        final list = parent!.thisOrAncestorOfType<ListLiteral>();
        if (list == null) return false;
        at = list;
      // A named field of a record: its node is named otherwise in each
      // analyzer.
      case AstNode(parent: final RecordLiteral group):
        at = group;
      case final PropertyAccess access
          when _isGroupWait(access.realTarget, at, access.propertyName):
        at = access;
      case final PrefixedIdentifier access
          when _isGroupWait(access.prefix, at, access.identifier):
        at = access;
      case VariableDeclaration():
        return search.dropped[parent] ??=
            _usesOf(
              parent.declaredFragment?.element,
              parent,
            )?.every((use) => _isDropped(use, search)) ??
            false;
      case ArgumentList(parent: MethodInvocation(:final methodName)):
        final call = parent.parent! as MethodInvocation;
        if (_isFutureWait(call) && firstPositional(parent) == at) {
          at = call;
        } else {
          return methodName.name == 'unawaited' &&
              (methodName.element?.library?.isDartAsync ?? false);
        }
      default:
        return false;
    }
  }
}

/// Whether [call] is `Future.wait` of dart:async.
bool _isFutureWait(MethodInvocation call) =>
    call.methodName.name == 'wait' &&
    (call.methodName.element?.library?.isDartAsync ?? false);

/// Whether `wait` [name] read on [of] is the `wait` dart:async gives a list
/// or a record of futures, read on [target].
bool _isGroupWait(Expression of, Expression target, SimpleIdentifier name) =>
    identical(of, target) &&
    name.name == 'wait' &&
    (name.element?.library?.isDartAsync ?? false);

bool _isStream(DartType? type) => type?.isDartAsyncStream ?? false;

bool _isSubscription(DartType? type) =>
    type is InterfaceType &&
    type.element.name == 'StreamSubscription' &&
    type.element.library.isDartAsync;

bool _isFuture(DartType? type) =>
    type != null && (type.isDartAsyncFuture || type.isDartAsyncFutureOr);

/// Whether the stream [call] gives is heard to its end by one who is waited
/// for: `await for (final x in await ctx.join(() async* {...}))`, or a future
/// made of the stream, `(await ...).toList()`, nobody drops.
bool _isHeard(Expression call, _Search search) {
  var at = call;
  while (true) {
    final parent = at.parent;
    switch (parent) {
      case AwaitExpression() || ParenthesizedExpression():
        at = parent! as Expression;
      case ForEachParts():
        final function = _functionOfPlace(at);
        return function == null || !_isUnwaited(function, search);
      // `ctx.each(stream, ...)`: the job waits for the child that hears it.
      case ArgumentList(parent: final MethodInvocation call)
          when firstPositional(parent) == at && _isStream(at.staticType):
        final ctx = contextNamed(call.realTarget?.unParenthesized);
        return ctx != null && callsOn(call, ctx, const {'each'});
      // What the stream or a subscription to it makes: a future that is
      // waited for hears it out, `toList()`, `listen(...).asFuture()` or
      // `cancel()`, which waits for the generator to stop. The future of the
      // call itself gives the stream only once awaited.
      case MethodInvocation(realTarget: final Expression? target) ||
              PropertyAccess(realTarget: final Expression? target) ||
              PrefixedIdentifier(prefix: final Expression? target)
          when target == at &&
              (_isStream(at.staticType) || _isSubscription(at.staticType)):
        final made = parent! as Expression;
        if (_isFuture(made.staticType)) return !_isDropped(made, search);
        if (!_isStream(made.staticType) && !_isSubscription(made.staticType)) {
          return false;
        }
        at = made;
      case VariableDeclaration():
        return _usesOf(
              parent.declaredFragment?.element,
              parent,
            )?.any((use) => _isHeard(use, search)) ??
            true;
      default:
        return false;
    }
  }
}
