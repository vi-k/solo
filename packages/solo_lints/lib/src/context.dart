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

part 'body_graph.dart';
part 'unwaited.dart';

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
/// [QueueLane.other]; anything else is [QueueLane.unknown].
///
/// A child and a handler of `each` run in the lane of the body that starts
/// them, and a handler of an accumulator in the lane the accumulator is made
/// of.
///
/// A pool is a lane here: its field, declared by `pool(...)`, is a lane
/// field as one declared by `lane(...)` is.
QueueLane queueLaneOf(Expression waited) {
  final wait = queueWaitOf(waited);
  return wait == null
      ? QueueLane.unknown
      : _laneOfWait(wait, () => queuedBodyOf(waited)?.lane);
}

/// Whose queue [wait] is for, when a job body of the lane field [running]
/// gives waits for it.
QueueLane _laneOfWait(QueueWait wait, Element? Function() running) {
  final call = wait.call;
  if (wait.held) {
    if (makesTheJob(call)) return _laneOfMade(call, running);
    if (_cancelsTheQueued(call)) return QueueLane.unknown;
  }
  final target = call.realTarget;
  if (target != null &&
      target is! ThisExpression &&
      target is! SuperExpression) {
    // A job queued in a lane right here: `_likes.enqueue(...).done`.
    final lane = wait.job ? _laneQueuedBy(call) : null;
    return _laneAgainst(lane, running);
  }
  final own = _ownMethodOf(call);
  if (own == null) return QueueLane.unknown;
  final (method, owner) = own;
  if (!wait.job) {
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
  return _laneAgainst(_laneOfMethod(call, method), running);
}

/// Whether [call] makes a job and starts none: `ctx.child(...)`, or `job(...)`
/// of this controller or of a lane field.
bool makesTheJob(MethodInvocation call) =>
    const {'child', 'job'}.contains(call.methodName.name) && _takesBody(call);

/// Whose queue the job [made] makes, held in a variable, is in: the one every
/// start of it the file shows queues it in by `enqueueJob`. A job a context
/// runs and one started nowhere the file shows are [QueueLane.unknown], and so
/// is one that may end without its turn, as [_maySkipTheQueue] tells.
QueueLane _laneOfMade(MethodInvocation made, Element? Function() running) {
  final starts = _startsOf(made);
  if (starts == null || _maySkipTheQueue(made, starts)) {
    return QueueLane.unknown;
  }
  final lanes = {for (final start in starts) _laneOfStart(start.call, running)};
  return lanes.length == 1 ? lanes.single : QueueLane.unknown;
}

/// Whose queue [call], a start of a job, queues it in: [QueueLane.unknown] for
/// any but `enqueueJob` of this controller or of a lane field.
QueueLane _laneOfStart(MethodInvocation call, Element? Function() running) =>
    _onThisController(call)
    ? QueueLane.own
    : _laneAgainst(_laneQueuedBy(call), running);

/// Whether the job [made] makes, with its [starts], may end without its turn
/// in the queue: the file may end it by a name of the job or of what
/// `enqueueJob` gives back, or `Policy.droppable` may have dropped it.
bool _maySkipTheQueue(MethodInvocation made, List<_Start> starts) =>
    _isNamed(made, _mayEndBy) ||
    starts.any(
      (start) =>
          _isNamed(start.call, _mayEndBy) ||
          _isDroppable(start.call) &&
              (_hasKeyOfItsBody(made) || _isNamed(made, _asksIfFinished)),
    );

/// Whether [call], `enqueueJob` of a job the file makes, gives back a job the
/// file cancels, by a name of either. `Policy.droppable` may give back
/// another job, the running one too, which a cancel does not end at once.
bool _cancelsTheQueued(MethodInvocation call) {
  final made = _madeQueuedBy(call);
  return made != null &&
      !_isDroppable(call) &&
      (_isNamed(made, _namesCancel) || _isNamed(call, _namesCancel));
}

/// The call that makes the job [call], `enqueueJob(...)`, queues: given right
/// there, or held in a local final variable.
MethodInvocation? _madeQueuedBy(MethodInvocation call) {
  if (call.methodName.name != 'enqueueJob') return null;
  var job = firstPositional(call.argumentList);
  if (job != null) job = _underCascades(job);
  if (job is SimpleIdentifier) job = finalLocalValue(job);
  if (job != null) job = _underCascades(job);
  return job is MethodInvocation && makesTheJob(job) ? job : null;
}

/// Whether [call] queues by `Policy.droppable`.
bool _isDroppable(MethodInvocation call) =>
    namedValue(
      call.argumentList,
      'policy',
    )?.toSource().endsWith('.droppable') ??
    false;

/// Whether the job [made] makes has the key of the job whose body makes it:
/// `Policy.droppable` drops it at once.
bool _hasKeyOfItsBody(MethodInvocation made) {
  final call = _jobBodyAround(made)?.parent?.parent;
  final key = namedValue(made.argumentList, 'key');
  return key != null &&
      call is MethodInvocation &&
      namedValue(call.argumentList, 'key')?.toSource() == key.toSource();
}

/// Whether [by] holds for [job], a call that gives a job: for a name of the
/// variable that holds it, or for [job] itself.
bool _isNamed(Expression job, bool Function(Expression name) by) {
  final holder = _wholeJob(job).parent;
  if (holder is! VariableDeclaration) return by(job);
  final variable = holder.declaredFragment?.element;
  return _namesCancel(job) ||
      variable == null ||
      _readsOf(variable, holder).any(by);
}

/// Whether [job], a job or a name of it, is there to cancel it, to give it
/// anywhere but to a start, or to compare it, `identical(taken, mine)`: that
/// tells a job `Policy.droppable` dropped from one in the queue.
bool _mayEndBy(Expression job) {
  final whole = _wholeJob(job);
  return _namesCancel(job) ||
      _isCompared(whole) ||
      _startGiven(whole) == null && !_readsTheJob(whole);
}

/// Whether [job], a name of a job, is there to ask whether the job is
/// finished.
bool _asksIfFinished(Expression job) =>
    _memberNamedOn(_wholeJob(job))?.name == 'isFinished';

/// Whether `cancel` is named on [job], called or not, in a cascade too.
bool _namesCancel(Expression job) {
  final whole = _wholeJob(job);
  for (AstNode at = job; !identical(at, whole); at = at.parent!) {
    final cascade = at.parent;
    if (cascade is CascadeExpression &&
        cascade.cascadeSections.any(_sectionCancels)) {
      return true;
    }
  }
  return _memberNamedOn(whole)?.name == 'cancel';
}

/// Whether [section] of a cascade on a job cancels it: `..cancel()`, or
/// `..cancel().then(...)`.
bool _sectionCancels(Expression section) {
  Expression? at = section;
  while (at != null) {
    final (target, member) = _targetAndMember(at);
    if (target == null) return member?.name == 'cancel';
    at = target;
  }
  return false;
}

/// The job [value] makes, or queues right after making it, through a cascade,
/// `ctx.child(...)..ignoreFailure()`, or [value] itself.
Expression _jobMade(Expression value) {
  final job = _underCascades(value);
  return job is MethodInvocation &&
          (makesTheJob(job) || _madeQueuedBy(job) != null)
      ? job
      : value;
}

/// What the cascades of [value] and the parentheses are on.
Expression _underCascades(Expression value) {
  var at = value.unParenthesized;
  while (at is CascadeExpression) {
    at = at.target.unParenthesized;
  }
  return at;
}

/// [QueueLane.own] when [lane], the lane of the job waited for, is the one
/// [running] gives, [QueueLane.other] when it is another lane.
QueueLane _laneAgainst(Element? lane, Element? Function() running) {
  if (lane == null) return QueueLane.unknown;
  final body = running();
  if (body == null) return QueueLane.unknown;
  return body == lane ? QueueLane.own : QueueLane.other;
}

/// The call a wait is for: `job` when it is for a job of a queue, and `held`
/// when a final local variable holds the job or the future.
typedef QueueWait = ({MethodInvocation call, bool job, bool held});

/// The call [waited] waits for: the target of `.value` or `.done` when it
/// is a call, or [waited] itself when it calls `close` or `cancelAll`; with
/// `job` when the wait is for a job, and `held` when a final local variable
/// declared earlier holds the job or the future, `final job = sync(1);` and
/// then `job.value`, or `final outcome = sync(1).done;` and then `outcome`.
///
/// A held call is taken only when it is made in the text of the job that waits:
/// of the body that waits, or of a body that runs it as a child,
/// `ctx.child(...)`, `ctx.each(...)` or `ctx.run(job(...))` with `job` of this
/// controller or of a lane field, with the child written right there. A call
/// made anywhere else may run before the job is queued, and its wait is left
/// alone. A `late` variable declared there is first read there as well, within
/// the job.
QueueWait? queueWaitOf(Expression waited) {
  final wait = _queueWaitOf(waited, _heldDirectly);
  if (wait == null || !wait.held) return wait;
  return _inTheTextOfTheJob(wait.call, waited) ? wait : null;
}

/// Whether [made] is written in the text of the job that runs [node], as
/// [_bodiesOfTheJob] finds it.
bool _inTheTextOfTheJob(AstNode made, AstNode node) =>
    _bodiesOfTheJob(node).any((body) => _encloses(body, made));

/// The value of the final local variable [name] names, when it is declared
/// before [name].
Expression? _heldDirectly(SimpleIdentifier name) =>
    finalLocalValue(name)?.unParenthesized;

/// The value [name] holds through a chain of final local variables, `final b
/// = a;`, each declared before the place that names it.
Expression? heldValue(SimpleIdentifier name) {
  // Each declaration ends before the name that leads to it, so it ends.
  var value = _heldDirectly(name);
  while (value is SimpleIdentifier) {
    value = _heldDirectly(value);
  }
  return value;
}

/// The futures [waited] waits for together, when `waitedTogether` leaves it
/// alone because another function holds them: a group of the parent waited
/// for in its child, or a list or a record of the parent the child groups.
///
/// Where the group is made does not tell whose its futures are: each of them
/// is asked about by itself ([ownWaitByGraph]). Empty for anything else.
List<Expression> heldGroupOf(Expression waited) =>
    waitedTogether(waited).isEmpty
    ? waitedTogether(waited, anywhere: true)
    : const [];

/// The condition a final local variable [waited] holds, `final task = flag ?
/// sync(1).done : sync(2).done;` and then `await task`: each of its branches
/// is waited for.
///
/// It is `inText` when it is written in the text of the job that waits, as
/// [queueWaitOf] takes a held call; a branch of any other is left to
/// [ownWaitByGraph], which asks where the branch is made.
({ConditionalExpression condition, bool inText})? heldCondition(
  Expression waited,
) {
  final node = waited.unParenthesized;
  if (node is! SimpleIdentifier) return null;
  final value = heldValue(node);
  if (value is! ConditionalExpression) return null;
  heldConditionsRead++;
  return (
    condition: value,
    inText:
        identical(_heldDirectly(node), value) &&
        _inTheTextOfTheJob(value, node) &&
        _graphOf(node).mayRunWith(value, node),
  );
}

/// How many conditions [heldCondition] has found held: a test reads it to see
/// that a chain of them is taken apart once per variable.
int heldConditionsRead = 0;

/// The job bodies whose job runs [node]: the nearest function or method with
/// a job context around it and, while a body is a literal run right there as
/// a child of the body around, the body around. The walk goes out through
/// the text only, so it ends.
Iterable<AstNode> _bodiesOfTheJob(AstNode node) sync* {
  var body = _jobBodyAround(node);
  while (body != null) {
    yield body;
    if (body is! FunctionExpression) return;
    body = _parentRunning(body);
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

/// The body that runs the literal [body] within its own job: [body] is given
/// right there to `child` or `each` of that body's context or to `job(...)`
/// given to its `run`.
AstNode? _parentRunning(FunctionExpression body) {
  final start = _outerParentheses(body);
  final ctx = _contextStarting(start);
  final around = _jobBodyAround(start);
  if (ctx == null || around == null || _contextOfBody(around) != ctx) {
    return null;
  }
  return around;
}

/// The context that starts [start] as a child: `ctx.each(stream, start)`,
/// or `ctx.child(start)` or `job(start)` of this controller or of a lane
/// field of it when [_startsOf] sees the job it makes started in the job of
/// the body around, `ctx.run(...)` and the like. A job only queued by
/// `enqueueJob` is a job of its own: the body around does not run it.
///
/// It is found once for each body, since the starts of a chain of children
/// ask about the bodies around again and again. One asked again on the way,
/// as a child started in its own body, is started by no context known.
Element? _contextStarting(Expression start) {
  final found = _contextsStarting[start];
  if (found != null) return found.ctx;
  _contextsStarting[start] = (ctx: null);
  final ctx = _findContextStarting(start);
  _contextsStarting[start] = (ctx: ctx);
  return ctx;
}

/// What [_contextStarting] found for a body, for the time its unit lives.
final _contextsStarting = Expando<({Element? ctx})>('contexts of children');

Element? _findContextStarting(Expression start) {
  startsAsked++;
  final call = _callTaking(start);
  if (call == null || !_takesBody(call)) return null;
  final target = call.realTarget?.unParenthesized;
  final name = call.methodName.name;
  if (name == 'each') return contextNamed(target);
  final Element? ctx;
  if (name == 'child') {
    ctx = contextNamed(target);
  } else if (name == 'job' &&
      firstPositional(call.argumentList) == start &&
      (_onThisController(call) || _laneField(target) != null)) {
    final around = _jobBodyAround(call);
    ctx = around == null ? null : _contextOfBody(around);
  } else {
    return null;
  }
  if (ctx == null) return null;
  final starts = _startsOf(call);
  return starts != null && starts.any((start) => _startsInTheJob(start, call))
      ? ctx
      : null;
}

/// A start of a job the file shows, at `call`: `run`, `start` or `runAll`
/// of the context `ctx`, or, `queued`, `enqueueJob` of this controller or of
/// a lane field.
typedef _Start = ({MethodInvocation call, Element? ctx, bool queued});

/// What [_jobUsesOf] tells of a job.
typedef _JobUses = ({List<_Start> starts, bool returned});

/// The starts of the job [made] makes, `ctx.child(...)` or `job(...)`:
/// [made] given right there to a start, or held in a local final variable
/// every read of which is a start, a return or a read of the job itself, as
/// [_readsTheJob] tells; `null` when there is none or [made] goes anywhere
/// else.
List<_Start>? _startsOf(MethodInvocation made) {
  final starts = _jobUsesOf(made)?.starts;
  return starts == null || starts.isEmpty ? null : starts;
}

/// What becomes of the job [made] makes: its `starts`, and whether the
/// function around returns it, `SoloJob<void> close() => job(...)` or
/// `return closing;`; `null` when it goes anywhere else.
_JobUses? _jobUsesOf(MethodInvocation made) =>
    (_jobUses[made] ??= (uses: _findJobUses(made))).uses;

/// What [_jobUsesOf] found for a job, for the time its unit lives.
final _jobUses = Expando<({_JobUses? uses})>('uses of jobs');

_JobUses? _findJobUses(MethodInvocation made) {
  startsAsked++;
  final outer = _wholeJob(made);
  final holder = outer.parent;
  if (holder is! VariableDeclaration || !identical(holder.initializer, outer)) {
    final start = _startGiven(outer);
    if (start != null) return (starts: [start], returned: false);
    return _isReturned(outer) ? (starts: const [], returned: true) : null;
  }
  final variable = holder.declaredFragment?.element;
  if (variable is! LocalVariableElement || !variable.isFinal) return null;
  final starts = <_Start>[];
  var returned = false;
  for (final read in _readsOf(variable, holder)) {
    final given = _wholeJob(read);
    final start = _startGiven(given);
    if (start != null) {
      starts.add(start);
    } else if (_isReturned(given)) {
      returned = true;
    } else if (!_readsTheJob(given)) {
      return null;
    }
  }
  return (starts: starts, returned: returned);
}

/// How many times a job was asked for its starts or a body for the context
/// that starts it, and not answered at once: a test reads it to see that a
/// chain of children is taken apart once.
int startsAsked = 0;

/// [job], a job or a name of it, as it is given on: with the parentheses
/// around it, the condition, the `switch` expression or the `??` it is a
/// branch of, and the cascade that only reads it,
/// `ctx.child(...)..ignoreFailure()`.
Expression _wholeJob(Expression job) => _asGivenOn(job, cascades: true);

/// [given] as it is given on: with the parentheses around it, the condition,
/// the `switch` expression or the `??` it is a branch of, and, with
/// [cascades], the cascade on it that only reads a job.
Expression _asGivenOn(Expression given, {required bool cascades}) {
  var at = given;
  while (true) {
    final parent = at.parent;
    final whole = switch (parent) {
      ParenthesizedExpression() => parent,
      ConditionalExpression(:final condition) when condition != at => parent,
      BinaryExpression(:final operator) when operator.lexeme == '??' => parent,
      CascadeExpression(:final target, :final cascadeSections)
          when cascades &&
              target == at &&
              cascadeSections.every(_sectionReadsTheJob) =>
        parent,
      SwitchExpressionCase(:final expression, parent: final Expression whole)
          when expression == at =>
        whole,
      _ => null,
    };
    if (whole == null) return at;
    at = whole;
  }
}

/// Whether [section] of a cascade on a job only reads the job.
bool _sectionReadsTheJob(Expression section) {
  Expression? at = section;
  while (at != null) {
    final (target, member) = _targetAndMember(at);
    if (member == null) return false;
    if (target == null) return _isReadOfAJob(member);
    at = target;
  }
  return false;
}

/// The target and the member of [at], a call or a read of a member.
(Expression?, SimpleIdentifier?) _targetAndMember(
  Expression at,
) => switch (at) {
  MethodInvocation(:final target, :final methodName) => (target, methodName),
  PropertyAccess(:final target, :final propertyName) => (target, propertyName),
  _ => (null, null),
};

/// Whether the function around returns [given].
bool _isReturned(Expression given) =>
    given.parent is ExpressionFunctionBody || given.parent is ReturnStatement;

/// The start [given], a job or a name of it, is: the first argument of
/// `run` or `start` of a context, an element of a list literal given right
/// there to `runAll`, under `if` and `for` too, or the first argument of
/// `enqueueJob` of this controller or of a lane field. Parentheses around
/// the context change nothing.
_Start? _startGiven(Expression given) {
  final parent = given.parent;
  if (parent is ArgumentList) {
    final call = parent.parent;
    if (call is! MethodInvocation || firstPositional(parent) != given) {
      return null;
    }
    final name = call.methodName.name;
    if (name == 'enqueueJob') {
      return _takesBody(call) &&
              (_onThisController(call) || _laneField(call.realTarget) != null)
          ? (call: call, ctx: null, queued: true)
          : null;
    }
    return _startedOn(call, const {'run', 'start'});
  }
  final list = _listWithElement(given);
  if (list == null) return null;
  final arguments = list.parent;
  final call = arguments?.parent;
  if (arguments is! ArgumentList ||
      call is! MethodInvocation ||
      firstPositional(arguments) != list) {
    return null;
  }
  return _startedOn(call, const {'runAll'});
}

/// The list literal [given] is an element of, under `if` and `for` and in a
/// list spread into it too, as it is given on, a branch of a condition
/// included; `null` for none. A cascade on the list may take the element out
/// of it again.
Expression? _listWithElement(Expression given) {
  AstNode element = given;
  while (true) {
    final at = element.parent;
    final inside = switch (at) {
      IfElement(:final thenElement, :final elseElement) =>
        identical(thenElement, element) || identical(elseElement, element),
      ForElement(:final body) => identical(body, element),
      SpreadElement() || ListLiteral() => true,
      _ => false,
    };
    if (!inside) return null;
    if (at is! ListLiteral) {
      element = at!;
      continue;
    }
    final list = _asGivenOn(at, cascades: false);
    if (list.parent is! SpreadElement) return list;
    element = list;
  }
}

/// [call] as a start when it calls one of [names] of async_job or solo on a
/// context, the context in parentheses too.
_Start? _startedOn(MethodInvocation call, Set<String> names) {
  if (!names.contains(call.methodName.name) ||
      !isFromJobPackages(call.methodName.element)) {
    return null;
  }
  final ctx = contextNamed(call.realTarget?.unParenthesized);
  return ctx == null ? null : (call: call, ctx: ctx, queued: false);
}

/// Whether [read], a job held in a variable, only reads the job: a member of
/// it, as [_isReadOfAJob] tells, its text, a comparison of identity, as
/// `identical(taken, mine)` after `enqueueJob` with `Policy.droppable`, or
/// nothing at all, as `job..ignoreFailure();` and `this..enqueueJob(kid);`
/// leave it.
bool _readsTheJob(Expression read) {
  final member = _memberNamedOn(read);
  if (member != null) return _isReadOfAJob(member);
  final parent = read.parent;
  return _isCompared(read) ||
      parent is ExpressionStatement ||
      parent is InterpolationExpression ||
      parent is CascadeExpression && parent.target != read;
}

/// The member named on [read], called or not.
SimpleIdentifier? _memberNamedOn(Expression read) => switch (read.parent) {
  PrefixedIdentifier(:final prefix, :final identifier)
      when identical(prefix, read) =>
    identifier,
  PropertyAccess(:final target, :final propertyName)
      when identical(target, read) =>
    propertyName,
  MethodInvocation(:final target, :final methodName)
      when identical(target, read) =>
    methodName,
  _ => null,
};

/// Whether [read] is compared by identity: by `==`, `!=` or `identical`.
bool _isCompared(Expression read) {
  final parent = read.parent;
  if (parent is BinaryExpression) {
    final operator = parent.operator.lexeme;
    return operator == '==' || operator == '!=';
  }
  final call = parent is ArgumentList ? parent.parent : null;
  return call is MethodInvocation &&
      call.methodName.name == 'identical' &&
      (call.methodName.element?.library?.isDartCore ?? false);
}

/// Whether [member], named on a job, reads it and gives it nowhere: a member
/// async_job, solo or `Object` declares, none of which starts the job of
/// `child` or `job`. One of an extension of the user's own may do anything
/// with it.
bool _isReadOfAJob(SimpleIdentifier member) {
  final element = member.element;
  return isFromJobPackages(element) || (element?.library?.isDartCore ?? false);
}

/// Whether [start] runs the job [made] makes in the job of the body that
/// makes it: a start on the context of that body, or on the context of a
/// body that runs in the same job, a child written right there and started
/// in place, `ctx.run(ctx.child((inner) async { await inner.run(kid); }))`.
///
/// The context of a local function every call of which gives it a context,
/// `launch(ctx)`, stands for the contexts given: the start counts when a
/// start at each call on the context given there does. A call in a function
/// that calls itself on the way is a way round, and counts as the other
/// calls of that function do; with no other way in, nothing counts.
bool _startsInTheJob(_Start start, MethodInvocation made) =>
    !start.queued && (_runsInTheJob(start.call, start.ctx, made, {}) ?? false);

/// Whether a start at [site] on [ctx] runs in the job of the body that makes
/// [made], as [_startsInTheJob] tells; `null` for a site reached only round
/// a function of [path], the local functions the walk is in.
bool? _runsInTheJob(
  AstNode site,
  Element? ctx,
  MethodInvocation made,
  Set<FunctionExpression> path,
) {
  final maker = _jobBodyAround(made);
  if (maker == null) return false;
  if (ctx == _contextOfBody(maker)) return true;
  var inChain = false;
  AstNode? owner;
  for (final body in _bodiesOfTheJob(site)) {
    if (identical(body, maker)) inChain = true;
    if (_contextOfBody(body) == ctx) owner ??= body;
  }
  if (inChain && owner != null) return true;
  if (owner is! FunctionExpression || ctx == null) return false;
  if (path.contains(owner)) return null;
  final calls = _callsGivingTheContext(owner, ctx);
  if (calls == null) return false;
  path.add(owner);
  var known = false;
  try {
    for (final (:call, ctx: given) in calls) {
      final inJob = _runsInTheJob(call, given, made, path);
      if (inJob == false) return false;
      if (inJob ?? false) known = true;
    }
  } finally {
    path.remove(owner);
  }
  return known ? true : null;
}

/// The calls that may run the local function [body] with its context [ctx],
/// its first positional parameter, each with the context it gives there,
/// `launch(ctx)` or `(launch)(ctx)`, through the local variables the name is
/// written to as well, `final kept = launch;`; `null` when a place of the
/// name does anything else or gives anything but a context, and for a
/// generator, whose call runs nothing.
List<({InvocationExpression call, Element ctx})>? _callsGivingTheContext(
  FunctionExpression body,
  Element ctx,
) {
  final first = body.parameters?.parameters.firstOrNull;
  if (body.body.isGenerator ||
      first == null ||
      !first.isPositional ||
      first.declaredFragment?.element != ctx) {
    return null;
  }
  final name = _keptOnce(body);
  if (name == null) return null;
  final names = [name];
  final seen = {name};
  final calls = <({InvocationExpression call, Element ctx})>[];
  while (names.isNotEmpty) {
    final reads = _readsOf(names.removeLast(), body);
    if (reads.isEmpty) return null;
    for (final read in reads) {
      final given = _asGiven(read);
      final call = _BodyGraph._invocationOf(given);
      if (call != null) {
        final context = _BodyGraph._contextGiven(call);
        if (context == null) return null;
        calls.add((call: call, ctx: context));
        continue;
      }
      final kept = _keptOnce(given);
      if (kept == null) return null;
      if (seen.add(kept)) names.add(kept);
    }
  }
  return calls;
}

/// The local name [function], a literal or a name, is kept under, as
/// [_keptName] tells, but not by an assignment whose value is used as well,
/// `(pending = launch)(ctx)`: that use is not followed.
Element? _keptOnce(Expression function) {
  final kept = _keptName(function);
  if (kept is! LocalFunctionElement && kept is! LocalVariableElement) {
    return null;
  }
  final write = _outerParentheses(function).parent;
  return write is AssignmentExpression && write.parent is! ExpressionStatement
      ? null
      : kept;
}

/// Whether [call] calls a member of solo that takes a job body: `child` or
/// `each` of a context, or `enqueue`, `job` and the other members of a
/// controller, a lane or a pool. A member a class of the user's own declares
/// counts only when it declares again one of solo of the same name: Dart has no
/// overloads.
bool _takesBody(MethodInvocation call) {
  final member = call.methodName.element;
  final owner = member?.enclosingElement;
  if (owner is! InterfaceElement) return false;
  final name = call.methodName.name;
  if (!_takingBodies.contains(name)) return false;
  if (isFromJobPackages(member)) return true;
  return owner.allSupertypes.any(
    (supertype) =>
        isFromJobPackages(supertype.element) &&
        supertype.element.getMethod(name) != null,
  );
}

/// The members of a context that start a child with the body given to them.
const _startingChildren = {'child', 'each'};

/// The members of solo that take a job body.
const _takingBodies = {
  'child',
  'each',
  'enqueue',
  'enqueueJob',
  'job',
  'collect',
  'accumulate',
};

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

/// [name] as it is given: with the parentheses around it, and with the
/// reference around the name of a generic function, `step<int>` or `step`
/// given where a function of no type parameters is expected.
Expression _asGiven(Expression name) {
  final at = _outerParentheses(name);
  final parent = at.parent;
  return parent is FunctionReference && identical(parent.function, at)
      ? _outerParentheses(parent)
      : at;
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

/// The simple identifiers that name the local [element] in the declaration
/// of the unit around [at], writes to it left out: a variable assigned in a
/// function nested in the one that declares it is seen too.
List<SimpleIdentifier> _readsOf(Element element, AstNode at) {
  final reads = _References(element);
  (_declarationInUnit(at) ?? at.root).accept(reads);
  return [
    for (final read in reads.found)
      if (!(read.parent is AssignmentExpression &&
          identical((read.parent! as AssignmentExpression).leftHandSide, read)))
        read,
  ];
}

/// The call [waited] waits for, the final local variables it names read by
/// [valueOf].
QueueWait? _queueWaitOf(
  Expression waited,
  Expression? Function(SimpleIdentifier name) valueOf,
) {
  var node = waited.unParenthesized;
  var held = false;
  if (node is SimpleIdentifier) {
    final value = valueOf(node);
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
      final value = valueOf(job);
      if (value == null) return null;
      job = _jobMade(value);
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

/// The lane field the body given to [call] runs in: the one [call] queues its
/// job in, or the one of an accumulator `collect` or `accumulate` makes, whose
/// handler runs there.
Element? _laneOfBody(MethodInvocation call) =>
    const {'collect', 'accumulate'}.contains(call.methodName.name)
    ? _laneField(call.realTarget)
    : _laneQueuedBy(call);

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

/// A job body queued here, as [queuedBodyOf] gives it.
final class QueuedBody {
  /// A body with the context [ctx] that runs in the lane field [lane] gives.
  QueuedBody(this.ctx, Element? Function() lane) : _findLane = lane;

  /// The context the body takes.
  final Element ctx;

  final Element? Function() _findLane;
  ({Element? lane})? _found;

  /// The lane field the body runs in, or `null` when it is not known.
  ///
  /// It is asked for apart from the body: the lane of a job is the one of the
  /// body that starts it, which may be in a cycle with it, and a cycle of
  /// lanes must not make the body unknown. A body in a cycle has no lane,
  /// whichever of the cycle is asked first: one without a lane gives none to
  /// the rest.
  Element? get lane {
    if (_found case final found?) return found.lane;
    _found = (lane: null);
    final lane = _findLane();
    _found = (lane: lane);
    return lane;
  }
}

/// The job body of this controller that waits for [node], when the file
/// shows there is one: its context, and the lane field the body runs in.
///
/// [node] is in the body itself, in the actions of waiting calls on its context
/// or in its cleanup, which the queue waits for as well. The body is given
/// right there to `enqueue`, `job` or another member
/// of solo on this controller or on a lane field, or to `child` or `each` of
/// the context of a body queued here; the class or the mixin around is a
/// controller. A child runs where its parent does: the child of a job of
/// another controller runs there. A body kept under a local name, given to
/// anything else, a method of the user's own included, or to no call is not
/// known to run here. A method is a body where every place its name is given is
/// such a call.
///
/// The lane is the one of `enqueue`, `collect` or `accumulate` the body is
/// given to; a child, a handler of `each` and a body given to `job` run in the
/// lane of the body whose job starts them, or in the one `enqueueJob` queues
/// them in. It is `null` where none is seen or the starts give two. A rule that
/// reports a wait for the own queue or the own lane looks at this body, and
/// a rule that leaves a wait for the own lane to it asks the same.
///
/// A body that names its context `_` counts as one that names it, and one
/// that types it as a `JobContext` as one that takes a `SoloContext`: the
/// place it is given to decides where it runs.
///
/// A pool is a lane here: a body given to `enqueue` of a pool field has
/// that field for its lane, and [isPoolField] tells the pool apart.
QueuedBody? queuedBodyOf(AstNode node) {
  final around = controllerAround(node);
  if (!isSolo(around) && !isSoloController(around)) return null;
  final crossed = <Element>[];
  var fromCleanup = false;
  for (var at = node.parent; at != null; at = at.parent) {
    if (at is MethodDeclaration) {
      final ctx = jobContextOfMethod(at, wildcard: true);
      if (ctx == null) return null;
      if (!crossed.every((c) => c == ctx)) return null;
      return _queuedByName(at, ctx);
    }
    if (at is! FunctionExpression) continue;
    final ctx = jobContextOf(at, wildcard: true);
    if (ctx != null) {
      if (!crossed.every((c) => c == ctx)) return null;
      return _queuedHere(at, ctx);
    }
    final cleanup = cleanupContext(at);
    final through = cleanup ?? waitingContext(at);
    if (through != null) {
      crossed.add(through);
      fromCleanup = cleanup != null;
      continue;
    }
    // A cleanup registered from a cancellation callback, or from unattended
    // work that runs right at the call, is the job's all the same: the job
    // waits for it. Anything else in such a callback the job does not wait
    // for.
    // The cleanup stays the job's through callbacks nested in each other,
    // `onCancel(() => ctx.unattended(() { ctx.onDispose(...); }))`.
    final registering = fromCleanup ? _registeringCallback(at) : null;
    if (registering == null) return null;
    crossed.add(registering);
  }
  return null;
}

/// The context [callback] is given to as `onCancel(...)`, as `onCancel:` of
/// its `join`, or as `unattended(...)` when it runs to its end at the call:
/// not `async`. Parentheses around [callback] and a condition that picks it
/// change nothing.
Element? _registeringCallback(FunctionExpression callback) {
  AstNode given = callback;
  var at = callback.parent;
  while (at is ParenthesizedExpression ||
      (at is ConditionalExpression && at.condition != given)) {
    given = at!;
    at = at.parent;
  }
  // A named argument is the node between the value and the list.
  final list = at is ArgumentList ? at : at?.parent;
  if (list is! ArgumentList) return null;
  final call = list.parent;
  if (call is! MethodInvocation) return null;
  final ctx = contextNamed(call.realTarget);
  if (ctx == null) return null;
  if (!identical(at, list)) {
    return namedValue(list, 'onCancel') == given &&
            callsOn(call, ctx, const {'join'})
        ? ctx
        : null;
  }
  if (firstPositional(list) != given) return null;
  if (callsOn(call, ctx, const {'onCancel'})) return ctx;
  return callsOn(call, ctx, const {'unattended'}) &&
          !callback.body.isAsynchronous
      ? ctx
      : null;
}

/// [method], a job body written as a method, with its context [ctx] when
/// every place it is given by its name queues it on this controller or on a
/// lane field; with the lane when all of them queue it in the same one.
///
/// A method given to `child` or `each` of the context of a body queued here
/// is queued here too. A method torn off another object or `super`, called by
/// its name, kept in a variable, given to anything else, or not given at all
/// is not seen as queued; neither is one whose child gives it again, at any
/// depth: the walk of such a cycle ends, and the rule keeps quiet.
QueuedBody? _queuedByName(MethodDeclaration method, Element ctx) {
  final known = _queuedMethods[method];
  if (known != null) return known.queued;
  // Read while it is being read: a cycle, which answers `null`. Every place
  // must queue the method, so the answer of each method in the cycle is
  // `null` whichever of them is read first.
  _queuedMethods[method] = (queued: null);
  final queued = _queuedByEveryPlace(method, ctx);
  _queuedMethods[method] = (queued: queued);
  return queued;
}

QueuedBody? _queuedByEveryPlace(MethodDeclaration method, Element ctx) {
  final element = method.declaredFragment?.element.baseElement;
  if (element == null) return null;
  final uses = _References(element);
  method.root.accept(uses);
  if (uses.found.isEmpty) return null;
  final places = <QueuedBody>[];
  for (final use in uses.found) {
    if (_ofAnotherObject(use)) return null;
    if (_fromAnotherDeclaration(use, method)) return null;
    final here = _queuedAt(_wholeName(use), ctx);
    if (here == null) return null;
    places.add(here);
  }
  // Queued in two lanes, it runs in either: which is not known.
  return QueuedBody(ctx, () {
    final lanes = {for (final place in places) place.lane};
    return lanes.length == 1 ? lanes.single : null;
  });
}

/// Whether [use] names [method] in another declaration of the unit: a static
/// method given from another class is queued there, and an inherited one runs
/// with `this` of the class that gives it, where what it calls on `this` may
/// be overridden.
bool _fromAnotherDeclaration(SimpleIdentifier use, MethodDeclaration method) =>
    _declarationInUnit(use) != _declarationInUnit(method);

/// Whether [use] names the method on another object: `other._read` runs
/// with `other` for `this`, and what `super.step` calls may be overridden.
/// `Desk._write` of a static method is taken.
bool _ofAnotherObject(SimpleIdentifier use) => switch (use.parent) {
  final PrefixedIdentifier parent =>
    identical(parent.identifier, use) &&
        parent.prefix.element is! InterfaceElement,
  final PropertyAccess parent =>
    identical(parent.propertyName, use) && parent.realTarget is! ThisExpression,
  _ => false,
};

/// The name of a method [use] is part of: `Desk._write` and `this._write`
/// are given as a whole.
Expression _wholeName(SimpleIdentifier use) => switch (use.parent) {
  final PrefixedIdentifier whole when identical(whole.identifier, use) => whole,
  final PropertyAccess whole when identical(whole.propertyName, use) => whole,
  _ => use,
};

/// [method] as [queuedBodyOf] gives it, when it assigns to its context,
/// `ctx = parent;`: its own waits are the queue's, but what its context names
/// is not known.
QueuedBody? queuedAssigning(MethodDeclaration method) {
  final around = controllerAround(method.body);
  if (!isSolo(around) && !isSoloController(around)) return null;
  final ctx = jobContextOfMethod(method, wildcard: true, assigned: true);
  return ctx == null ? null : _queuedByName(method, ctx);
}

/// The calls the name of [method] is given to in its file, `step`,
/// `this.step` or `step<int>`; `null` when a place names it otherwise, on
/// another object or by `super` included, or when no place names it.
List<MethodInvocation>? callsGivenTheMethod(MethodDeclaration method) {
  final element = method.declaredFragment?.element.baseElement;
  if (element == null) return null;
  final uses = _References(element);
  method.root.accept(uses);
  final calls = <MethodInvocation>[];
  for (final use in uses.found) {
    if (_ofAnotherObject(use)) return null;
    final call = _callTaking(_asGiven(_wholeName(use)));
    if (call == null) return null;
    calls.add(call);
  }
  return calls.isEmpty ? null : calls;
}

/// What [_queuedByName] found for a method, for the time its unit lives.
final _queuedMethods = Expando<({QueuedBody? queued})>();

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

/// [body], a literal, with its context [ctx] when it is given right there to
/// a member of solo on this controller or on a lane field, or to `child` or
/// `each` of the context of a body queued here; with the lane field it runs in,
/// a pool field included.
QueuedBody? _queuedHere(Expression body, Element ctx) => _queuedAt(body, ctx);

/// [given], a body or the name of a method, with its context [ctx] when it
/// is given right there to a member of solo on this controller or on a lane
/// field, or to `child` or `each` of the context of a body queued here.
QueuedBody? _queuedAt(Expression given, Element ctx) {
  final call = _callTaking(_asGiven(given));
  if (call == null || !_takesBody(call)) return null;
  final target = call.realTarget;
  if (target != null && isJobContext(target.staticType)) {
    // `outer.child(...)`: here when `outer` is the context of a body queued
    // here, not of a job of another controller, and the child is seen
    // started: in that job, in its lane, or queued by `enqueueJob`.
    final outer = queuedBodyOf(call);
    if (outer == null || contextNamed(target.unParenthesized) != outer.ctx) {
      return null;
    }
    if (call.methodName.name != 'child') {
      return QueuedBody(ctx, () => outer.lane);
    }
    final starts = _startsOf(call);
    if (starts == null) return null;
    return QueuedBody(ctx, () => _laneOfStarts(starts, call, () => outer.lane));
  }
  return _queuedOnController(given, ctx);
}

/// [given], a body or the name of a method, with its context [ctx] when it
/// is given right there to a member of solo on this controller or on a lane
/// field; with the lane field it runs in.
QueuedBody? _queuedOnController(Expression given, Element ctx) {
  final call = _callTaking(_asGiven(given));
  if (call == null || !_takesBody(call)) return null;
  // A job `job(...)` makes runs here once started; one a function returns
  // its caller starts, as a method of the controller has it.
  final here = _onThisController(call);
  if (!here && _laneField(call.realTarget) == null) return null;
  if (call.methodName.name == 'job') {
    final uses = _jobUsesOf(call);
    if (uses == null || !uses.returned && uses.starts.isEmpty) return null;
    Element? around() => queuedBodyOf(call)?.lane;
    return QueuedBody(ctx, () => _laneOfStarts(uses.starts, call, around));
  }
  return QueuedBody(ctx, () => here ? null : _laneOfBody(call));
}

/// The lane field the job [made] makes runs in when every one of [starts]
/// brings it to the same one: `enqueueJob` of the field, or a start in the
/// job of the body that makes it, which runs in the lane [around] gives.
Element? _laneOfStarts(
  List<_Start> starts,
  MethodInvocation made,
  Element? Function() around,
) {
  jobLanesAsked++;
  // Asked once: each job around is asked for its starts by that, so once for
  // each start would double at every level.
  late final inTheJob = around();
  final lanes = {
    for (final start in starts)
      if (start.queued)
        _laneQueuedBy(start.call)
      else if (_startsInTheJob(start, made))
        inTheJob
      else
        null,
  };
  return lanes.length == 1 ? lanes.single : null;
}

/// How many times a job was asked for the lane its starts bring it to: a test
/// reads it to see that jobs in jobs are not asked anew for each start.
int jobLanesAsked = 0;

/// The context whose child [call] starts with the body given to it: a
/// member of solo on a context that takes a body, `child` or `each`; `null`
/// for any other call.
Element? childStartedBy(MethodInvocation call) =>
    _takesBody(call) ? contextNamed(call.realTarget?.unParenthesized) : null;

/// The calls the local name of [body] is given to right there, when it is
/// kept under one.
Iterable<MethodInvocation> callsGivenTheName(Expression body) {
  final kept = _keptName(body);
  if (kept == null) return const [];
  return [for (final use in _readsOf(kept, body)) ?_callTaking(_asGiven(use))];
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
  // brings no job by that path.
  if (!seen.add(method.baseElement)) return false;
  try {
    final finder = _MethodFinder(method.baseElement);
    root.accept(finder);
    final declaration = finder.found;
    final body = declaration?.body;
    if (declaration == null || body == null) return false;
    // A method read before, from another branch, gives what it gave then:
    // read anew, a chain of methods that call the one before in both
    // branches of `?:` doubled at every level. The answer does not hang on
    // the order of reading: every value must bring a job, so a method in a
    // cycle brings none whichever method of it is read first, and a method
    // out of every cycle never meets [seen].
    final known = _queuesHereFound[declaration] ??= {};
    if (known[held] case final answer?) return answer;
    methodBodiesRead++;
    final values = returnedValues(body);
    return known[held] =
        values.isNotEmpty &&
        values.every((value) => _queuedHereBy(root, value, seen, held: held));
  } finally {
    seen.remove(method.baseElement);
  }
}

/// How many bodies of methods have been read to tell whether they bring a job
/// of this controller: a test reads it to see that a method read before is
/// not read again.
int methodBodiesRead = 0;

/// What [_queuesHere] found for a method, by whether the job is held, for the
/// time its unit lives.
final _queuesHereFound = Expando<Map<bool, bool>>();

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

/// Whether the value of the job [function] makes, a function or a method,
/// leaves the queue unwaited by any job of it: every place gives [function]
/// to `enqueue`, or to `child` of a context written right in a start of it,
/// `ctx.run(ctx.child(step))` with nothing else given to `run`, which such a
/// function whose value is a future too returns, through `await` and the
/// branches of a condition.
///
/// A child held in a name may be read again, and what `run` is given besides
/// may wait for its value.
bool valueLeavesTheQueue(AstNode function) => _valueLeaves(function, {});

bool _valueLeaves(AstNode function, Set<AstNode> path) {
  if (path.contains(function)) return false;
  final given = _placesGiven(function);
  if (given == null || given.isEmpty) return false;
  path.add(function);
  try {
    for (final place in given) {
      final call = _callTaking(place);
      if (call == null || !_takesBody(call)) return false;
      final name = call.methodName.name;
      if (name == 'enqueue') continue;
      if (name != 'child') return false;
      final run = _outerParentheses(call).parent?.parent;
      if (run is! MethodInvocation ||
          run.methodName.name != 'run' ||
          run.argumentList.arguments.length != 1 ||
          !identical(
            firstPositional(run.argumentList)?.unParenthesized,
            call,
          ) ||
          contextNamed(run.realTarget?.unParenthesized) == null) {
        return false;
      }
      final body = run.thisOrAncestorOfType<FunctionBody>();
      final around = body?.parent;
      if (body == null ||
          around == null ||
          !_returnedLeaves(body).any((value) => identical(value, run)) ||
          !_valueIsAFuture(around) ||
          !_valueLeaves(around, path)) {
        return false;
      }
    }
    return true;
  } finally {
    path.remove(function);
  }
}

/// The values [body] returns, through parentheses, the branches of a
/// condition and, in an async body, `await`.
Iterable<Expression> _returnedLeaves(FunctionBody body) sync* {
  Iterable<Expression> leaves(Expression value) sync* {
    final node = value.unParenthesized;
    if (node is ConditionalExpression) {
      yield* leaves(node.thenExpression);
      yield* leaves(node.elseExpression);
    } else if (node is AwaitExpression && body.isAsynchronous) {
      yield* leaves(node.expression);
    } else {
      yield node;
    }
  }

  for (final value in returnedValues(body)) {
    yield* leaves(value);
  }
}

/// The expressions [function] is given as: a literal itself, every read of
/// the local name it is kept under, every use of a method's name; `null`
/// where a place is not followed.
List<Expression>? _placesGiven(AstNode function) {
  final List<Expression> first;
  if (function is FunctionExpression) {
    first = [_outerParentheses(function)];
  } else if (function is MethodDeclaration) {
    final element = function.declaredFragment?.element.baseElement;
    if (element == null) return null;
    final uses = _References(element);
    function.root.accept(uses);
    if (uses.found.any(
      (use) => _ofAnotherObject(use) || _fromAnotherDeclaration(use, function),
    )) {
      return null;
    }
    first = [for (final use in uses.found) _asGiven(_wholeName(use))];
  } else {
    return null;
  }
  // A place that keeps the function under a local name gives it through
  // every read of that name, `final kept = step;`.
  final places = <Expression>[];
  final names = <Element>{};
  final pending = [...first];
  while (pending.isNotEmpty) {
    final place = pending.removeLast();
    final kept = _keptName(place);
    if (kept == null) {
      places.add(place);
    } else if (kept is! LocalFunctionElement && kept is! LocalVariableElement) {
      return null;
    } else if (names.add(kept)) {
      final reads = _readsOf(kept, place);
      if (reads.isEmpty) return null;
      pending.addAll(reads.map(_asGiven));
    }
  }
  return places;
}

/// Whether the value of the job of [function] is a future: it returns a
/// future of a future.
bool _valueIsAFuture(AstNode function) {
  final returned = switch (function) {
    FunctionExpression() => function.declaredFragment?.element.returnType,
    MethodDeclaration() => function.declaredFragment?.element.returnType,
    _ => null,
  };
  return returned is InterfaceType &&
      returned.isDartAsyncFuture &&
      switch (returned.typeArguments.firstOrNull) {
        final InterfaceType value => value.isDartAsyncFuture,
        _ => false,
      };
}
