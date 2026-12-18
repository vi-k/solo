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
/// it: as [queuedBodyOf] tells it for a body, and, where that does not know
/// it, by the places it is given at: a body or a part of one given by a closed
/// local name, or a literal of a part.
///
/// A name is closed when every write to it in the file is seen and gives it a
/// function: a local function, or a local variable written only with function
/// literals and other closed names.
///
/// Each read of a closed name is a place of the functions it holds, and so
/// is the one place of a literal: given to `enqueue` or another member of
/// solo of this controller or of a lane field; to `child` or `each` of a
/// context, a child where that context starts it; as the action or the
/// cleanup of a waiting call that is waited for, or as a cleanup; or, a name
/// of a body, called with the context of the function around while that waits
/// for the call. A function runs in the queue when each place of it does, and
/// a cycle of functions when each place it is reached from outside does: a
/// cycle with no way in runs nowhere known.
GraphRun? graphRunOf(AstNode node) {
  final around = _functionAround(node);
  return around == null ? null : _graphOf(node).runOf(around);
}

/// The wait for the own queue, the own lane or the own pool the graph of the
/// unit finds in [waited], waited for at [site]: the call that queues the job,
/// and where the function around [site] runs.
///
/// [waited] may be written elsewhere, a future of a group or a branch of a
/// condition held in a variable: the function that waits for it decides.
///
/// Every future is asked one thing, wherever it is held and by whatever
/// names it comes to [site]: whether the call that queues its job is made in
/// the job that waits ([_BodyGraph.madeInTheJob]). A call made anywhere else
/// may run before the job is queued.
({QueueWait queued, GraphRun run})? ownWaitByGraph(
  Expression waited,
  AstNode site,
) {
  final run = graphRunOf(site);
  if (run == null) return null;
  final wait = _queueWaitOf(waited, heldValue);
  if (wait == null ||
      _laneOfWait(wait, () => run.lane) != QueueLane.own ||
      !_graphOf(site).madeInTheJob(wait.call, site)) {
    return null;
  }
  return (queued: wait, run: run);
}

/// The functions the closed local name [name] holds, as the graph of the unit
/// tells it; empty when the name is not closed.
List<FunctionExpression> functionsNamed(SimpleIdentifier name) =>
    _graphOf(name).functionsHeldBy(name.element);

/// The nearest function or method around [node].
AstNode? _functionAround(AstNode node) => node.parent?.thisOrAncestorMatching(
  (at) => at is FunctionExpression || at is MethodDeclaration,
);

/// The members of a controller, a lane or a pool that run the body given to
/// them once; a handler of an accumulator runs for every group.
const _runningOnce = {'enqueue', 'job'};

/// One place a function is given or called at.
final class _Place {
  /// A place whose answer is [fixed]: a queue, another controller, or
  /// anything not known when [fixed] is `null`.
  _Place.fixed(this.fixed, this.at)
    : owner = null,
      ctx = null,
      cleanup = false,
      part = false,
      waited = false,
      call = false;

  /// A place in [owner] on its context [ctx], where the function runs where
  /// [owner] does: [part] when it is given there as an action of a waiting
  /// call or a cleanup, and [cleanup] when it runs as a cleanup; [waited]
  /// while [owner] waits for it there, and [call] when [owner] calls it with
  /// [ctx] itself.
  _Place.on(
    this.owner,
    this.ctx,
    this.at, {
    this.part = false,
    this.cleanup = false,
    this.waited = true,
    this.call = false,
  }) : fixed = null;

  final AstNode? owner;
  final GraphRun? fixed;
  final Element? ctx;
  final bool cleanup;
  final AstNode? at;
  final bool part;
  final bool waited;
  final bool call;
}

final class _BodyGraph {
  _BodyGraph(AstNode root) {
    root.accept(_names);
    _solve();
  }

  final _names = _Names();

  /// The places of each function.
  final _places = <FunctionExpression, List<_Place>>{};

  /// The context of each part, named by all of its places.
  final _partContext = <FunctionExpression, Element?>{};

  /// The answers: for a function [queuedBodyOf] knows, its answer.
  final _runs = <FunctionExpression, GraphRun?>{};

  /// The functions [queuedBodyOf] knows, out of [_laneless].
  final _known = <FunctionExpression>{};

  /// The functions [queuedBodyOf] knows without a lane field, with its answer:
  /// the graph may see the lane by the places of the body around, as for a
  /// `job(...)` run in a local function given to `_likes.enqueue`.
  final _laneless = <FunctionExpression, GraphRun>{};

  /// The functions every way to each function that runs in the queue goes
  /// through, itself included.
  final _jobs = <AstNode, Set<AstNode>>{};

  /// The order the graph was answered in: each cycle after those it is
  /// reached from.
  final _order = <List<FunctionExpression>>[];

  /// Where [function], a function or a method, runs.
  GraphRun? runOf(AstNode function) {
    if (function is FunctionExpression) return _runs[function];
    if (function is! MethodDeclaration) return null;
    final known = queuedBodyOf(function.body) ?? queuedAssigning(function);
    // Known without a lane, the method may still have one the graph sees.
    if (known != null && (known.lane != null || !_solved)) {
      return (lane: known.lane, cleanup: false);
    }
    if (!_solved) return null;
    // A place [queuedBodyOf] reads in the queue the graph may not know, a
    // child started in a callback: the queue holds without a lane.
    return _methodRun(function) ??
        (known == null ? null : (lane: null, cleanup: false));
  }

  /// Whether every function has its answer: a method given to a function of
  /// the graph is asked only then, so the answers of the graph never wait for
  /// a method.
  var _solved = false;

  /// The answers of methods [_methodRun] gave.
  final _methodRuns = <MethodDeclaration, ({GraphRun? run})>{};

  /// Where [method], a job body written as a method [queuedBodyOf] does not
  /// know or knows without a lane, runs: by the places of its name, each
  /// taken as the place of a literal written there is, so that a method runs
  /// where such a literal would. A method asked again on the way, one whose
  /// place is in a method that gives it back, is not known.
  GraphRun? _methodRun(MethodDeclaration method) {
    final known = _methodRuns[method];
    if (known != null) return known.run;
    _methodRuns[method] = (run: null);
    final run = _findMethodRun(method);
    _methodRuns[method] = (run: run);
    return run;
  }

  GraphRun? _findMethodRun(MethodDeclaration method) {
    final ctx = jobContextOfMethod(method, wildcard: true, assigned: true);
    final element = method.declaredFragment?.element.baseElement;
    // A call of a generator runs nothing: its body runs for who listens.
    if (ctx == null || element == null || method.body.isGenerator) return null;
    final uses = _References(element);
    method.root.accept(uses);
    if (uses.found.isEmpty) return null;
    final runs = <GraphRun>[];
    for (final use in uses.found) {
      bodyGraphSteps++;
      if (_ofAnotherObject(use) || _fromAnotherDeclaration(use, method)) {
        return null;
      }
      // Each place as that of a literal written there: a name held in a
      // variable may be given anywhere, so it runs nowhere known.
      final places = _classify(_asGiven(_wholeName(use)), method, named: true);
      final values = [for (final place in places) _valueOf(place)];
      if (values.every((value) => value != null)) {
        runs.addAll(values.nonNulls);
        continue;
      }
      // A place the graph does not know the reading of the queue may, a
      // child started in a callback.
      final here = _queuedAt(_wholeName(use), ctx);
      if (here == null) return null;
      runs.add((lane: here.lane, cleanup: false));
    }
    final lanes = <Element?>{};
    var cleanup = false;
    for (final run in runs) {
      lanes.add(run.lane);
      cleanup = cleanup || run.cleanup;
    }
    // Queued in two lanes, it runs in either: which is not known.
    return (lane: lanes.length == 1 ? lanes.single : null, cleanup: cleanup);
  }

  /// Whether [made] runs within the job that runs the function around
  /// [site], before it: [made] is written in a function every way to that
  /// function goes through, or in the initializer of a `late` variable first
  /// read in such a function.
  bool madeInTheJob(AstNode made, AstNode site) {
    final around = _functionAround(site);
    if (around == null || runOf(around) == null) return false;
    final through = _jobs[around] ?? {around};
    if (through.any((function) => _encloses(function, made))) return true;
    final variable = _lateAround(made);
    return variable != null &&
        through.any(
          (function) =>
              function is FunctionExpression &&
              _givenOnceWhere(variable, function) &&
              _readIn(variable, function, {}),
        );
  }

  /// Whether some way to the function around [site] goes through a function
  /// [made] is written in: `false` only when the graph knows every place of it
  /// and each way ends in the queue before such a function, so it runs in
  /// other jobs alone.
  bool mayRunWith(AstNode made, AstNode site) {
    final around = _functionAround(site);
    if (around == null || runOf(around) == null) return true;
    final seen = <AstNode>{};
    bool reaches(AstNode function) {
      if (_encloses(function, made)) return true;
      if (function is! FunctionExpression || !seen.add(function)) return false;
      return _places[function]!.any((place) {
        bodyGraphSteps++;
        final owner = place.owner;
        return owner == null ? place.fixed == null : reaches(owner);
      });
    }

    return reaches(around);
  }

  /// The `late` variable in whose initializer [made] is, out of any function
  /// written there.
  VariableDeclaration? _lateAround(AstNode made) {
    for (var at = made.parent; at != null; at = at.parent) {
      if (at is FunctionBody) return null;
      if (at is VariableDeclaration) {
        final variable = at.declaredFragment?.element;
        return variable is LocalVariableElement && variable.isLate ? at : null;
      }
    }
    return null;
  }

  /// Whether [function] is a body that runs once for each time [variable] is
  /// declared: given to the queue in one place, in the function that declares
  /// [variable] and not in a loop there.
  bool _givenOnceWhere(
    VariableDeclaration variable,
    FunctionExpression function,
  ) {
    final places = _places[function]!;
    final at = places.length == 1 ? places.single.at : null;
    if (at is! MethodInvocation || !_runningOnce.contains(at.methodName.name)) {
      return false;
    }
    final declaring = _functionAround(variable);
    if (declaring == null || _functionAround(at) != declaring) return false;
    for (var node = at.parent; node != declaring; node = node.parent) {
      if (node == null ||
          node is ForStatement ||
          node is WhileStatement ||
          node is DoStatement ||
          node is ForElement) {
        return false;
      }
    }
    return true;
  }

  /// Whether every read of [variable] runs in [function]: it is written
  /// there, or in the initializer of a `late` variable read only there.
  bool _readIn(
    VariableDeclaration variable,
    FunctionExpression function,
    Set<VariableDeclaration> seen,
  ) {
    if (!seen.add(variable)) return true;
    final reads = _names.reads[variable.declaredFragment?.element];
    return (reads ?? const <SimpleIdentifier>[]).every((read) {
      if (_encloses(function, read)) return true;
      final holder = _lateAround(read);
      return holder != null && _readIn(holder, function, seen);
    });
  }

  List<FunctionExpression> functionsHeldBy(Element? name) {
    if (name == null || !_closed(name, {})) return const [];
    final found = <FunctionExpression>[];
    _heldBy(name, found, {});
    return found;
  }

  /// The function [write] gives a variable: itself, or the one it gives type
  /// arguments to, `step<int>`.
  static Expression? _functionWritten(Expression? write) {
    final value = write?.unParenthesized;
    return value is FunctionReference ? value.function.unParenthesized : value;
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
      final value = _functionWritten(write);
      if (value is FunctionExpression) found.add(value);
      if (value is SimpleIdentifier && value.element != null) {
        _heldBy(value.element!, found, seen);
      }
    }
  }

  void _solve() {
    for (final function in _names.functions) {
      _places[function] = _placesOf(function);
      final known = _knownRun(function);
      if (known == null) continue;
      if (known.lane == null) {
        _laneless[function] = known;
        continue;
      }
      _known.add(function);
      _runs[function] = known;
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
    _solved = true;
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

  /// Whether [place] is on a context whose job runs while its owner does. A
  /// call needs no more of the context than that its job runs the owner: the
  /// function runs there even when the job of [_Place.ctx] has ended.
  bool _isLive(_Place place) =>
      _lives(place.ctx, place.owner!, {}, ended: place.call);

  /// Whether the job of the context [ctx] runs while [owner] does, by every
  /// way to it: [ctx] is the one [owner] runs on, or that of a function that
  /// waits for it, as the context of a body is in the bodies of its children.
  ///
  /// A cleanup, and a child nobody waits for where it is started, run while
  /// the job they are given to does, and not while the function that gave
  /// them: the way goes on from the body of that job. A body queued by itself
  /// ends the way: it is a job of its own. With [ended] it goes on
  /// from that function, whose job may have ended by then. [seen] holds the
  /// functions asked on the way: a ring is told by the ways into it.
  bool _lives(
    Element? ctx,
    AstNode owner,
    Set<AstNode> seen, {
    required bool ended,
  }) {
    bodyGraphSteps++;
    if (_contextOf(owner) == ctx) return true;
    if (ctx == null || owner is! FunctionExpression) return false;
    if (!seen.add(owner)) return true;
    final places = _places[owner]!;
    return places.isNotEmpty &&
        places.every((place) {
          // A body queued by itself runs as a job of its own: the job of
          // [ctx] around the call that queues it says nothing of it.
          if (place.owner == null) return false;
          final around = place.waited || ended
              ? place.owner
              : _bodyAround(place.at, place.ctx);
          return around != null && _lives(ctx, around, seen, ended: ended);
        });
  }

  /// The body around [node] that takes the context [ctx].
  static AstNode? _bodyAround(AstNode? node, Element? ctx) {
    for (
      var at = node == null ? null : _functionAround(node);
      at != null;
      at = _functionAround(at)
    ) {
      if (_contextOfBody(at) == ctx) return at;
    }
    return null;
  }

  /// What [place] gives, when the answers of the functions before it are
  /// known; `null` for not in the queue.
  GraphRun? _valueOf(_Place place) {
    bodyGraphSteps++;
    final owner = place.owner;
    if (owner == null) return place.fixed;
    if (!_isLive(place)) return null;
    final run = runOf(owner);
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
    // A function [queuedBodyOf] knows runs in the queue by every place, and
    // one not followed only hides the lane.
    void unknownAt(FunctionExpression function) {
      final laneless = _laneless[function];
      laneless == null ? known = false : values.add(laneless);
    }

    for (final function in cycle) {
      for (final place in _places[function]!) {
        final owner = place.owner;
        if (owner is FunctionExpression && members.contains(owner)) {
          bodyGraphSteps++;
          inside = true;
          if (!_isLive(place)) unknownAt(function);
          cleanup = cleanup || place.cleanup;
          continue;
        }
        final value = _valueOf(place);
        if (value == null) {
          unknownAt(function);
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
      _runs[function] = _laneless.containsKey(function)
          ? (lane: run?.lane, cleanup: false)
          : run;
    }
  }

  /// The functions every way to each function that runs in the queue goes
  /// through: what is made in one of them is made in the job, before the
  /// function runs. Found for the bodies [queuedBodyOf] knows too, by the
  /// same places.
  void _dominate() {
    final functions = [
      ..._known,
      for (final cycle in _order)
        for (final function in cycle)
          if (_runs[function] != null) function,
    ];
    // A place that gives nothing known ends the way there.
    final owners = {
      for (final function in functions)
        function: [
          for (final place in _places[function]!)
            if (_valueOf(place) == null) null else place.owner,
        ],
    };
    for (var changed = true; changed;) {
      changed = false;
      for (final function in functions) {
        Set<AstNode>? through;
        for (final owner in owners[function]!) {
          bodyGraphSteps++;
          final before = switch (owner) {
            null => const <AstNode>{},
            FunctionExpression() => _jobs[owner],
            _ => {owner},
          };
          // Not known yet: every function, as far as this place tells.
          if (before == null) continue;
          through = through == null
              ? before.toSet()
              : through.intersection(before);
        }
        if (through == null) continue;
        through.add(function);
        if (_jobs[function]?.length != through.length) {
          _jobs[function] = through;
          changed = true;
        }
      }
    }
  }

  /// The places of [function].
  List<_Place> _placesOf(FunctionExpression function) {
    final places = <_Place>[];
    final outer = _outerParentheses(function);
    final declaration = outer.parent;
    final kept = declaration is FunctionDeclaration
        ? declaration.declaredFragment?.element
        : _writtenTo(outer);
    if (_assignedAndUsed(outer)) places.add(_Place.fixed(null, outer));
    // A call of a generator runs nothing: its body runs for who listens.
    if (function.body.isGenerator) places.add(_Place.fixed(null, outer));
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
  /// as well, `(pending = finish)()`: that use is a place not followed. The
  /// value a function of no value returns, `void prepare() => step = work;`,
  /// is not used.
  static bool _assignedAndUsed(Expression given) {
    final assignment = given.parent;
    if (assignment is! AssignmentExpression ||
        !identical(assignment.rightHandSide, given)) {
      return false;
    }
    final used = _outerParentheses(assignment).parent;
    return used is! ExpressionStatement &&
        !(used is ForParts && used.updaters.contains(assignment)) &&
        !(used is ExpressionFunctionBody && _returnsNothing(used));
  }

  /// Whether the function of [body] returns `void` or a future of it.
  static bool _returnsNothing(FunctionBody body) {
    final type = switch (body.parent) {
      FunctionExpression(:final declaredFragment) =>
        declaredFragment?.element.returnType,
      MethodDeclaration(:final declaredFragment) =>
        declaredFragment?.element.returnType,
      _ => null,
    };
    return type is VoidType ||
        (type is InterfaceType &&
            (type.isDartAsyncFuture || type.isDartAsyncFutureOr) &&
            type.typeArguments.single is VoidType);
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
      final value = _functionWritten(write);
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
    AstNode function, {
    required bool named,
  }) {
    bodyGraphSteps++;
    final call = _callTaking(given);
    if (call != null && _takesBody(call)) {
      final target = call.realTarget;
      if (target != null && isJobContext(target.staticType)) {
        final ctx = contextNamed(target.unParenthesized);
        final name = call.methodName.name;
        if (ctx == null || !_startingChildren.contains(name)) {
          return [_Place.fixed(null, call)];
        }
        return name == 'child'
            ? _madePlaces(call, ctx)
            : [_startAt(call, ctx, call)];
      }
      final here = _onThisController(call) || _laneField(target) != null;
      if (here && call.methodName.name == 'job') {
        return _madePlaces(call, null);
      }
      if (_onThisController(call)) {
        return [_Place.fixed((lane: null, cleanup: false), call)];
      }
      if (_laneField(target) != null) {
        return [_Place.fixed((lane: _laneOfBody(call), cleanup: false), call)];
      }
      return [_Place.fixed(null, call)];
    }
    final cleanup = cleanupContext(given);
    final waiting = cleanup == null ? waitingContext(given) : null;
    final part = cleanup ?? waiting;
    if (part != null) {
      final waitingCall = _callOfArgument(given);
      if (waitingCall == null) return [_Place.fixed(null, given)];
      var owner = _functionAround(waitingCall);
      // A cleanup registered by itself runs always; one given to a waiting
      // call, and an action, only when the call is waited for.
      final registered = !_isNamed(_argumentOf(given));
      if (cleanup != null && registered) {
        // It is the job's from a callback of a cancellation too, as
        // [queuedBodyOf] takes it.
        while (owner is FunctionExpression && _registers(owner, part)) {
          owner = _functionAround(owner);
        }
      } else if (owner == null || !_waited(waitingCall, owner)) {
        return [_Place.fixed(null, waitingCall)];
      }
      return [
        _Place.on(
          owner,
          part,
          waitingCall,
          part: true,
          cleanup: cleanup != null,
          waited: cleanup == null,
        ),
      ];
    }
    // A method called with a context it is handed is not followed: what it
    // calls on `this` may be overridden where it runs (decision 117).
    if (named &&
        function is FunctionExpression &&
        _contextOfBody(function) != null) {
      final invocation = _invocationOf(given);
      if (invocation != null) {
        final owner = _functionAround(invocation);
        final ctx = _contextGiven(invocation);
        if (owner != null && ctx != null && _waited(invocation, owner)) {
          return [_Place.on(owner, ctx, invocation, call: true)];
        }
      }
    }
    return [_Place.fixed(null, given)];
  }

  /// The places of a body given to [made], `child(...)` of [parent] or
  /// `job(...)` of this controller or of a lane field: where [made], given
  /// right there or held in a final variable, is started. Held, it may
  /// otherwise only be read for its value, its outcome or to cancel it; given
  /// on, it may be started anywhere. A `job(...)` the function around returns
  /// and does not start its caller queues, as a method of the controller has
  /// it; a child returned counts where the file shows it started.
  List<_Place> _madePlaces(MethodInvocation made, Element? parent) {
    final outer = _wholeJob(made);
    final holder = outer.parent;
    if (holder is! VariableDeclaration ||
        !identical(holder.initializer, outer)) {
      final start = _startOf(outer, made, parent);
      if (start != null) return [start];
      return [
        if (parent == null && _isReturned(outer))
          _queuedByCaller(made)
        else
          _Place.fixed(null, made),
      ];
    }
    final variable = holder.declaredFragment?.element;
    final unknown = [_Place.fixed(null, made)];
    if (variable is! LocalVariableElement || !variable.isFinal) return unknown;
    final starts = <_Place>[];
    var returned = false;
    for (final read in _names.reads[variable] ?? const <SimpleIdentifier>[]) {
      final given = _wholeJob(read);
      final start = _startOf(given, made, parent);
      if (start != null) {
        starts.add(start);
      } else if (_isReturned(given)) {
        returned = true;
      } else if (!_readsTheJob(given)) {
        return unknown;
      }
    }
    if (starts.isNotEmpty) return starts;
    return returned && parent == null ? [_queuedByCaller(made)] : unknown;
  }

  /// The place of the body of [made], a `job(...)` the function around
  /// returns: the caller queues it, as a job of its own, in a lane not seen.
  static _Place _queuedByCaller(MethodInvocation made) =>
      _Place.fixed((lane: null, cleanup: false), made);

  /// The place of the body of a child [call] starts on [ctx]; [at] makes it.
  _Place _startAt(MethodInvocation call, Element ctx, MethodInvocation at) {
    final owner = _functionAround(call);
    return _Place.on(
      owner,
      ctx,
      at,
      waited: owner != null && _waited(call, owner),
    );
  }

  /// Whether a cleanup [callback] registers on [ctx] is the job's of [ctx]:
  /// [callback] runs right at `unattended`, on any context, or when the job
  /// of [ctx] or one that runs in it, as that of a child does, is cancelled.
  static bool _registers(FunctionExpression callback, Element ctx) {
    final on = _registeringCallback(callback);
    if (on == null) return false;
    if (on == ctx ||
        _callOfArgument(callback)?.methodName.name == 'unattended') {
      return true;
    }
    final body = _bodyAround(callback, on);
    return body != null && _bodyAround(body, ctx) != null;
  }

  /// The place [given], the job [made] makes or a name of it, starts it at,
  /// as [_startGiven] tells the start: in the job whose context runs or
  /// starts it, in the function that does, or in the queue `enqueueJob` of
  /// this controller or of a lane field puts it in, as a job of its own. A
  /// child of [parent] is started in its job by its context or by that of a
  /// body run in place in the same job.
  _Place? _startOf(Expression given, MethodInvocation made, Element? parent) {
    final start = _startGiven(given);
    if (start == null) return null;
    final ctx = start.ctx;
    if (ctx != null) {
      return parent != null && parent != ctx && !_startsInTheJob(start, made)
          ? null
          : _startAt(start.call, ctx, made);
    }
    final call = start.call;
    if (_onThisController(call)) {
      return _Place.fixed((lane: null, cleanup: false), made);
    }
    return _Place.fixed((lane: _laneQueuedBy(call), cleanup: false), made);
  }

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

  final _waitedBy = <AstNode, Set<Expression>>{};

  /// Whether [owner], a function or a method, waits for [expression].
  bool _waited(Expression expression, AstNode owner) =>
      (_waitedBy[owner] ??= _waitsOf(
        owner,
      )).contains(expression.unParenthesized);

  /// What [owner] waits for, down from what stands under an `await` in it and
  /// from what it returns: both branches of a condition, what a final
  /// variable holds, and the futures waited for together, as
  /// `waitedTogether` takes a group. Each expression is taken apart once.
  Set<Expression> _waitsOf(AstNode owner) {
    final body = switch (owner) {
      FunctionExpression(:final body) => body,
      MethodDeclaration(:final body) => body,
      _ => null,
    };
    final waits = <Expression>{};
    final left = [
      ...?_names.awaited[owner],
      if (body != null) ...returnedValues(body),
    ];
    while (left.isNotEmpty) {
      final node = left.removeLast().unParenthesized;
      if (!waits.add(node)) continue;
      bodyGraphSteps++;
      if (node is ConditionalExpression) {
        left
          ..add(node.thenExpression)
          ..add(node.elseExpression);
      } else if (node is SimpleIdentifier) {
        final value = _heldDirectly(node);
        if (value != null) left.add(value);
      } else {
        left.addAll(waitedTogether(node));
      }
    }
    return waits;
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
      if (_asked(function) && !_index.containsKey(function)) _visit(function);
    }
  }

  /// Whether the answer of [function] comes from the graph.
  bool _asked(FunctionExpression function) => !graph._known.contains(function);

  void _visit(FunctionExpression function) {
    bodyGraphSteps++;
    _index[function] = _low[function] = _index.length;
    _stack.add(function);
    _onStack.add(function);
    for (final place in graph._places[function]!) {
      final owner = place.owner;
      if (owner is! FunctionExpression || !_asked(owner)) continue;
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

/// Finds in one walk of a unit its functions, the reads and the writes of its
/// local names, and what each function waits for.
final class _Names extends RecursiveAstVisitor<void> {
  final functions = <FunctionExpression>[];
  final reads = <Element, List<SimpleIdentifier>>{};

  /// The values written to each local variable; `null` for a write that is
  /// not a plain value.
  final writes = <Element, List<Expression?>>{};
  final localFunctions = <Element, FunctionExpression>{};

  /// What stands under an `await` in each function and method, out of the
  /// functions written in it.
  final awaited = <AstNode, List<Expression>>{};

  @override
  void visitAwaitExpression(AwaitExpression node) {
    final around = _functionAround(node);
    if (around != null) (awaited[around] ??= []).add(node.expression);
    super.visitAwaitExpression(node);
  }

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
