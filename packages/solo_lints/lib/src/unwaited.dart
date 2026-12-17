part of 'context.dart';

/// Whether nobody waits for the function [node] is written in, as the file
/// shows it: a wait there keeps no job.
///
/// Told only of what is seen to be dropped:
///
/// - an action whose waiting call is, `unawaited(ctx.join(() async {...}))`;
/// - a function whose own call is, `unawaited(() async {...}())`;
/// - one given to dart:async for a future that is,
///   `unawaited(Future.microtask(() async {...}))`;
/// - one given where a function that returns `void` is expected, as to a
///   timer;
/// - a local function, or one held in a local variable, every use of whose
///   name is one of these.
///
/// So is a generator given as an action when its stream is never read, by a
/// cleanup of the call either: the call is dropped, or awaited as a statement
/// of its own alone or through variables only awaited so, and the body of the
/// generator never runs.
///
/// Of anything else the answer is `false`, so a rule that keeps quiet here
/// loses no wait it cannot tell. A body given to `child` and a cleanup given
/// to `onDispose` are waited for by their job, wherever they are given.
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
  final generator = function.body.isGenerator;
  final parent = function.parent;
  return parent is FunctionDeclaration
      ? _everyUseUnwaited(parent, search, generator: generator)
      : _isGivenUnwaited(function, search, generator: generator);
}

/// Whether [declaration], of a local function or of a local variable that
/// holds one, is used only where nobody waits for the function, or nowhere.
bool _everyUseUnwaited(
  Declaration declaration,
  _Search search, {
  required bool generator,
}) =>
    _usesOf(
      declaration.declaredFragment?.element,
      declaration,
    )?.every((use) => _isGivenUnwaited(use, search, generator: generator)) ??
    false;

/// Whether nobody waits for [function], a literal or a name of one, where it
/// stands: called, held in a variable or given to a call. [generator] says
/// whether its body is a generator's.
bool _isGivenUnwaited(
  Expression function,
  _Search search, {
  required bool generator,
}) {
  final given = _asGiven(function);
  final place = given.parent;
  switch (place) {
    case VariableDeclaration():
      return _everyUseUnwaited(place, search, generator: generator);
    case MethodInvocation(:final methodName, target: null)
        when identical(methodName, given):
      return _isDropped(place, search);
    case MethodInvocation(:final methodName, :final realTarget)
        when methodName.name == 'call' && identical(realTarget, given):
      return _isDropped(place, search);
    case FunctionExpressionInvocation(:final function)
        when identical(function, given):
      return _isDropped(place, search);
  }
  if (waitingContext(given) != null) {
    final call = given.thisOrAncestorOfType<MethodInvocation>()!;
    return generator ? _isUnread(call, search) : _isDropped(call, search);
  }
  final parameter = _parameterOf(given);
  if (parameter == null) return false;
  final expected = parameter.type;
  if (expected is FunctionType && expected.returnType is VoidType) return true;
  final call = _futureCallTaking(given);
  return call != null && _isDropped(call, search);
}

/// The parameter [given] is an argument for, `null` when it is none.
FormalParameterElement? _parameterOf(Expression given) {
  final positional = given.correspondingParameter;
  if (positional != null) return positional;
  // A named argument is the node between the value and the list, of a class
  // that differs between the versions of the analyzer.
  final argument = given.parent;
  final list = argument?.parent;
  final member = list is ArgumentList ? _memberCalledWith(list) : null;
  if (member is! ExecutableElement) return null;
  final name = argument!.beginToken.lexeme;
  return member.formalParameters
      .where((parameter) => parameter.isNamed && parameter.name == name)
      .firstOrNull;
}

/// The method or the constructor called with [list].
Element? _memberCalledWith(ArgumentList list) => switch (list.parent) {
  MethodInvocation(:final methodName) => methodName.element,
  InstanceCreationExpression(:final constructorName) => constructorName.element,
  _ => null,
};

/// The call of dart:async [given] is an argument of, when it gives a future:
/// `Future.microtask(given)`, `future.then(given)`. What [given] returns is
/// waited for through that future alone.
Expression? _futureCallTaking(Expression given) {
  final list = given.thisOrAncestorOfType<ArgumentList>();
  final call = list?.parent;
  return call is Expression &&
          _isFuture(call.staticType) &&
          (_memberCalledWith(list!)?.library?.isDartAsync ?? false)
      ? call
      : null;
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
      // An element of a list, a set or a record goes on with the collection,
      // and the collection with the group it is waited in.
      case final ListLiteral group:
        at = group;
      case final SetOrMapLiteral group when group.isSet:
        at = group;
      case final RecordLiteral group:
        at = group;
      case IfElement() || ForElement() || NullAwareElement() || SpreadElement():
        final group = _groupOfElement(at);
        if (group == null) return false;
        at = group;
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
        final known = search.dropped[parent];
        if (known != null) return known;
        // A variable that names itself in its own value is dropped nowhere.
        search.dropped[parent] = false;
        return search.dropped[parent] =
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

bool _isFuture(DartType? type) =>
    type != null && (type.isDartAsyncFuture || type.isDartAsyncFutureOr);

/// The literal of a list or a set [element] is put in: through the branches of
/// `if`, the body of `for` and the value of `?` and of `...` only, not their
/// conditions, nor a map or a body around; `null` for anything else.
Expression? _groupOfElement(AstNode element) {
  var at = element;
  while (true) {
    final parent = at.parent;
    final inside = switch (parent) {
      IfElement(:final thenElement, :final elseElement) =>
        identical(thenElement, at) || identical(elseElement, at),
      ForElement(:final body) => identical(body, at),
      NullAwareElement(:final value) => identical(value, at),
      SpreadElement(:final expression) => identical(expression, at),
      _ => false,
    };
    if (parent is ListLiteral) return parent;
    if (parent is SetOrMapLiteral && parent.isSet) return parent;
    if (!inside) return null;
    at = parent!;
  }
}

/// Whether the stream [call], a generator given as an action, gives is never
/// read: the call is dropped, or [_isNeverRead], and it hands the stream to no
/// cleanup of its own. Any other use of the stream may hear it out, and the
/// answer is then `false`.
///
/// [_isNeverRead] is asked first: a `false` of [_isDropped] leaves in [search]
/// the functions it went through, and another answer after it would take them
/// for functions nobody waits for.
bool _isUnread(MethodInvocation call, _Search search) =>
    namedValue(call.argumentList, 'dispose') == null &&
    namedValue(call.argumentList, 'discard') == null &&
    (_isNeverRead(call) || _isDropped(call, search));

/// Whether [future], of a generator given as an action, is only awaited as a
/// statement of its own or held in variables every use of which is such: the
/// stream it gives goes nowhere.
bool _isNeverRead(Expression future) {
  var at = future;
  while (true) {
    final parent = at.parent;
    switch (parent) {
      case AwaitExpression() || ParenthesizedExpression():
        at = parent! as Expression;
      case ExpressionStatement():
        return true;
      case VariableDeclaration():
        return _usesOf(
              parent.declaredFragment?.element,
              parent,
            )?.every(_isNeverRead) ??
            false;
      default:
        return false;
    }
  }
}
