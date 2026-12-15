/// Recognizers for the shapes of solo in a syntax tree.
///
/// The plugin does not depend on solo: a type is recognized by its name and
/// the library it comes from, so a renamed class leaves a rule silent rather
/// than wrong.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:async_job_lints/plugin_api.dart';

const _solo = 'package:solo/';

bool _named(InterfaceElement element, String name) =>
    element.name == name && element.library.uri.toString().startsWith(_solo);

/// Whether [type] is the class [name] of solo or one of its subtypes.
bool _isA(DartType? type, String name) => isTypeFrom(type, name, 'solo');

/// Whether [type] is `SoloContext` of solo or one of its subtypes.
bool isSoloContext(DartType? type) => _isA(type, 'SoloContext');

/// Whether [type] is `Solo` of solo or one of its subclasses.
bool isSolo(DartType? type) => _isA(type, 'Solo');

/// Whether [type] is `SoloController` of solo, the base of `Solo` and
/// `SoloLanes`, or one of its subtypes.
///
/// Solo before 2.0 has no `SoloController`, and its `Solo` is not one: a rule
/// about any controller asks [isSolo] too.
bool isSoloController(DartType? type) => _isA(type, 'SoloController');

/// Whether [type] is `SoloLane` of solo, a lane of `SoloLanes`, or one of its
/// subtypes.
bool isSoloLane(DartType? type) => _isA(type, 'SoloLane');

/// Whether [type] is `SoloPool` of solo, a pool of `SoloLanes`, or one of its
/// subtypes.
bool isSoloPool(DartType? type) => _isA(type, 'SoloPool');

/// Whether [type] is `SoloQueueOwner` of solo, what a lane and a pool of
/// `SoloLanes` have in common, or one of its subtypes: `SoloLane`, `SoloPool`
/// and theirs.
///
/// Solo before 2.1 has no `SoloQueueOwner` and no pool, and its `SoloLane`
/// is no subtype of one: this asks [isSoloLane] too.
bool isSoloQueueOwner(DartType? type) =>
    _isA(type, 'SoloQueueOwner') || isSoloLane(type);

/// Whether [type] is `SoloLanes` of solo, the controller with lanes, or one
/// of its subtypes; a mixin on `SoloLanes` is one too.
bool isSoloLanes(DartType? type) => _isA(type, 'SoloLanes');

/// Whether [type] is `SoloJob` of solo or one of its subtypes.
bool isSoloJob(DartType? type) => _isA(type, 'SoloJob');

/// Whether [element] is the member [name] of the class or enum [type]
/// declared in solo.
///
/// For [type] `Solo` the member of the same name of `SoloLane`, `SoloPool`
/// and `SoloQueueOwner` counts too: a lane and a pool queue their jobs by the
/// members of the queue of a `Solo`.
bool isSoloMember(Element? element, String type, String name) {
  if (element == null || element.name != name) return false;
  final owner = element.enclosingElement;
  if (owner is! InterfaceElement) return false;
  return _named(owner, type) || (type == 'Solo' && _ownsAQueue(owner));
}

/// Whether [owner] is `SoloLane`, `SoloPool` or `SoloQueueOwner` of solo,
/// whose members queue jobs in a lane or a pool.
bool _ownsAQueue(InterfaceElement owner) =>
    _named(owner, 'SoloLane') ||
    _named(owner, 'SoloPool') ||
    _named(owner, 'SoloQueueOwner');

/// The context whose getter [node] reads, when [node] is `ctx.name`.
Element? _getterOf(AstNode node, String name) {
  if (node is PrefixedIdentifier && node.identifier.name == name) {
    return contextNamed(node.prefix);
  }
  if (node is PropertyAccess && node.propertyName.name == name) {
    return contextNamed(node.realTarget);
  }
  return null;
}

/// Whether [node] reads `ctx.state` of a `SoloContext`.
bool readsState(AstNode node, Element ctx) {
  if (_getterOf(node, 'state') != ctx) return false;
  final target = node is PrefixedIdentifier
      ? node.prefix
      : (node as PropertyAccess).realTarget;
  return isSoloContext(target.staticType);
}

/// The call of the enclosing controller's own queue that [waited] waits
/// for: `method(...).value` and `method(...).done` for a method of a `Solo`
/// that returns a `SoloJob`, and `close()` and `cancelAll()` of a `Solo`.
///
/// A wait in a `SoloLanes` is not among these: [queueLaneOf] tells whether
/// it is for the lane the job runs in.
MethodInvocation? ownQueueCall(Expression waited) {
  final wait = queueWaitOf(waited);
  if (wait == null) return null;
  final call = wait.call;
  final own = _ownMethodOf(call);
  if (own == null) return null;
  final (method, owner) = own;
  if (wait.job) {
    return isSolo(owner) && _returnsSoloJob(call, held: wait.held)
        ? call
        : null;
  }
  // Both close and cancelAll are members of SoloController, so a method of
  // the controller by either name is its own or overrides it; the one of a
  // mixin on SoloController, such as SoloStream, counts in a Solo.
  final ofSolo =
      isSolo(owner) ||
      (isSoloController(owner) && isSolo(controllerAround(call)));
  return ofSolo ? call : null;
}

/// Whose queue a wait is for, as [queueLaneOf] tells it.
enum QueueLane {
  /// The queue, the lane or the pool the waiting job runs in: the wait never
  /// ends, or in a pool may never end.
  own,

  /// Another lane or pool of the same controller, which runs on its own.
  other,

  /// Not known: not a wait for a queue, or a lane that is not seen.
  unknown,
}

/// Whose queue [waited] waits for, when a job body of the enclosing
/// controller waits for it.
///
/// For a `Solo` the answer is [QueueLane.own] where [ownQueueCall] finds
/// the call. `close()` and `cancelAll()` of any controller are
/// [QueueLane.own]: they wait for every lane. In a `SoloLanes` the lane of
/// the waited job is the lane field the call queues it in,
/// `_likes.enqueue(...)`, or the one a method of the controller queues it
/// in, read from the method's body in the same file; the lane of the
/// waiting body is the lane field whose `enqueue` takes it. Both seen and
/// the same is [QueueLane.own], both seen and different is
/// [QueueLane.other]; anything else, a body of a child or of a handler of
/// an accumulator included, is [QueueLane.unknown].
///
/// A pool is a lane here: its field, declared by `pool(...)`, is a lane
/// field as one declared by `lane(...)` is.
QueueLane queueLaneOf(Expression waited) {
  final wait = queueWaitOf(waited);
  if (wait == null) return QueueLane.unknown;
  final call = wait.call;
  final jobOf = wait.job;
  final target = call.realTarget;
  if (target != null &&
      target is! ThisExpression &&
      target is! SuperExpression) {
    // A job queued in a lane right here: `_likes.enqueue(...).done`.
    final lane = jobOf ? _laneQueuedBy(call) : null;
    return lane == null ? QueueLane.unknown : _laneAgainst(lane, waited);
  }
  final own = _ownMethodOf(call);
  if (own == null) return QueueLane.unknown;
  final (method, owner) = own;
  if (!jobOf) {
    return isSolo(owner) || isSoloController(owner)
        ? QueueLane.own
        : QueueLane.unknown;
  }
  if (isSolo(owner)) {
    return _returnsSoloJob(call, held: wait.held)
        ? QueueLane.own
        : QueueLane.unknown;
  }
  if (!isSoloController(owner)) return QueueLane.unknown;
  // A declared SoloJob does not name the lane, so the body is read always.
  final lane = _laneOfMethod(call, method);
  return lane == null ? QueueLane.unknown : _laneAgainst(lane, waited);
}

/// [QueueLane.own] when the job body that waits for [waited] runs in
/// [lane], [QueueLane.other] when it runs in another lane.
QueueLane _laneAgainst(Element lane, AstNode waited) {
  final body = queuedBodyOf(waited)?.lane;
  if (body == null) return QueueLane.unknown;
  return body == lane ? QueueLane.own : QueueLane.other;
}

/// The call [waited] waits for: the target of `.value` or `.done` when it
/// is a call, or [waited] itself when it calls `close` or `cancelAll`; with
/// `job` when the wait is for a job, and `held` when a final local variable
/// declared earlier holds the job or the future, `final job = sync(1);` and
/// then `job.value`, or `final outcome = sync(1).done;` and then `outcome`.
///
/// A held call is taken only when the file proves it is made within the job
/// that waits: in the text of the body that waits, or of a body that runs it
/// as a child, `ctx.child(step)` or `ctx.run(job(step))`, or calls it with
/// its context, `step(ctx)`. A `late` variable is made where it is first
/// read, so every read must be there. A call made anywhere else may run
/// before the job is queued, and its wait is left alone.
({MethodInvocation call, bool job, bool held})? queueWaitOf(Expression waited) {
  final wait = _queueWaitOf(waited);
  if (wait == null || !wait.held) return wait;
  final runs = _runPoints(wait.call);
  for (final body in _bodiesOfTheJob(waited)) {
    if (runs.every((at) => _encloses(body, at))) return wait;
  }
  return null;
}

/// Where [call] runs: in place, or, when it initializes a `late` variable,
/// at each read of the variable, any of which may run it first.
List<AstNode> _runPoints(MethodInvocation call) {
  final declaration = call.thisOrAncestorOfType<VariableDeclaration>();
  final list = declaration?.parent;
  if (declaration == null ||
      list is! VariableDeclarationList ||
      list.lateKeyword == null) {
    return [call];
  }
  final variable = declaration.declaredFragment?.element;
  if (variable == null) return [call];
  final reads = _readsOf(variable, declaration);
  return reads.isEmpty ? [call] : reads;
}

/// The job bodies whose job runs [node]: the nearest function or method with
/// a job context around it and, while a body is run as a child of the body
/// around its starts or called with that body's context, the body around.
/// A body given to `enqueue`, to anything else or to starts in two bodies is
/// a job of its own, and the walk ends there.
Iterable<AstNode> _bodiesOfTheJob(AstNode node) sync* {
  var body = _jobBodyAround(node);
  while (body != null) {
    yield body;
    if (body is! FunctionExpression) return;
    body = _bodyRunning(body);
  }
}

/// The nearest function or method with a job context around [node]; a
/// method without one ends the search.
AstNode? _jobBodyAround(AstNode node) {
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) {
      return jobContextOfMethod(at, wildcard: true) == null ? null : at;
    }
    if (at is FunctionExpression && jobContextOf(at, wildcard: true) != null) {
      return at;
    }
  }
  return null;
}

/// The context of [body], a function or a method.
Element? _contextOfBody(AstNode body) => switch (body) {
  final FunctionExpression function => jobContextOf(function, wildcard: true),
  final MethodDeclaration method => jobContextOfMethod(method, wildcard: true),
  _ => null,
};

/// The body that runs [body] within its own job: every place [body] or its
/// local name is started runs it as a child of that body's context, or calls
/// it with that context, inside that body.
AstNode? _bodyRunning(FunctionExpression body) {
  final kept = _keptName(body);
  final starts = kept == null ? [_outerParentheses(body)] : _uses(kept, body);
  AstNode? running;
  for (final start in starts) {
    final ctx = _contextStarting(start);
    final around = _jobBodyAround(start);
    if (ctx == null || around == null || _contextOfBody(around) != ctx) {
      return null;
    }
    if (running != null && !identical(running, around)) return null;
    running = around;
  }
  return running;
}

/// The context that starts [start] within its job: `ctx.child(start)`,
/// `ctx.run(job(start))` with `job` of solo, or `start(ctx)`.
Element? _contextStarting(Expression start) {
  final call = _callTaking(start);
  if (call != null) {
    final list = call.argumentList;
    if (firstPositional(list) != start || !_callsJobMember(call)) {
      return null;
    }
    final target = call.realTarget?.unParenthesized;
    if (call.methodName.name == 'child') return contextNamed(target);
    if (call.methodName.name != 'job' || !_onThisController(call)) {
      return null;
    }
    final made = _outerParentheses(call);
    final run = _callTaking(made);
    return run != null &&
            run.methodName.name == 'run' &&
            firstPositional(run.argumentList) == made
        ? contextNamed(run.realTarget?.unParenthesized)
        : null;
  }
  return contextNamed(_directCallContext(start)?.unParenthesized);
}

/// The first argument of the call of [use] by its name, `step(ctx)`, when
/// [use] is called.
Expression? _directCallContext(Expression use) {
  final parent = use.parent;
  final arguments = switch (parent) {
    MethodInvocation(:final methodName, :final argumentList)
        when identical(methodName, use) =>
      argumentList,
    FunctionExpressionInvocation(:final function, :final argumentList)
        when identical(function, use) =>
      argumentList,
    _ => null,
  };
  return arguments == null ? null : firstPositional(arguments);
}

/// Whether [call] calls a member of solo or async_job that takes a job
/// body, or a member of a controller, a lane or a context of the user's own
/// that declares one again: Dart has no overloads, so `enqueue` of a `Solo`
/// is that member wherever it is declared.
bool _callsJobMember(MethodInvocation call) {
  final member = call.methodName.element;
  if (isFromJobPackages(member)) return true;
  final owner = member?.enclosingElement;
  if (owner is! InterfaceElement) return false;
  final type = owner.thisType;
  return (isSoloController(type) ||
          isSoloQueueOwner(type) ||
          isJobContext(type)) &&
      const {
        'enqueue',
        'enqueueJob',
        'job',
        'collect',
        'accumulate',
        'child',
      }.contains(call.methodName.name);
}

/// Whether [call] is on this controller: on `this`, `super` or no target.
bool _onThisController(MethodInvocation call) {
  final target = call.realTarget;
  return target == null ||
      target is ThisExpression ||
      target is SuperExpression;
}

/// Whether [outer] is [node] or one of its parents.
bool _encloses(AstNode outer, AstNode node) {
  for (AstNode? at = node; at != null; at = at.parent) {
    if (identical(at, outer)) return true;
  }
  return false;
}

/// The call [argument] is given to as a positional argument: no member of
/// solo or async_job takes a job body by name.
MethodInvocation? _callTaking(Expression argument) {
  final list = argument.parent;
  final call = list?.parent;
  return list is ArgumentList && call is MethodInvocation ? call : null;
}

/// [expression] with the parentheses around it.
Expression _outerParentheses(Expression expression) {
  var at = expression;
  while (true) {
    final parent = at.parent;
    if (parent is! ParenthesizedExpression) return at;
    at = parent;
  }
}

/// The local name [body] is kept under: the variable it initializes or is
/// assigned to, or the local function it declares; `null` for none.
Element? _keptName(Expression body) {
  final outer = _outerParentheses(body);
  return switch (outer.parent) {
    VariableDeclaration(:final initializer, :final declaredFragment)
        when identical(initializer, outer) =>
      declaredFragment?.element,
    AssignmentExpression(:final leftHandSide, :final rightHandSide)
        when identical(rightHandSide, outer) &&
            leftHandSide is SimpleIdentifier &&
            leftHandSide.element is LocalVariableElement =>
      leftHandSide.element,
    FunctionDeclaration(:final declaredFragment) => declaredFragment?.element,
    _ => null,
  };
}

/// The places the name [kept] of [body] is read, writes to it left out.
List<SimpleIdentifier> _uses(Element kept, AstNode body) => [
  for (final use in _readsOf(kept, body))
    if (!(use.parent is AssignmentExpression &&
        identical((use.parent! as AssignmentExpression).leftHandSide, use)))
      use,
];

/// The simple identifiers that name [element] where it is in scope from
/// [at]: the declaration of the class or the function around for a local
/// one, a variable assigned in a function nested in the one that declares it
/// included, and the whole unit for any other.
List<SimpleIdentifier> _readsOf(Element element, AstNode at) =>
    _readsMemo[element] ??= () {
      final local =
          element is LocalVariableElement || element is LocalFunctionElement;
      final scope = local ? _declarationInUnit(at) ?? at.root : at.root;
      final reads = _References(element);
      scope.accept(reads);
      return reads.found;
    }();

/// What [_readsOf] found for an element, for the time it lives.
final _readsMemo = Expando<List<SimpleIdentifier>>();

({MethodInvocation call, bool job, bool held})? _queueWaitOf(
  Expression waited,
) {
  var node = waited.unParenthesized;
  var held = false;
  if (node is SimpleIdentifier) {
    final value = finalLocalValue(node)?.unParenthesized;
    if (value == null) return null;
    node = value;
    held = true;
  }
  final (target, name) = switch (node) {
    PropertyAccess(:final propertyName) => (
      node.realTarget.unParenthesized,
      propertyName.name,
    ),
    PrefixedIdentifier(:final prefix, :final identifier) => (
      prefix,
      identifier.name,
    ),
    _ => (null, null),
  };
  if (target != null && (name == 'value' || name == 'done')) {
    var job = target;
    if (job is SimpleIdentifier) {
      final value = finalLocalValue(job)?.unParenthesized;
      if (value == null) return null;
      job = value;
      held = true;
    }
    return job is MethodInvocation ? (call: job, job: true, held: held) : null;
  }
  if (node is MethodInvocation &&
      const {'close', 'cancelAll'}.contains(node.methodName.name)) {
    return (call: node, job: false, held: held);
  }
  return null;
}

/// The method of a class or a mixin that [call] calls on `this` or
/// `super`, and the type that declares it.
(MethodElement, InterfaceType)? _ownMethodOf(MethodInvocation call) {
  final target = call.realTarget;
  if (target != null &&
      target is! ThisExpression &&
      target is! SuperExpression) {
    return null;
  }
  final method = call.methodName.element;
  if (method is! MethodElement) return null;
  final owner = method.enclosingElement;
  return owner is InterfaceElement ? (method, owner.thisType) : null;
}

/// The type of the class or the mixin around [node]: the controller, when
/// [node] is in one.
DartType? controllerAround(AstNode node) {
  final around = node.thisOrAncestorMatching(
    (node) => node is ClassDeclaration || node is MixinDeclaration,
  );
  final element = switch (around) {
    ClassDeclaration(:final declaredFragment) => declaredFragment?.element,
    MixinDeclaration(:final declaredFragment) => declaredFragment?.element,
    _ => null,
  };
  return element?.thisType;
}

/// The lane field of this controller that [expression] reads, `_likes` or
/// `this._likes`: an instance field typed `SoloLane`, `SoloPool` or
/// `SoloQueueOwner` whose every write in its class is a `lane(...)` or
/// `pool(...)` declaration in a constructor body. A getter is not one, nor is
/// a lane or a pool the controller takes rather than declares, or may take as
/// well: which one it gives is not seen, and a lane is public, so it may be
/// another controller's. A pool is a lane here: the rules ask the same of
/// both.
Element? _laneField(Expression? expression) {
  final node = expression?.unParenthesized;
  final read = switch (node) {
    SimpleIdentifier() => node.element,
    PropertyAccess(target: ThisExpression()) => node.propertyName.element,
    _ => null,
  };
  final field = read is GetterElement ? read.variable : read;
  if (field is! FieldElement || field.isStatic || !field.isOriginDeclaration) {
    return null;
  }
  if (!isSoloQueueOwner(field.type)) return null;

  return _ownLaneFields(node!.root).contains(field.baseElement)
      ? field.baseElement
      : null;
}

/// The declarations of lanes and pools of each unit, found in one walk of it.
final _declarationsOf = Expando<_LaneDeclarations>('lane declarations');

/// The declarations of lanes and pools in the unit [root] is in.
_LaneDeclarations _declarationsIn(AstNode root) =>
    _declarationsOf[root] ??= (_LaneDeclarations()..walk(root));

/// The fields of the unit [root] is in that are their controller's own
/// lanes.
Set<Element> _ownLaneFields(AstNode root) => _declarationsIn(root).own;

/// Whether the lane field [lane], as [queuedBodyOf] gives it for a body
/// around [node], holds a pool: declared by `pool(...)` in the unit of
/// [node], or typed `SoloPool` when no declaration of it is seen there.
///
/// A field typed `SoloQueueOwner` holds whatever declared it, so the type
/// alone does not tell a pool.
bool isPoolField(Element lane, AstNode node) {
  final declarations = _declarationsIn(node.root);
  if (declarations.declared.contains(lane)) {
    return declarations.pools.contains(lane);
  }
  return lane is FieldElement && isSoloPool(lane.type);
}

/// Finds the writes of the fields of a unit: `field = lane(...)` or
/// `this.field = lane(...)`, and the same with `pool(...)`, right in a
/// constructor body of the class that declares it, where `SoloLanes` lets a
/// controller declare its lanes and pools, and every other write, which makes
/// the field one that may hold another controller's lane.
class _LaneDeclarations extends RecursiveAstVisitor<void> {
  /// The fields written by a declaration, whatever else writes them.
  final declared = <Element>{};

  /// The fields of [declared] that a `pool(...)` declares.
  final pools = <Element>{};

  final _written = <Element>{};

  /// The fields written only by a declaration.
  late final Set<Element> own = declared.difference(_written);

  void walk(AstNode root) => root.accept(this);

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    final written = node.writeElement;
    final target = written is SetterElement ? written.variable : written;
    if (target is! FieldElement) return;
    final field = target.baseElement;
    final value = node.rightHandSide.unParenthesized;
    final declares =
        node.operator.type == TokenType.EQ &&
        value is MethodInvocation &&
        declaresQueueOwner(value) &&
        _constructorClassOf(_constructorBodyAround(node)) ==
            field.enclosingElement;
    (declares ? declared : _written).add(field);
    if (declares &&
        isSoloMember(value.methodName.element, 'SoloLanes', 'pool')) {
      pools.add(field);
    }
  }

  @override
  void visitFieldFormalParameter(FieldFormalParameter node) {
    super.visitFieldFormalParameter(node);
    final element = node.declaredFragment?.element;
    final field = element is FieldFormalParameterElement ? element.field : null;
    if (field != null) _written.add(field.baseElement);
  }

  @override
  void visitConstructorFieldInitializer(ConstructorFieldInitializer node) {
    super.visitConstructorFieldInitializer(node);
    final field = node.fieldName.element;
    if (field is FieldElement) _written.add(field.baseElement);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    final field = node.declaredFragment?.element;
    if (node.initializer != null && field is FieldElement) {
      _written.add(field.baseElement);
    }
  }
}

/// Whether [call] declares a lane or a pool where `SoloLanes` lets a
/// controller declare it: `lane(...)` or `pool(...)` of `SoloLanes` on `this`
/// or `super`, right in a constructor body rather than in a function declared
/// there.
///
/// Either of them anywhere else, a `late final` initializer or a method,
/// throws once `SoloLanes` has sealed its lanes and pools, a microtask after
/// the constructor.
bool declaresQueueOwner(MethodInvocation call) {
  final element = call.methodName.element;
  return (isSoloMember(element, 'SoloLanes', 'lane') ||
          isSoloMember(element, 'SoloLanes', 'pool')) &&
      _inConstructorBody(call);
}

/// Whether [call] is on `this` or `super` right in a constructor body rather
/// than in a function declared there.
bool _inConstructorBody(MethodInvocation call) {
  final on = call.realTarget;
  if (on != null && on is! ThisExpression && on is! SuperExpression) {
    return false;
  }
  final body = call.thisOrAncestorOfType<FunctionBody>();
  return body != null && _constructorBodyAround(call) == body;
}

/// The body of the constructor whose body [node] is in, at any depth: of a
/// constructor declaration or of a primary constructor,
/// `this : super(...) { ... }`.
FunctionBody? _constructorBodyAround(AstNode node) {
  for (AstNode? at = node; at != null; at = at.parent) {
    if (at is ConstructorDeclaration) return at.body;
    if (at is PrimaryConstructorBody) return at.body;
  }
  return null;
}

/// The class or the enum whose constructor [body] is the body of, as
/// [_constructorBodyAround] gives it.
Element? _constructorClassOf(FunctionBody? body) => switch (body?.parent) {
  ConstructorDeclaration(:final declaredFragment) =>
    declaredFragment?.element.enclosingElement,
  PrimaryConstructorBody(:final declaration) =>
    declaration?.declaredFragment?.element.enclosingElement,
  _ => null,
};

/// The lane field [call] queues a job in: `enqueue` or `enqueueJob` of a
/// `SoloLane` or a `SoloPool`, declared there or in their `SoloQueueOwner`,
/// read from a field of this controller.
Element? _laneQueuedBy(MethodInvocation call) {
  final name = call.methodName.name;
  if (name != 'enqueue' && name != 'enqueueJob') return null;
  final owner = call.methodName.element?.enclosingElement;
  if (owner is! InterfaceElement || !_ownsAQueue(owner)) return null;
  return _laneField(call.realTarget);
}

/// The lane field every value [method] returns is queued in, when the
/// method is declared in the file of [call].
Element? _laneOfMethod(MethodInvocation call, MethodElement method) {
  final finder = _MethodFinder(method.baseElement);
  call.root.accept(finder);
  final body = finder.found?.body;
  if (body == null) return null;
  final lanes = {
    for (final value in returnedValues(body))
      switch (value.unParenthesized) {
        final MethodInvocation queued => _laneQueuedBy(queued),
        _ => null,
      },
  };
  return lanes.length == 1 ? lanes.single : null;
}

/// The job body of this controller that waits for [node], when the file
/// proves there is one: its context, and the lane field whose `enqueue`
/// takes the body.
///
/// [node] is in the body itself, in the actions of waiting calls on its
/// context or in its cleanup, which the queue waits for as well. The body
/// takes a `SoloContext` and is given to `enqueue`, `job` or another member
/// of solo on this controller or on a lane field, or to `child` of the
/// context of a body queued here; the class or the mixin around is a
/// controller. A child runs where its parent does: the child of a job of
/// another controller runs there. A body given to anything else, a method
/// of the user's own included, or to no call, is not known to run here.
///
/// The lane is `null` for a body given to anything but `enqueue` of a lane:
/// a body given to `job` may run as a child in another lane, and a handler
/// of `collect` or `accumulate` runs where its group goes. A rule that
/// reports a wait for the own queue or the own lane looks at this body, and
/// a rule that leaves a wait for the own lane to it asks the same.
///
/// A body that names its context `_` counts as one that names it.
///
/// A pool is a lane here: a body given to `enqueue` of a pool field has
/// that field for its lane, and [isPoolField] tells the pool apart.
({Element ctx, Element? lane})? queuedBodyOf(AstNode node) =>
    _queuedBodyAt(node).body;

_Where _queuedBodyAt(AstNode node) {
  final around = controllerAround(node);
  if (!isSolo(around) && !isSoloController(around)) return _none;
  final crossed = <Element>[];
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) {
      final ctx = jobContextOfMethod(at, wildcard: true);
      if (ctx == null || !isSoloContext(ctx.type)) return _none;
      if (!crossed.every((c) => c == ctx)) return _none;
      return _queuedByName(at, ctx);
    }
    if (at is! FunctionExpression) continue;
    final ctx = jobContextOf(at, wildcard: true);
    if (ctx != null) {
      if (!isSoloContext(ctx.type)) return _none;
      if (!crossed.every((c) => c == ctx)) return _none;
      return _queuedHere(at, ctx);
    }
    final through =
        waitingContext(at) ?? cleanupContext(at) ?? _namedAction(at);
    if (through == null) return _none;
    crossed.add(through);
  }
  return _none;
}

/// A job body with its context and its lane.
typedef _Body = ({Element ctx, Element? lane});

/// What the file proves of where a job body runs: on this controller, with
/// [body]; not here or not known, with none. A place that gives again a body
/// still being read proves nothing yet: it is pending on that body, and
/// [dependsOn] is the depth in [_reading] of the shallowest such body the
/// answer leans on, [_resolved] for none.
final class _Where {
  final _Body? body;

  final int dependsOn;

  const _Where(this.body, [this.dependsOn = _resolved]);

  const _Where.pendingOn(this.dependsOn) : body = null;

  bool get pending => body == null && dependsOn != _resolved;
}

const _resolved = 1 << 30;

const _none = _Where(null);

/// The bodies being read, methods and local names alike, the deepest last.
final _reading = <Element>[];

/// Folds the places [wheres] of a body read at the depth [self] into one
/// answer: every place must queue it here, a pending one counts for neither,
/// and two lanes make the lane not known.
_Where _fold(Iterable<_Where> wheres, Element ctx, int self) {
  _Body? queued;
  var dependsOn = _resolved;
  for (final where in wheres) {
    if (where.dependsOn < dependsOn) dependsOn = where.dependsOn;
    if (where.pending) continue;
    final here = where.body;
    if (here == null) return _none;
    queued = queued == null || queued.lane == here.lane
        ? here
        : (ctx: ctx, lane: null);
  }
  // A body that leans on itself only is answered by its other places.
  if (dependsOn >= self) dependsOn = _resolved;
  if (queued == null) {
    return dependsOn == _resolved ? _none : _Where.pendingOn(dependsOn);
  }
  return _Where(queued, dependsOn);
}

/// The context a local function [action] without a context of its own is
/// an action of: every place its name is read gives it to the same waiting
/// member or cleanup of that context, `ctx.join(finish)`.
Element? _namedAction(FunctionExpression action) {
  final kept = _keptName(action);
  if (kept == null) return null;
  Element? through;
  for (final use in _uses(kept, action)) {
    final ctx = waitingContext(use) ?? cleanupContext(use);
    if (ctx == null || (through != null && ctx != through)) return null;
    through = ctx;
  }
  return through;
}

/// [method], a job body written as a method, with its context [ctx] when
/// every place it is given by its name queues it here, as [_queuedHere]
/// tells for a literal; with the lane when all of them queue it in the same
/// one.
///
/// A method torn off another object or `super`, called by its name, kept in a
/// variable, given to anything but a call, or not given at all is not seen as
/// queued. A place inside the method that gives it again, `ctx.child(_walk)`
/// in `_walk`, counts for neither.
_Where _queuedByName(MethodDeclaration method, Element ctx) {
  final element = method.declaredFragment?.element.baseElement;
  if (element == null) return _none;
  final depth = _reading.indexOf(element);
  if (depth >= 0) return _Where.pendingOn(depth);
  final uses = _References(element);
  method.root.accept(uses);
  if (uses.found.isEmpty) return _none;
  for (final use in uses.found) {
    final parent = use.parent;
    // `other._read` runs with `other` for `this`, and what `super.step`
    // calls may be overridden. `Desk._write` of a static method is taken.
    if (parent is PrefixedIdentifier &&
        identical(parent.identifier, use) &&
        parent.prefix.element is! InterfaceElement) {
      return _none;
    }
    if (parent is PropertyAccess &&
        parent.realTarget is! ThisExpression &&
        identical(parent.propertyName, use)) {
      return _none;
    }
    final list = parent is ArgumentList ? parent : parent?.parent;
    if (list is! ArgumentList || list.parent is! MethodInvocation) {
      return _none;
    }
    // A static method given from another class is queued there.
    if (method.isStatic &&
        _declarationInUnit(use) != _declarationInUnit(method)) {
      return _none;
    }
  }
  _reading.add(element);
  try {
    return _fold(
      [
        for (final use in uses.found)
          // `Desk._write` and `this._write` are given as a whole.
          _queuedHere(switch (use.parent) {
            final PrefixedIdentifier given => given,
            final PropertyAccess given => given,
            _ => use,
          }, ctx),
      ],
      ctx,
      _reading.length - 1,
    );
  } finally {
    _reading.removeLast();
  }
}

/// The declaration in the unit [node] is in: a local function is a
/// declaration too.
AstNode? _declarationInUnit(AstNode node) =>
    node.thisOrAncestorMatching((at) => at.parent is CompilationUnit);

/// The simple identifiers that name [element], other than its declaration.
class _References extends RecursiveAstVisitor<void> {
  final Element element;

  final found = <SimpleIdentifier>[];

  _References(this.element);

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element?.baseElement == element) found.add(node);
  }
}

/// [body] with its context [ctx] when it is given to a member of solo on this
/// controller or on a lane field, or to `child` of the context of a body
/// queued here; with the lane when it is given to `enqueue` of a lane field,
/// a pool field included.
///
/// A body kept in a local variable or declared as a local function is given
/// where its name is: each place must queue it here.
_Where _queuedHere(Expression body, Element ctx) {
  final kept = _keptName(body);
  if (kept != null) return _queuedWhereNamed(kept, body, ctx);
  final call = _callTaking(_outerParentheses(body));
  if (call == null || !_callsJobMember(call)) {
    return _none;
  }
  if (_onThisController(call)) return _Where((ctx: ctx, lane: null));
  final target = call.realTarget!;
  if (isJobContext(target.staticType)) {
    // `outer.child(...)`: here when `outer` is the context of a body queued
    // here, not of a job of another controller.
    final named = contextNamed(target.unParenthesized);
    final outer = _queuedBodyAt(call);
    final there = outer.body;
    if (there == null) return outer;
    return named != null && named == there.ctx
        ? _Where((ctx: ctx, lane: null), outer.dependsOn)
        : _none;
  }
  if (_laneField(target) == null) return _none;
  return _Where((ctx: ctx, lane: _laneQueuedBy(call)));
}

/// [body], kept under the local name [kept], with its context [ctx] when
/// every place the name is read queues it here: given to a call, as
/// [_queuedHere] tells, or called with the context of a body queued here;
/// with the lane when all of them queue it in the same one.
///
/// A name read in any other way, stored or returned, leaves where the body
/// runs unknown, and a body never named again runs nowhere: neither is seen
/// as queued. A place that gives the body again while it is read,
/// `ctx.child(walk)` in `walk`, counts for neither; an answer that leans on
/// a body read further out is not kept, and each other body is read once
/// per unit.
_Where _queuedWhereNamed(Element kept, Expression body, Element ctx) {
  final known = _queuedByKeptName[body];
  if (known != null) return known;
  final depth = _reading.indexOf(kept);
  if (depth >= 0) return _Where.pendingOn(depth);
  _reading.add(kept);
  namedBodyVisits++;
  try {
    final self = _reading.length - 1;
    final uses = _uses(kept, body);
    final result = _fold(uses.map((use) => _queuedAt(use, ctx)), ctx, self);
    if (result.dependsOn == _resolved) _queuedByKeptName[body] = result;
    return result;
  } finally {
    _reading.removeLast();
  }
}

/// Where [use], a read of the local name of a body with the context [ctx],
/// queues it, as [_queuedWhereNamed] tells.
_Where _queuedAt(SimpleIdentifier use, Element ctx) {
  final given = _directCallContext(use);
  if (given != null) {
    // `step(ctx)`: the body runs in the job whose context it is given.
    final named = contextNamed(given.unParenthesized);
    final outer = _queuedBodyAt(use.parent!);
    final there = outer.body;
    if (there == null) return outer;
    return named != null && named == there.ctx
        ? _Where((ctx: ctx, lane: there.lane), outer.dependsOn)
        : _none;
  }
  if (_callTaking(use) == null) return _none;
  return _queuedHere(use, ctx);
}

/// What [_queuedWhereNamed] found for a body, for the time its unit lives.
final _queuedByKeptName = Expando<_Where>();

/// How many bodies kept under a local name [_queuedWhereNamed] has read; a
/// test reads it.
int namedBodyVisits = 0;

/// The calls the local name of [body] is given to, when it is kept under
/// one.
Iterable<MethodInvocation> callsGivenTheName(Expression body) {
  final kept = _keptName(body);
  if (kept == null) return const [];
  return [for (final use in _uses(kept, body)) ?_callTaking(use)];
}

/// Whether [call] brings a job of this controller: it is itself `enqueue`,
/// `enqueueJob` or `job` of solo, or it calls a method every value of which,
/// read from its body in the file of [call], is
/// `enqueue(...)`, `enqueueJob(...)` or `job(...)` of solo on `this`,
/// `super` or no target, `add(...)` of an accumulator this controller
/// makes, or a call of another method of this controller that brings such a
/// job.
///
/// `job(...)` of this controller counts too: a job it makes and nobody
/// starts never ends when awaited. A method whose body is not seen, or that
/// returns a job of another object, does not bring one: the type `SoloJob`
/// alone does not tell whose queue the job is in.
///
/// A job [held] in a variable may be started by the body itself, so there
/// `job(...)` does not count.
bool _returnsSoloJob(MethodInvocation call, {bool held = false}) =>
    _queuedHereBy(call.root, call, {}, held: held);

bool _queuesHere(
  AstNode root,
  MethodElement method,
  Set<Element> seen, {
  required bool held,
}) {
  // [seen] holds the methods being read: one that returns a call of itself
  // brings no job by that path. A method read before, from another branch,
  // is read again.
  if (!seen.add(method.baseElement)) return false;
  try {
    final finder = _MethodFinder(method.baseElement);
    root.accept(finder);
    final body = finder.found?.body;
    if (body == null) return false;
    final values = returnedValues(body);
    return values.isNotEmpty &&
        values.every((value) => _queuedHereBy(root, value, seen, held: held));
  } finally {
    seen.remove(method.baseElement);
  }
}

bool _queuedHereBy(
  AstNode root,
  Expression value,
  Set<Element> seen, {
  required bool held,
}) {
  final node = value.unParenthesized;
  if (node is ConditionalExpression) {
    return _queuedHereBy(root, node.thenExpression, seen, held: held) &&
        _queuedHereBy(root, node.elseExpression, seen, held: held);
  }
  if (node is! MethodInvocation) return false;
  final element = node.methodName.element;
  if (node.methodName.name == 'add' &&
      _isOwnAccumulator(root, node.realTarget) &&
      isFromJobPackages(element)) {
    return true;
  }
  final target = node.realTarget;
  if (target != null &&
      target is! ThisExpression &&
      target is! SuperExpression) {
    return false;
  }
  // A job made by `job(...)` and awaited unstarted never ends either: the
  // wait for it is left to the rule as before.
  if (isSoloMember(element, 'Solo', 'enqueue') ||
      isSoloMember(element, 'Solo', 'enqueueJob') ||
      (!held && isSoloMember(element, 'Solo', 'job'))) {
    return true;
  }
  final own = _ownMethodOf(node);
  return own != null && _queuesHere(root, own.$1, seen, held: held);
}

/// Whether [target] reads a field of this controller that holds an
/// accumulator it makes: written in the file of [target] only by
/// `collect(...)` or `accumulate(...)` of solo on `this`, `super` or no
/// target.
bool _isOwnAccumulator(AstNode root, Expression? target) {
  final node = target?.unParenthesized;
  final element = switch (node) {
    SimpleIdentifier(:final element) => element,
    PropertyAccess(:final target?, :final propertyName)
        when target is ThisExpression =>
      propertyName.element,
    _ => null,
  };
  final field = element is GetterElement ? element.variable : element;
  if (field is! FieldElement) return false;
  final writes = _FieldWrites(field.baseElement);
  root.accept(writes);
  return writes.values.isNotEmpty &&
      writes.values.every((value) {
        final made = value.unParenthesized;
        if (made is! MethodInvocation) return false;
        final on = made.realTarget;
        if (on != null && on is! ThisExpression && on is! SuperExpression) {
          return false;
        }
        final maker = made.methodName.element;
        return isSoloMember(maker, 'Solo', 'collect') ||
            isSoloMember(maker, 'Solo', 'accumulate');
      });
}

/// The values written to [field]: its initializer and every assignment.
class _FieldWrites extends RecursiveAstVisitor<void> {
  final Element field;

  final values = <Expression>[];

  _FieldWrites(this.field);

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    super.visitVariableDeclaration(node);
    final initializer = node.initializer;
    if (initializer != null &&
        node.declaredFragment?.element.baseElement == field) {
      values.add(initializer);
    }
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    final written = node.writeElement;
    final target = written is SetterElement ? written.variable : written;
    if (target?.baseElement == field) values.add(node.rightHandSide);
  }
}

class _MethodFinder extends RecursiveAstVisitor<void> {
  final Element method;

  MethodDeclaration? found;

  _MethodFinder(this.method);

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.declaredFragment?.element == method) found = node;
  }
}
