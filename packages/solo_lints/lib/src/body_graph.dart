part of 'context.dart';

/// Where a function of a unit runs, as the graph of its bodies tells it: in
/// the queue of the controller around, in `lane` when that is one lane field,
/// and as a cleanup of its job when a place of it runs it as one.
typedef GraphRun = ({Element? lane, bool cleanup});

/// How many places and functions the graphs of bodies have visited: a test
/// reads it to see that a graph is built in steps that grow with its size,
/// not with the paths through it.
int bodyGraphSteps = 0;

/// The graph of each unit, built once on the first question.
final _graphs = Expando<_BodyGraph>('body graphs');

_BodyGraph _graphOf(AstNode node) =>
    _graphs[node.root] ??= _BodyGraph(node.root);

/// Where the function around [node] runs, when the graph of the unit tells
/// it and [queuedBodyOf] does not: a body or a part of one given by a closed
/// local name, or a literal under such a function.
///
/// A name is closed when every write to it in the file is seen and gives it a
/// function: a local function, or a local variable written only with function
/// literals and other closed names.
///
/// Each read of a closed name is a place of the functions it holds, and so
/// is the one place of a literal: given to
/// `enqueue` or another member of solo of this controller or of a lane field,
/// to `child` or `each` of a context, the child started right there; as the
/// action or the cleanup of a waiting call that is waited for, or as a
/// cleanup; or, a name of a body, called with the context of the function
/// around while that waits for the call. A function runs in the queue when
/// each place of it does, and a cycle of functions when each place it is
/// reached from outside does: a cycle with no way in runs nowhere known.
/// A method is taken as [queuedBodyOf] takes it.
GraphRun? graphRunOf(AstNode node) {
  final around = _functionAround(node);
  return around is FunctionExpression ? _graphOf(node).runOf(around) : null;
}

/// Whether [made], a call a variable holds, is made in the job that runs
/// [node], as the graph of the unit tells it: in a function every way to
/// [node] goes through, or in the initializer of a `late` variable all of
/// whose reads are in the function around [node], given in one place only.
bool madeInTheJobOf(AstNode made, Expression node) =>
    _graphOf(node).madeInTheJob(made, node);

/// The functions the closed local name [name] holds, as the graph of the unit
/// tells it; empty when the name is not closed.
List<FunctionExpression> functionsNamed(SimpleIdentifier name) =>
    _graphOf(name).functionsHeldBy(name.element);

/// The nearest function or method around [node].
AstNode? _functionAround(AstNode node) => node.parent?.thisOrAncestorMatching(
  (at) => at is FunctionExpression || at is MethodDeclaration,
);

/// The members of a child that read it without handing it on.
const _readsOfAChild = {'value', 'done', 'outcome', 'ignoreFailure', 'cancel'};

/// One place a function is given or called at.
final class _Place {
  /// A place whose answer is [fixed]: a queue, another controller, or
  /// anything not known when [fixed] is `null`.
  _Place.fixed(this.fixed, this.at)
    : owner = null,
      ctx = null,
      cleanup = false,
      part = false;

  /// A place in [owner] on its context [ctx], where the function runs where
  /// [owner] does: [part] when it is given there as an action of a waiting
  /// call or a cleanup, and [cleanup] when it runs as a cleanup.
  _Place.on(
    this.owner,
    this.ctx,
    this.at, {
    this.part = false,
    this.cleanup = false,
  }) : fixed = null;

  final AstNode? owner;
  final GraphRun? fixed;
  final Element? ctx;
  final bool cleanup;
  final AstNode? at;
  final bool part;
}

final class _BodyGraph {
  _BodyGraph(AstNode root) {
    root.accept(_names);
    _solve();
  }

  final _names = _Names();

  /// The places of each function the graph answers for.
  final _places = <FunctionExpression, List<_Place>>{};

  /// The context of each part, named by all of its places.
  final _partContext = <FunctionExpression, Element?>{};

  /// The answers: for a function [queuedBodyOf] knows, its answer.
  final _runs = <FunctionExpression, GraphRun?>{};

  /// The functions [queuedBodyOf] knows.
  final _known = <FunctionExpression>{};

  /// The functions every way to each function the graph answers for goes
  /// through, itself included.
  final _jobs = <FunctionExpression, Set<AstNode>>{};

  /// The order the graph was answered in: each cycle after those it is
  /// reached from.
  final _order = <List<FunctionExpression>>[];

  GraphRun? runOf(FunctionExpression function) => _runs[function];

  bool madeInTheJob(AstNode made, Expression node) {
    final around = _functionAround(node);
    if (around is! FunctionExpression) return false;
    if (_known.contains(around)) {
      final bodies = _heldJobOf(around);
      return bodies != null && bodies.any((body) => _encloses(body, made));
    }
    if (_runs[around] == null) return false;
    final bodies = _jobs[around] ?? {around};
    if (bodies.any((body) => _encloses(body, made))) return true;
    final variable = _heldVariable(node);
    return variable != null && _lateIn(variable, made, around);
  }

  /// For [literal], a body [queuedBodyOf] knows given to `job(...)` of this
  /// controller or of a lane field and held in a final variable the
  /// function that makes it starts: [literal] and the functions every way
  /// to it goes through. `null` for any other body.
  Set<AstNode>? _heldJobOf(FunctionExpression literal) {
    final given = _outerParentheses(literal);
    final call = _callTaking(given);
    if (call == null ||
        !_takesBody(call) ||
        call.methodName.name != 'job' ||
        !(_onThisController(call) || _laneField(call.realTarget) != null)) {
      return null;
    }
    Set<AstNode>? through;
    for (final place in _jobPlaces(call)) {
      if (place.owner == null || _valueOf(place) == null) return null;
      final before = _jobsBefore(place);
      if (before == null) return null;
      through = through == null ? before.toSet() : through.intersection(before);
    }
    return {literal, ...?through};
  }

  List<FunctionExpression> functionsHeldBy(Element? name) {
    if (name == null || !_closed(name, {})) return const [];
    final found = <FunctionExpression>[];
    _heldBy(name, found, {});
    return found;
  }

  void _heldBy(
    Element name,
    List<FunctionExpression> found,
    Set<Element> seen,
  ) {
    if (!seen.add(name)) return;
    final local = _names.localFunctions[name];
    if (local != null) found.add(local);
    for (final write in _names.writes[name] ?? const <Expression?>[]) {
      final value = write?.unParenthesized;
      if (value is FunctionExpression) found.add(value);
      if (value is SimpleIdentifier && value.element != null) {
        _heldBy(value.element!, found, seen);
      }
    }
  }

  /// The variable [node] reads a held job or future from: `done`, or `job`
  /// of `job.value`.
  static Element? _heldVariable(Expression node) =>
      switch (node.unParenthesized) {
        final SimpleIdentifier name => name.element,
        PrefixedIdentifier(:final prefix) => prefix.element,
        PropertyAccess(:final realTarget) =>
          switch (realTarget.unParenthesized) {
            final SimpleIdentifier name => name.element,
            _ => null,
          },
        _ => null,
      };

  /// Whether [made], in the initializer of the `late` [variable], is first
  /// run within the job of [body]: the variable is declared in the function
  /// that gives [body] in its one place, not in a loop there, and every read
  /// of it is in [body].
  bool _lateIn(Element variable, AstNode made, FunctionExpression body) {
    if (variable is! LocalVariableElement || !variable.isLate) return false;
    final declaration = _names.declarations[variable];
    final places = _places[body];
    final initializer = declaration?.initializer;
    if (declaration == null ||
        initializer == null ||
        !_encloses(initializer, made) ||
        places == null ||
        places.length != 1) {
      return false;
    }
    final at = places.single.at;
    final declaring = _functionAround(declaration);
    if (at == null || declaring == null || _functionAround(at) != declaring) {
      return false;
    }
    var node = at.parent;
    while (node != declaring) {
      if (node == null ||
          node is ForStatement ||
          node is WhileStatement ||
          node is DoStatement ||
          node is ForElement) {
        return false;
      }
      node = node.parent;
    }
    return (_names.reads[variable] ?? const []).every(
      (read) => _encloses(body, read),
    );
  }

  void _solve() {
    for (final function in _names.functions) {
      final known = _knownRun(function);
      if (known != null) {
        _known.add(function);
        _runs[function] = known;
      } else {
        _places[function] = _placesOf(function);
      }
    }
    for (final MapEntry(key: function, value: places) in _places.entries) {
      if (jobContextOf(function, wildcard: true) != null) continue;
      final contexts = {
        for (final place in places)
          if (place.part) place.ctx else null,
      };
      _partContext[function] = contexts.length == 1 ? contexts.single : null;
    }
    _Cycles(this).run();
    _order.forEach(_answer);
    _dominate();
  }

  /// The answer of [queuedBodyOf] for a body it knows.
  static GraphRun? _knownRun(FunctionExpression function) {
    if (jobContextOf(function, wildcard: true) == null) return null;
    final known = queuedBodyOf(function.body);
    return known == null ? null : (lane: known.lane, cleanup: false);
  }

  /// The context of [owner], the function or method a place is in.
  Element? _contextOf(AstNode owner) => switch (owner) {
    final MethodDeclaration method => jobContextOfMethod(
      method,
      wildcard: true,
    ),
    final FunctionExpression function =>
      jobContextOf(function, wildcard: true) ?? _partContext[function],
    _ => null,
  };

  /// What [place] gives, when the answers of the functions before it are
  /// known; `null` for not in the queue.
  GraphRun? _valueOf(_Place place) {
    bodyGraphSteps++;
    final owner = place.owner;
    if (owner == null) return place.fixed;
    if (_contextOf(owner) != place.ctx) return null;
    final GraphRun? run;
    if (owner is MethodDeclaration) {
      final known = queuedBodyOf(owner.body);
      run = known == null ? null : (lane: known.lane, cleanup: false);
    } else {
      run = _runs[owner as FunctionExpression];
    }
    if (run == null) return null;
    return (lane: run.lane, cleanup: run.cleanup || place.cleanup);
  }

  /// Answers the functions of [cycle] at once: they run in the queue when
  /// every place they are reached at from outside does.
  void _answer(List<FunctionExpression> cycle) {
    final members = cycle.toSet();
    final values = <GraphRun>[];
    var inside = false;
    var cleanup = false;
    var known = true;
    for (final function in cycle) {
      for (final place in _places[function]!) {
        final owner = place.owner;
        if (owner is FunctionExpression && members.contains(owner)) {
          bodyGraphSteps++;
          inside = true;
          if (_contextOf(owner) != place.ctx) known = false;
          cleanup = cleanup || place.cleanup;
          continue;
        }
        final value = _valueOf(place);
        if (value == null) {
          known = false;
        } else {
          values.add(value);
        }
      }
    }
    GraphRun? run;
    if (known && values.isNotEmpty) {
      final lanes = {for (final value in values) value.lane};
      run = (
        lane: lanes.length == 1 ? lanes.single : null,
        cleanup: cleanup || values.any((value) => value.cleanup),
      );
    }
    assert(inside || cycle.length == 1, 'a cycle of one function or more');
    for (final function in cycle) {
      _runs[function] = run;
    }
  }

  /// The functions every way to each answered function goes through: a
  /// call held in a variable and made in one of them is made in its job.
  void _dominate() {
    for (var changed = true; changed;) {
      changed = false;
      for (final cycle in _order) {
        for (final function in cycle) {
          if (_runs[function] == null) continue;
          Set<AstNode>? through;
          for (final place in _places[function]!) {
            bodyGraphSteps++;
            final before = _jobsBefore(place);
            if (before == null) continue;
            through = through == null
                ? before.toSet()
                : through.intersection(before);
          }
          final now = {function, ...?through};
          final was = _jobs[function];
          if (through != null && (was == null || was.length != now.length)) {
            _jobs[function] = now;
            changed = true;
          }
        }
      }
    }
  }

  /// The functions every way to [place] goes through, or `null` while they
  /// are not known yet: every function, as far as the place tells.
  Set<AstNode>? _jobsBefore(_Place place) {
    final owner = place.owner;
    if (owner == null) return const {};
    if (owner is MethodDeclaration) return {owner};
    final function = owner as FunctionExpression;
    if (_known.contains(function)) {
      return {function, ..._bodiesOfTheJob(function.body)};
    }
    return _jobs[function];
  }

  /// The places of [function], which [queuedBodyOf] does not know.
  List<_Place> _placesOf(FunctionExpression function) {
    final places = <_Place>[];
    final outer = _outerParentheses(function);
    final declaration = outer.parent;
    final kept = declaration is FunctionDeclaration
        ? declaration.declaredFragment?.element
        : _writtenTo(outer);
    if (_assignedAndUsed(outer)) places.add(_Place.fixed(null, outer));
    if (kept == null) {
      places.addAll(_classify(outer, function, named: false));
    } else if (kept is LocalFunctionElement || kept is LocalVariableElement) {
      _readsAsPlaces(kept, function, places, {kept});
    } else {
      places.add(_Place.fixed(null, outer));
    }
    return places;
  }

  /// Adds the places of [function] that read [name], through other closed
  /// names a read is written to.
  void _readsAsPlaces(
    Element name,
    FunctionExpression function,
    List<_Place> places,
    Set<Element> seen,
  ) {
    if (!_closed(name, {})) {
      places.add(_Place.fixed(null, null));
      return;
    }
    for (final read in _names.reads[name] ?? const <SimpleIdentifier>[]) {
      final given = _asGiven(read);
      final written = _writtenTo(given);
      if (_assignedAndUsed(given)) places.add(_Place.fixed(null, given));
      if (written == null) {
        places.addAll(_classify(given, function, named: true));
      } else if (written is LocalVariableElement) {
        if (seen.add(written)) {
          _readsAsPlaces(written, function, places, seen);
        }
      } else {
        places.add(_Place.fixed(null, given));
      }
    }
  }

  /// Whether [given] is assigned by `=` in an assignment whose value is used
  /// as well, `(pending = finish)()`: that use is a place not followed.
  static bool _assignedAndUsed(Expression given) {
    final assignment = given.parent;
    if (assignment is! AssignmentExpression ||
        !identical(assignment.rightHandSide, given)) {
      return false;
    }
    final used = _outerParentheses(assignment).parent;
    return used is! ExpressionStatement &&
        !(used is ForParts && used.updaters.contains(assignment));
  }

  /// The variable [given] is written to, as its initializer or by `=`.
  static Element? _writtenTo(Expression given) => switch (given.parent) {
    VariableDeclaration(:final initializer, :final declaredFragment)
        when identical(initializer, given) =>
      declaredFragment?.element,
    AssignmentExpression(:final rightHandSide, :final writeElement)
        when identical(rightHandSide, given) =>
      writeElement is SetterElement ? writeElement.variable : writeElement,
    _ => null,
  };

  final _closedNames = <Element, bool>{};

  /// Whether every write to [name] is seen and gives it a function.
  bool _closed(Element name, Set<Element> seen) {
    if (name is LocalFunctionElement) return true;
    if (name is! LocalVariableElement) return false;
    final known = _closedNames[name];
    if (known != null) return known;
    if (!seen.add(name)) return false;
    var closed = true;
    for (final write in _names.writes[name] ?? const <Expression?>[]) {
      final value = write?.unParenthesized;
      if (value is FunctionExpression) continue;
      final element = value is SimpleIdentifier ? value.element : null;
      if (element != null && _closed(element, seen)) continue;
      closed = false;
      break;
    }
    return _closedNames[name] = closed;
  }

  /// The place [given] is, a literal or a read of a closed name of
  /// [function].
  List<_Place> _classify(
    Expression given,
    FunctionExpression function, {
    required bool named,
  }) {
    bodyGraphSteps++;
    final call = _callTaking(given);
    if (call != null && _takesBody(call)) {
      final target = call.realTarget;
      if (target != null && isJobContext(target.staticType)) {
        final ctx = contextNamed(target.unParenthesized);
        final name = call.methodName.name;
        if (ctx == null ||
            !_startingChildren.contains(name) ||
            (name == 'child' && !_launched(call, ctx))) {
          return [_Place.fixed(null, call)];
        }
        return [_Place.on(_functionAround(call), ctx, call)];
      }
      final here = _onThisController(call) || _laneField(target) != null;
      if (here && call.methodName.name == 'job') return _jobPlaces(call);
      if (_onThisController(call)) {
        return [_Place.fixed((lane: null, cleanup: false), call)];
      }
      if (_laneField(target) != null) {
        return [
          _Place.fixed((lane: _laneQueuedBy(call), cleanup: false), call),
        ];
      }
      return [_Place.fixed(null, call)];
    }
    final cleanup = cleanupContext(given);
    final waiting = cleanup == null ? waitingContext(given) : null;
    final part = cleanup ?? waiting;
    if (part != null) {
      final waitingCall = _callOfArgument(given);
      if (waitingCall == null) return [_Place.fixed(null, given)];
      final owner = _functionAround(waitingCall);
      // A cleanup registered by itself runs always; one given to a waiting
      // call, and an action, only when the call is waited for.
      final registered = !_isNamed(_argumentOf(given));
      if (!(cleanup != null && registered) &&
          (owner == null || !_waited(waitingCall, owner))) {
        return [_Place.fixed(null, waitingCall)];
      }
      return [
        _Place.on(
          owner,
          part,
          waitingCall,
          part: true,
          cleanup: cleanup != null,
        ),
      ];
    }
    if (named && jobContextOf(function, wildcard: true) != null) {
      final invocation = _invocationOf(given);
      if (invocation != null) {
        final owner = _functionAround(invocation);
        final ctx = _contextGiven(invocation);
        if (owner != null && ctx != null && _waited(invocation, owner)) {
          return [_Place.on(owner, ctx, invocation)];
        }
      }
    }
    return [_Place.fixed(null, given)];
  }

  /// The places of a body given to [job], `job(...)` of this controller or
  /// of a lane field: the queue `enqueueJob` of this controller or of a lane
  /// field puts the job in, or the lane of the job whose context starts it
  /// as a child in the function that makes it, the job given right there or
  /// held in a final variable that is otherwise only read for its value, its
  /// outcome or to cancel it.
  List<_Place> _jobPlaces(MethodInvocation job) {
    final made = _outerParentheses(job);
    final parent = made.parent;
    if (parent is VariableDeclaration && identical(parent.initializer, made)) {
      final variable = parent.declaredFragment?.element;
      if (variable is! LocalVariableElement || !variable.isFinal) {
        return [_Place.fixed(null, job)];
      }
      final found = <_Place>[];
      for (final read in _names.reads[variable] ?? const <SimpleIdentifier>[]) {
        final outer = _outerParentheses(read);
        final place = _madeJobPlace(outer, job);
        if (place != null) {
          found.add(place);
        } else if (!_readsAChild(outer)) {
          return [_Place.fixed(null, job)];
        }
      }
      return found.isEmpty ? [_Place.fixed(null, job)] : found;
    }
    return [_madeJobPlace(made, job) ?? _Place.fixed(null, job)];
  }

  /// The place of the job [made] that [job] makes, when [made] is given to
  /// `enqueueJob` here or started by a context.
  _Place? _madeJobPlace(Expression made, MethodInvocation job) {
    final list = made.parent;
    final call = list?.parent;
    if (list is ArgumentList &&
        call is MethodInvocation &&
        firstPositional(list) == made &&
        call.methodName.name == 'enqueueJob' &&
        _takesBody(call)) {
      if (_onThisController(call)) {
        return _Place.fixed((lane: null, cleanup: false), job);
      }
      return _laneField(call.realTarget) == null
          ? _Place.fixed(null, job)
          : _Place.fixed((lane: _laneQueuedBy(call), cleanup: false), job);
    }
    final starter = _starter(made);
    if (starter == null) return null;
    final owner = _functionAround(job);
    if (_functionAround(starter.call) != owner) return null;
    return _Place.on(owner, starter.ctx, job);
  }

  /// Whether [read], a child or a job held in a variable, is only read for
  /// its value, its outcome or to cancel it.
  static bool _readsAChild(Expression read) => switch (read.parent) {
    PrefixedIdentifier(:final prefix, :final identifier) =>
      identical(prefix, read) && _readsOfAChild.contains(identifier.name),
    PropertyAccess(:final target, :final propertyName) =>
      identical(target, read) && _readsOfAChild.contains(propertyName.name),
    MethodInvocation(:final target, :final methodName) =>
      identical(target, read) && _readsOfAChild.contains(methodName.name),
    _ => false,
  };

  /// The call [given] calls: `step(ctx)` or `(step)(ctx)`.
  static InvocationExpression? _invocationOf(Expression given) =>
      switch (given.parent) {
        final MethodInvocation call
            when identical(call.methodName, given) && call.target == null =>
          call,
        final FunctionExpressionInvocation call
            when identical(call.function, given) =>
          call,
        _ => null,
      };

  /// The context [invocation] gives as its first argument.
  static Element? _contextGiven(InvocationExpression invocation) {
    final first = firstPositional(invocation.argumentList)?.unParenthesized;
    return first == null ? null : contextNamed(first);
  }

  /// The argument [given] is written as: itself, or the named argument it is
  /// the value of, through parentheses and conditions.
  static AstNode _argumentOf(Expression given) {
    var at = given;
    for (var parent = at.parent; parent != null; parent = at.parent) {
      if (parent is ParenthesizedExpression ||
          (parent is ConditionalExpression && parent.condition != at)) {
        at = parent as Expression;
      } else {
        break;
      }
    }
    final parent = at.parent;
    return parent == null || parent is ArgumentList ? at : parent;
  }

  /// Whether [argument] in an argument list is named: `dispose: ...`.
  static bool _isNamed(AstNode argument) {
    final name = argument.beginToken;
    final colon = name.next;
    return name.isIdentifier && colon != null && colon.type == TokenType.COLON;
  }

  /// The call [given] is an argument of, as [_argumentOf] finds it.
  static MethodInvocation? _callOfArgument(Expression given) {
    final list = _argumentOf(given).parent;
    final call = list?.parent;
    return list is ArgumentList && call is MethodInvocation ? call : null;
  }

  /// Whether the child [call] makes on [ctx] is started by that context in
  /// the function that makes it: given right there to its `run` or `start`,
  /// or put in a list literal given to its `runAll`; or held in a final
  /// variable started so, which is otherwise only read for its value, its
  /// outcome or to cancel it.
  bool _launched(MethodInvocation call, Element ctx) {
    final made = _outerParentheses(call);
    final owner = _functionAround(call);
    bool startsHere(Expression at) {
      final starter = _starter(at);
      return starter != null &&
          starter.ctx == ctx &&
          _functionAround(starter.call) == owner;
    }

    if (startsHere(made)) return true;
    final parent = made.parent;
    if (parent is! VariableDeclaration ||
        !identical(parent.initializer, made)) {
      return false;
    }
    final variable = parent.declaredFragment?.element;
    if (variable is! LocalVariableElement || !variable.isFinal) return false;
    var started = false;
    for (final read in _names.reads[variable] ?? const <SimpleIdentifier>[]) {
      final outer = _outerParentheses(read);
      if (startsHere(outer)) {
        started = true;
      } else if (!_readsAChild(outer)) {
        return false;
      }
    }
    return started;
  }

  /// The context that starts [made] and the call that does: `run` or
  /// `start` it is given to right there, or `runAll` of a list literal it is
  /// put in.
  static ({Element ctx, MethodInvocation call})? _starter(Expression made) {
    final parent = made.parent;
    if (parent is ArgumentList) {
      final call = parent.parent;
      if (call is! MethodInvocation || firstPositional(parent) != made) {
        return null;
      }
      final ctx = contextNamed(call.realTarget?.unParenthesized);
      return ctx != null && callsOn(call, ctx, const {'run', 'start'})
          ? (ctx: ctx, call: call)
          : null;
    }
    if (parent is! ListLiteral) return null;
    final list = _outerParentheses(parent);
    final arguments = list.parent;
    final call = arguments?.parent;
    if (arguments is! ArgumentList ||
        call is! MethodInvocation ||
        firstPositional(arguments) != list) {
      return null;
    }
    final ctx = contextNamed(call.realTarget?.unParenthesized);
    return ctx != null && callsOn(call, ctx, const {'runAll'})
        ? (ctx: ctx, call: call)
        : null;
  }

  /// Whether [owner] waits for [expression], written in it: under `await`,
  /// returned, held in a final variable it waits for, or a future of a group
  /// waited for together that it waits for.
  bool _waited(Expression expression, AstNode owner, [Set<Element>? seen]) {
    final at = _outerParentheses(expression);
    if (_functionAround(at) != owner) return false;
    final parent = at.parent;
    if (parent is AwaitExpression ||
        parent is ExpressionFunctionBody ||
        parent is ReturnStatement) {
      return true;
    }
    if (parent is VariableDeclaration && identical(parent.initializer, at)) {
      final variable = parent.declaredFragment?.element;
      if (variable is! LocalVariableElement || !variable.isFinal) return false;
      seen ??= {};
      if (!seen.add(variable)) return false;
      return (_names.reads[variable] ?? const <SimpleIdentifier>[]).any(
        (read) => _waited(read, owner, seen),
      );
    }
    if (parent is ListLiteral || parent is RecordLiteral) {
      // The list or the record given right there, or held in a final
      // variable a group reads.
      final literal = _outerParentheses(parent! as Expression);
      final holder = literal.parent;
      final given = <Expression>[literal];
      if (holder is VariableDeclaration &&
          identical(holder.initializer, literal)) {
        final variable = holder.declaredFragment?.element;
        if (variable is! LocalVariableElement || !variable.isFinal) {
          return false;
        }
        given
          ..clear()
          ..addAll(_names.reads[variable] ?? const <SimpleIdentifier>[]);
      }
      for (final each in given) {
        final group = _groupOf(each);
        if (group != null &&
            waitedTogether(group).any((part) => identical(part, at)) &&
            _waited(group, owner, seen)) {
          return true;
        }
      }
    }
    return false;
  }

  /// The group [literal] is the futures of: `Future.wait(literal)` or
  /// `literal.wait`, [literal] a list or a record or a name holding one.
  static Expression? _groupOf(Expression literal) {
    final outer = _outerParentheses(literal);
    final parent = outer.parent;
    if (parent is PropertyAccess &&
        identical(parent.target, outer) &&
        parent.propertyName.name == 'wait') {
      return parent;
    }
    if (parent is PrefixedIdentifier &&
        identical(parent.prefix, outer) &&
        parent.identifier.name == 'wait') {
      return parent;
    }
    final call = parent?.parent;
    return parent is ArgumentList && call is MethodInvocation ? call : null;
  }
}

/// Tarjan's walk of the functions the graph answers for: each cycle, a single
/// function too, comes after the cycles it is reached from, so its answer
/// comes after theirs.
final class _Cycles {
  _Cycles(this.graph);

  final _BodyGraph graph;
  final _index = <FunctionExpression, int>{};
  final _low = <FunctionExpression, int>{};
  final _stack = <FunctionExpression>[];
  final _onStack = <FunctionExpression>{};

  void run() {
    for (final function in graph._places.keys) {
      if (!_index.containsKey(function)) _visit(function);
    }
  }

  void _visit(FunctionExpression function) {
    bodyGraphSteps++;
    _index[function] = _low[function] = _index.length;
    _stack.add(function);
    _onStack.add(function);
    for (final place in graph._places[function]!) {
      final owner = place.owner;
      if (owner is! FunctionExpression || !graph._places.containsKey(owner)) {
        continue;
      }
      if (!_index.containsKey(owner)) {
        _visit(owner);
        _lower(function, _low[owner]!);
      } else if (_onStack.contains(owner)) {
        _lower(function, _index[owner]!);
      }
    }
    if (_low[function] != _index[function]) return;
    final cycle = <FunctionExpression>[];
    FunctionExpression member;
    do {
      member = _stack.removeLast();
      _onStack.remove(member);
      cycle.add(member);
    } while (member != function);
    graph._order.add(cycle);
  }

  void _lower(FunctionExpression function, int to) {
    if (to < _low[function]!) _low[function] = to;
  }
}

/// Finds in one walk of a unit its functions, and the reads, the writes and
/// the declarations of its local names.
final class _Names extends RecursiveAstVisitor<void> {
  final functions = <FunctionExpression>[];
  final reads = <Element, List<SimpleIdentifier>>{};

  /// The values written to each local variable; `null` for a write that is
  /// not a plain value.
  final writes = <Element, List<Expression?>>{};
  final declarations = <Element, VariableDeclaration>{};
  final localFunctions = <Element, FunctionExpression>{};

  @override
  void visitFunctionExpression(FunctionExpression node) {
    functions.add(node);
    super.visitFunctionExpression(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element is LocalFunctionElement) {
      localFunctions[element] = node.functionExpression;
    }
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element is LocalVariableElement) {
      declarations[element] = node;
      final initializer = node.initializer;
      if (initializer != null) _write(element, initializer);
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final written = node.writeElement;
    if (written is LocalVariableElement) {
      _write(
        written,
        node.operator.type == TokenType.EQ ? node.rightHandSide : null,
      );
    }
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    _writeOperand(node.operand);
    super.visitPostfixExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (node.operator.type.isIncrementOperator) _writeOperand(node.operand);
    super.visitPrefixExpression(node);
  }

  @override
  void visitDeclaredIdentifier(DeclaredIdentifier node) {
    final element = node.declaredFragment?.element;
    if (element != null) _write(element, null);
    super.visitDeclaredIdentifier(node);
  }

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    final element = node.declaredFragment?.element;
    if (element != null) _write(element, null);
    super.visitDeclaredVariablePattern(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) {
    final element = node.element;
    if (element != null) _write(element, null);
    super.visitAssignedVariablePattern(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    final parent = node.parent;
    if (parent is AssignmentExpression &&
        identical(parent.leftHandSide, node)) {
      return;
    }
    if (element is LocalVariableElement || element is LocalFunctionElement) {
      (reads[element!] ??= []).add(node);
    }
  }

  void _writeOperand(Expression operand) {
    final node = operand.unParenthesized;
    if (node is SimpleIdentifier && node.element is LocalVariableElement) {
      _write(node.element!, null);
    }
  }

  void _write(Element element, Expression? value) =>
      (writes[element] ??= []).add(value);
}
