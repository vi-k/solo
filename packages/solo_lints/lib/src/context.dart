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
/// A held call is taken only when it runs within the job that waits: in the
/// text of the body given to `enqueue` that waits, its children, local
/// functions and actions included, or, for a `late` variable, where the
/// variable is first read. A call made before the job was queued runs
/// first, and its wait is no deadlock.
({MethodInvocation call, bool job, bool held})? queueWaitOf(Expression waited) {
  final wait = _queueWaitOf(waited);
  if (wait == null || !wait.held) return wait;
  final body = _enqueuedBodyAround(waited);
  if (body == null) return wait;
  return _encloses(body, _runsAt(wait.call)) ? wait : null;
}

/// Where [call] runs: in place, or where the `late` variable it initializes
/// is first read, when that read is seen in the same function.
AstNode _runsAt(MethodInvocation call) {
  final declaration = call.thisOrAncestorOfType<VariableDeclaration>();
  final list = declaration?.parent;
  if (declaration == null ||
      list is! VariableDeclarationList ||
      list.lateKeyword == null) {
    return call;
  }
  final variable = declaration.declaredFragment?.element;
  final scope = declaration.thisOrAncestorOfType<FunctionBody>();
  if (variable == null || scope == null) return call;
  final reads = _References(variable);
  scope.accept(reads);
  final first = reads.found.fold<SimpleIdentifier?>(
    null,
    (first, read) => first == null || read.offset < first.offset ? read : first,
  );
  return first ?? call;
}

/// Whether [outer] is [node] or one of its parents.
bool _encloses(AstNode outer, AstNode node) {
  for (AstNode? at = node; at != null; at = at.parent) {
    if (identical(at, outer)) return true;
  }
  return false;
}

/// The job body [node] is written in: the nearest method with a context, or
/// the nearest function with a context given to `enqueue` or `enqueueJob`,
/// by itself or by its local name; children, local functions and actions
/// inside it run within its job. `null` when there is none.
AstNode? _enqueuedBodyAround(AstNode node) {
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) {
      return jobContextOfMethod(at, wildcard: true) == null ? null : at;
    }
    if (at is FunctionExpression &&
        jobContextOf(at, wildcard: true) != null &&
        _givenToEnqueue(at)) {
      return at;
    }
  }
  return null;
}

/// Whether [body], or the local name it is kept under, is an argument of
/// `enqueue` or `enqueueJob`.
bool _givenToEnqueue(FunctionExpression body) {
  final kept = _keptName(body);
  if (kept == null) return _argumentOfEnqueue(_outerParentheses(body));
  return _uses(kept, body).any(_argumentOfEnqueue);
}

bool _argumentOfEnqueue(Expression argument) => switch (_callTaking(argument)) {
  final MethodInvocation call => const {
    'enqueue',
    'enqueueJob',
  }.contains(call.methodName.name),
  _ => false,
};

/// The call [argument] is given to, positionally or by name.
MethodInvocation? _callTaking(Expression argument) {
  final parent = argument.parent;
  final list = parent is ArgumentList ? parent : parent?.parent;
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

/// The places the local name [kept] of [body] is read in the function that
/// declares it.
List<SimpleIdentifier> _uses(Element kept, AstNode body) {
  final uses = _References(kept);
  (body.thisOrAncestorOfType<FunctionBody>()?.parent ?? body.root).accept(uses);
  return [
    for (final use in uses.found)
      if (!(use.parent is AssignmentExpression &&
          identical((use.parent! as AssignmentExpression).leftHandSide, use)))
        use,
  ];
}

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

/// The job body of this controller that waits for [node], when there is
/// one: its context, and the lane field whose `enqueue` takes the body.
///
/// [node] is in the body itself, in the actions of waiting calls on its
/// context or in its cleanup, which the queue waits for as well. The body
/// takes a `SoloContext` and is given to a call on this controller, on the
/// context of a body queued here or on a lane field, or to no call; the
/// class or the mixin around is a controller. A child runs where its parent
/// does: the child of a job of another controller runs there.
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
({Element ctx, Element? lane})? queuedBodyOf(AstNode node) {
  final around = controllerAround(node);
  if (!isSolo(around) && !isSoloController(around)) return null;
  final crossed = <Element>[];
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) {
      final ctx = jobContextOfMethod(at, wildcard: true);
      if (ctx == null || !isSoloContext(ctx.type)) return null;
      if (!crossed.every((c) => c == ctx)) return null;
      return _queuedByName(at, ctx);
    }
    if (at is! FunctionExpression) continue;
    final ctx = jobContextOf(at, wildcard: true);
    if (ctx != null) {
      if (!isSoloContext(ctx.type)) return null;
      if (!crossed.every((c) => c == ctx)) return null;
      return _queuedHere(at, ctx);
    }
    final through =
        waitingContext(at) ?? cleanupContext(at) ?? _namedAction(at);
    if (through == null) return null;
    crossed.add(through);
  }
  return null;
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
/// queued.
({Element ctx, Element? lane})? _queuedByName(
  MethodDeclaration method,
  Element ctx,
) {
  final element = method.declaredFragment?.element.baseElement;
  // A body that gives itself to a call of its own, `ctx.child(_walk)` in
  // `_walk`, asks this again: such a place is not seen as queued.
  if (element == null || !_namedBodies.add(element)) return null;
  try {
    final uses = _References(element);
    method.root.accept(uses);
    if (uses.found.isEmpty) return null;
    ({Element ctx, Element? lane})? queued;
    for (final use in uses.found) {
      final parent = use.parent;
      // `other._read` runs with `other` for `this`, and what `super.step`
      // calls may be overridden. `Desk._write` of a static method is taken.
      if (parent is PrefixedIdentifier &&
          identical(parent.identifier, use) &&
          parent.prefix.element is! InterfaceElement) {
        return null;
      }
      if (parent is PropertyAccess &&
          parent.realTarget is! ThisExpression &&
          identical(parent.propertyName, use)) {
        return null;
      }
      final list = parent is ArgumentList ? parent : parent?.parent;
      if (list is! ArgumentList || list.parent is! MethodInvocation) {
        return null;
      }
      // A static method given from another class is queued there.
      if (method.isStatic &&
          use.thisOrAncestorOfType<CompilationUnitMember>() !=
              method.thisOrAncestorOfType<CompilationUnitMember>()) {
        return null;
      }
      final here = _queuedHere(use, ctx);
      if (here == null) return null;
      // Queued in two lanes, it runs in either: which is not known.
      queued = queued == null || queued.lane == here.lane
          ? here
          : (ctx: ctx, lane: null);
    }
    return queued;
  } finally {
    _namedBodies.remove(element);
  }
}

/// The methods [_queuedByName] is reading.
final _namedBodies = <Element>{};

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

/// [body] with its context [ctx] when it is given to a call on this
/// controller, on the context of a body queued here or on a lane field, or
/// to no call, rather than to another controller's `enqueue`; with the lane
/// when it is given to `enqueue` of a lane field, a pool field included.
///
/// A body kept in a local variable or declared as a local function is given
/// where its name is: each place must be an argument of a call that queues
/// it here.
({Element ctx, Element? lane})? _queuedHere(Expression body, Element ctx) {
  final kept = _keptName(body);
  if (kept != null) return _queuedWhereNamed(kept, body, ctx);
  final call = _callTaking(_outerParentheses(body));
  if (call == null) return (ctx: ctx, lane: null);
  final target = call.realTarget;
  if (target == null || target is ThisExpression || target is SuperExpression) {
    return (ctx: ctx, lane: null);
  }
  if (isJobContext(target.staticType)) {
    // `outer.child(...)`: here when `outer` is the context of a body queued
    // here, not of a job of another controller.
    final parent = target.unParenthesized;
    final outer = queuedBodyOf(call);
    return parent is SimpleIdentifier &&
            outer != null &&
            parent.element == outer.ctx
        ? (ctx: ctx, lane: null)
        : null;
  }
  if (_laneField(target) == null) return null;
  return (ctx: ctx, lane: _laneQueuedBy(call));
}

/// [body], kept under the local name [kept], with its context [ctx] when
/// every place the name is read queues it here: given to a call, as
/// [_queuedHere] tells, or called with the context of a body queued here;
/// with the lane when all of them queue it in the same one.
///
/// A name read in any other way, stored or returned, leaves where the body
/// runs unknown, and a body never named again runs nowhere: neither is seen
/// as queued. A body that gives itself to a call of its own,
/// `ctx.child(walk)` in `walk`, is taken there for queued where the other
/// places queue it; each body is read once per unit.
({Element ctx, Element? lane})? _queuedWhereNamed(
  Element kept,
  Expression body,
  Element ctx,
) {
  final known = _queuedByKeptName[body];
  if (known != null) return known.queued;
  if (!_keptBodies.add(kept)) return (ctx: ctx, lane: null);
  namedBodyVisits++;
  try {
    ({Element ctx, Element? lane})? queued;
    var given = false;
    for (final use in _uses(kept, body)) {
      final here = _queuedAt(use, ctx);
      if (here == null) {
        _queuedByKeptName[body] = const _Queued(null);
        return null;
      }
      given = true;
      queued = queued == null || queued.lane == here.lane
          ? here
          : (ctx: ctx, lane: null);
    }
    final result = given ? queued : null;
    _queuedByKeptName[body] = _Queued(result);
    return result;
  } finally {
    _keptBodies.remove(kept);
  }
}

/// Where [use], a read of the local name of a body with the context [ctx],
/// queues it, as [_queuedWhereNamed] tells.
({Element ctx, Element? lane})? _queuedAt(SimpleIdentifier use, Element ctx) {
  final parent = use.parent;
  if (parent is MethodInvocation && identical(parent.methodName, use)) {
    // `step(ctx)`: the body runs in the job whose context it is given.
    final arguments = parent.argumentList.arguments;
    final given = arguments.isEmpty ? null : arguments.first;
    if (given is! SimpleIdentifier) return null;
    final outer = queuedBodyOf(parent);
    return outer != null && given.element == outer.ctx
        ? (ctx: ctx, lane: outer.lane)
        : null;
  }
  if (_callTaking(use) == null) return null;
  return _queuedHere(use, ctx);
}

/// The local names of bodies [_queuedWhereNamed] is reading.
final _keptBodies = <Element>{};

/// What [_queuedWhereNamed] found for a body, for the time its unit lives.
final _queuedByKeptName = Expando<_Queued>();

/// A result of [_queuedWhereNamed], `null` included.
final class _Queued {
  final ({Element ctx, Element? lane})? queued;

  const _Queued(this.queued);
}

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
