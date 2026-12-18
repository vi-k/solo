// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:async_job_lints/src/rules/discarded_outcome.dart';
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/fake_on_top.dart';
import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DiscardedOutcomeTest);
    defineReflectiveTests(DiscardedOutcomeOnTopTest);
    defineReflectiveTests(DiscardedOutcomeNamedOnlyTest);
    defineReflectiveTests(DiscardedOutcomeAskedTest);
  });
}

/// A job to wait for, and a callback that takes a `Future<void>` function.
const _api = '''
import 'dart:async';

import 'package:async_job/async_job.dart';

Future<int> commit() async => 1;

Job<int> load() => Job<int>((ctx) => ctx.join(commit));

Future<Outcome<int>> loadOutcome() => load().done;

void refresh(Future<void> Function() action) {}

void refreshNamed({required Future<void> Function() onRefresh}) {}

class Indicator {
  Indicator({required Future<void> Function() onRefresh});
}
''';

@reflectiveTest
class DiscardedOutcomeTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest => DiscardedOutcome();

  Future<void> test_await_done() => assertAt(
    '''
$_api
Future<void> run() async {
  final job = load();
  await job.done;
}
''',
    ['await job.[[done]];'],
  );

  Future<void> test_done_without_await() => assertAt(
    '''
$_api
void run() {
  final job = load();
  job.done;
}
''',
    ['  job.[[done]];'],
  );

  Future<void> test_parenthesized() => assertAt(
    '''
$_api
Future<void> run() async {
  await (load().done);
}
''',
    ['await (load().[[done]]);'],
  );

  Future<void> test_chain() => assertAt(
    '''
$_api
Future<void> run() async {
  await Job<int>((ctx) => ctx.join(commit)).done;
}
''',
    ['commit)).[[done]];'],
  );

  // The type, not the name: a wrapper drops the same outcome the same way.
  Future<void> test_wrapper() => assertAt(
    '''
$_api
Future<void> run() async {
  await loadOutcome();
}
''',
    ['await [[loadOutcome()]];'],
  );

  Future<void> test_waiting_call_action() => assertAt(
    '''
$_api
final job = Job<void>((ctx) async {
  final other = load();
  await ctx.abandonable(() => other.done);
});
''',
    ['await [[ctx.abandonable(() => other.done)]];'],
  );

  Future<void> test_returned_into_future_void() => assertAt(
    '''
$_api
Future<void> reload() => load().done;
''',
    ['reload() => load().[[done]];'],
  );

  Future<void> test_return_statement_into_future_void() => assertAt(
    '''
$_api
Future<void> reload() {
  return load().done;
}
''',
    ['return load().[[done]];'],
  );

  Future<void> test_returned_into_a_callback() => assertAt(
    '''
$_api
void run() {
  refresh(() => load().done);
}
''',
    ['() => load().[[done]])'],
  );

  Future<void> test_returned_into_a_named_callback() => assertAt(
    '''
$_api
void run() {
  refreshNamed(onRefresh: () => load().done);
}
''',
    ['() => load().[[done]])'],
  );

  Future<void> test_returned_from_a_block_into_a_named_callback() => assertAt(
    '''
$_api
void run() {
  refreshNamed(
    onRefresh: () {
      return load().done;
    },
  );
}
''',
    ['return load().[[done]];'],
  );

  Future<void> test_returned_into_a_named_constructor_argument() => assertAt(
    '''
$_api
void run() {
  Indicator(onRefresh: () => load().done);
}
''',
    ['() => load().[[done]])'],
  );

  Future<void> test_returned_into_a_typed_variable() => assertAt(
    '''
$_api
void run() {
  final Future<void> Function() reload = () => load().done;
  refresh(reload);
}
''',
    ['reload = () => load().[[done]];'],
  );

  Future<void> test_returned_into_a_named_super_argument() => assertAt(
    '''
$_api
class Pull extends Indicator {
  Pull() : super(onRefresh: () => load().done);
}
''',
    ['() => load().[[done]])'],
  );

  Future<void> test_returned_into_a_named_redirecting_argument() => assertAt(
    '''
$_api
class Pull {
  Pull({required Future<void> Function() onRefresh});

  Pull.quick() : this(onRefresh: () => load().done);
}
''',
    ['() => load().[[done]])'],
  );

  Future<void> test_returned_into_a_named_dot_shorthand_argument() => assertAt(
    '''
$_api
void run() {
  final Indicator indicator = .new(onRefresh: () => load().done);
  print(indicator);
}
''',
    ['() => load().[[done]])'],
  );

  Future<void> test_returned_from_a_branch_of_a_conditional() => assertAt(
    '''
$_api
void refreshIf({Future<void> Function()? onRefresh}) {}

void run(bool on) {
  refreshIf(onRefresh: on ? () => load().done : null);
  refresh(on ? () => load().done : () async {});
}
''',
    [
      'on ? () => load().[[done]] : null',
      'refresh(on ? () => load().[[done]] :',
    ],
  );

  Future<void> test_returned_from_an_if_null_operand() => assertAt(
    '''
$_api
void run(Future<void> Function()? given) {
  refresh(given ?? () => load().done);
}
''',
    ['given ?? () => load().[[done]])'],
  );

  Future<void> test_returned_from_parentheses() => assertAt(
    '''
$_api
void run() {
  refreshNamed(onRefresh: (() => load().done));
  refresh((() => load().done));
}
''',
    ['onRefresh: (() => load().[[done]]))', 'refresh((() => load().[[done]]))'],
  );

  Future<void> test_returned_into_an_assigned_variable() => assertAt(
    '''
$_api
void run() {
  Future<void> Function() reload;
  reload = () => load().done;
  refresh(reload);
}
''',
    ['reload = () => load().[[done]];'],
  );

  Future<void> test_returned_into_an_if_null_assignment() => assertAt(
    '''
$_api
void run() {
  Future<void> Function()? reload;
  reload ??= () => load().done;
  refresh(reload);
}
''',
    ['reload ??= () => load().[[done]];'],
  );

  Future<void> test_returned_from_a_conditional_into_an_outcome() =>
      assertAt('''
$_api
void keep({Future<Outcome<int>> Function()? action}) {}

void run(bool on) {
  keep(action: on ? () => load().done : null);
}
''', []);

  Future<void> test_awaited_and_returned_into_future_void() => assertAt(
    '''
$_api
Future<void> reload() async => await load().done;
''',
    ['await load().[[done]];'],
  );

  Future<void> test_awaited_and_returned_into_a_callback() => assertAt(
    '''
$_api
void run() {
  refresh(() async => await load().done);
}
''',
    ['await load().[[done]])'],
  );

  Future<void> test_awaited_and_returned_as_an_outcome() => assertAt('''
$_api
Future<Outcome<int>> reload() async => await load().done;
''', []);

  // Outside a body the queue does not wait for itself, and the outcome is
  // still dropped.
  Future<void> test_controller_method() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Future<void> logout() async {
    await save().done;
    await close();
  }
}
''',
    ['save().[[done]];'],
  );

  Future<void> test_outcome_read_later() => assertAt('''
$_api
Future<void> run() async {
  final job = load();
  await job.done;
  print(job.outcome);
}
''', []);

  Future<void> test_value_read_later() => assertAt('''
$_api
Future<void> run(Job<int> job) async {
  await job.done;
  print(await job.value);
}
''', []);

  Future<void> test_done_read_later() => assertAt(
    '''
$_api
Future<void> run() async {
  final job = load();
  await (job.done);
  await job.done;
}
''',
    ['await job.[[done]];'],
  );

  Future<void> test_read_later_after_a_waiting_call() => assertAt('''
$_api
final job = Job<void>((ctx) async {
  final other = load();
  await ctx.abandonable(() => other.done);
  print(other.outcome);
});
''', []);

  Future<void> test_read_before_does_not_count() => assertAt(
    '''
$_api
Future<void> run() async {
  final job = load();
  print(job.outcome);
  await job.done;
}
''',
    ['await job.[[done]];'],
  );

  Future<void> test_ignore_failure_before() => assertAt('''
$_api
Future<void> run() async {
  final job = load();
  job.ignoreFailure();
  await job.done;
}
''', []);

  Future<void> test_ignore_failure_in_a_cascade() => assertAt('''
$_api
Future<void> run() async {
  final job = load()..ignoreFailure();
  await job.done;
}
''', []);

  Future<void> test_ignore_failure_after() => assertAt(
    '''
$_api
Future<void> run() async {
  final job = load();
  await job.done;
  job.ignoreFailure();
}
''',
    ['await job.[[done]];'],
  );

  Future<void> test_ignore_failure_of_another_job() => assertAt(
    '''
$_api
Future<void> run() async {
  final job = load();
  final other = load()..ignoreFailure();
  await job.done;
  await other.done;
}
''',
    ['await job.[[done]];'],
  );

  // The core alone does not know that the job waits for its own queue: the
  // outcome is dropped, in a body as out of it.
  Future<void> test_own_queue_in_a_body() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> logout() => enqueue<int, void>((ctx) async {
    await save().done;
  });
}
''',
    ['save().[[done]]'],
  );

  // The same in a body written as a method.
  Future<void> test_own_queue_in_a_method_body() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Future<void> _logout(SoloContext<int, int> ctx) async {
    await save().done;
  }

  Job<void> logout() => enqueue<int, void>(_logout);
}
''',
    ['save().[[done]]'],
  );

  Future<void> test_own_queue_not_awaited() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> logout() => enqueue<int, void>((ctx) async {
    save().done;
  });
}
''',
    ['save().[[done]]'],
  );

  // Whoever queues the body, the outcome is dropped.
  Future<void> test_own_queue_from_bodies_not_queued_here() => assertAt(
    '''
import 'package:solo/solo.dart';

Future<int> commit() async => 1;

final class Desk extends Solo<int> {
  Desk() : super(0);

  late final Desk other;

  Job<void> save() => enqueue<int, void>((ctx) async {
    await ctx.join(commit);
  });

  Job<void> relay() => other.enqueue<int, void>((ctx) async {
    await save().done;
  });

  Job<void> later() => Job<void>((ctx) async {
    await save().done;
  });

  Job<void> plain() => enqueue<int, void>((JobContext ctx) async {
    await save().done;
  });
}
''',
    ['save().[[done]]', 'save().[[done]]', 'save().[[done]]'],
  );

  Future<void> test_outcome_kept() => assertAt('''
$_api
Future<void> run() async {
  final outcome = await load().done;
  print(outcome);
  final pending = load().done;
  print(await pending);
}
''', []);

  // A callback of `then` that keeps or passes on the outcome reads it; one
  // that hands it back unread drops it with the future.
  Future<void> test_outcome_kept_by_then() => assertAt(
    '''
$_api
void record(Outcome<int> outcome) {}

Future<void> run() async {
  Outcome<int>? kept;
  load().done.then((outcome) => kept = outcome);
  load().done.then((outcome) {
    kept = outcome;
    return outcome;
  });
  await load().done.then((outcome) => record(outcome));
  load().done.then((outcome) => outcome);
  print(kept);
}
''',
    ['load().done.then((outcome) => outcome)'],
  );

  Future<void> test_returned_as_an_outcome() => assertAt('''
$_api
Future<Outcome<int>> reload() => load().done;

Future<Outcome<int>> again() async {
  return load().done;
}
''', []);

  Future<void> test_value_and_end() => assertAt('''
$_api
Future<void> run() async {
  await load().value;
  load().whenFinished((outcome) {});
}
''', []);

  Future<void> test_outcome_of_another_package() => assertAt('''
final class Outcome {}

Future<Outcome> fetch() async => Outcome();

Future<void> run() async {
  await fetch();
}
''', []);

  // Nor does it know the lanes.
  Future<void> test_lanes() => assertAt(_lanes, [
    'reload().[[done]]',
    'like().[[done]]',
    '{}).[[done]]',
  ]);
}

/// Waits from a body of the lane `_likes`: for a job of the other lane, then
/// for jobs of its own lane through a method and directly.
const _lanes = '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _reload = lane('reload');
    _likes = lane('likes');
  }

  late final SoloLane<int> _reload;
  late final SoloLane<int> _likes;

  Job<void> reload() => _reload.enqueue<int, void>((ctx) async {});

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await reload().done;
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
  });
}
''';

/// `discarded_outcome` with a plugin on top that names some of the waits
/// itself.
@reflectiveTest
class DiscardedOutcomeOnTopTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest =>
      DiscardedOutcome(onTop: const FakeOnTop());

  // The plugin is told whether the dropped done is awaited, and this one
  // silences an awaited one alone.
  Future<void> test_silenced_wait() => assertAt(
    '''
$deskApi
Future<void> body(DeskContext ctx) async {
  await own().done;
  await other().done;
  own().done;
}
''',
    ['other().[[done]]', 'own().[[done]]'],
  );

  // Where a wait for the job never ends, the advice is no wait: the outcome
  // of `own()` dropped unawaited. Task 36 of the tracker.
  Future<void> test_no_wait_advised() async {
    const code =
        '''
$deskApi
Future<void> body(DeskContext ctx) async {
  own().done;
  other().done;
}
''';
    await assertDiagnostics(code, [
      lint(
        code.indexOf('own().done;\n  other') + 6,
        4,
        correctionContains: "Don't read 'done'",
      ),
      lint(
        code.indexOf('other().done;') + 8,
        4,
        correctionContains: "await 'value'",
      ),
    ]);
  }

  // Where the plugin on top reports `ignoreFailure()` on the job, the advice
  // leaves the call out, the wait too where a wait never ends; a chain is
  // asked about by the future it goes on from as well. Task 48 of the
  // tracker.
  Future<void> test_no_ignore_failure_advised() async {
    const code =
        '''
$deskApi
Future<void> body(DeskContext ctx) async {
  kept().done;
  ownKept().done;
  kept().done.whenComplete(() {});
  other().done;
  ctx.join(() => kept().done);
  ctx.join(() async => await kept().done);
  ctx.hashCode.isEven ? other().done : kept().done;
  ctx.join(keptDone);
  ctx.join(ctx.hashCode.isEven ? () => other().done : () => kept().done);
}

Future<Outcome<int>> keptDone() => kept().done;

Future<void> recursive(DeskContext ctx) async {
  Future<Outcome<int>> retry() => ctx.join(retry);
  ctx.join(retry);
}
''';
    await assertDiagnostics(code, [
      lint(
        code.indexOf('kept().done;') + 7,
        4,
        correctionContains: "or don't read 'done', so that",
      ),
      lint(
        code.indexOf('ownKept().done;') + 10,
        4,
        correctionContains:
            "Don't read 'done', so that the failure goes its "
            'route; a wait',
      ),
      lint(
        code.indexOf('kept().done.whenComplete'),
        'kept().done.whenComplete(() {})'.length,
        correctionContains: "or don't read 'done', so that",
      ),
      lint(
        code.indexOf('other().done;') + 8,
        4,
        correctionContains: "or call 'ignoreFailure()'",
      ),
      lint(
        code.indexOf('ctx.join(() => kept().done)'),
        'ctx.join(() => kept().done)'.length,
        correctionContains: "or don't read 'done', so that",
      ),
      // Round 1 of its review: `await` in the action, a `?:` and an action
      // that returns a waiting call of itself, which ends the walk.
      lint(
        code.indexOf('ctx.join(() async => await kept().done)'),
        'ctx.join(() async => await kept().done)'.length,
        correctionContains: "or don't read 'done', so that",
      ),
      lint(
        code.indexOf('ctx.hashCode.isEven ?'),
        'ctx.hashCode.isEven ? other().done : kept().done'.length,
        correctionContains: "or don't read 'done', so that",
      ),
      // Round 2: an action given by the name of a function of the library,
      // and a `?:` picking the action.
      lint(
        code.indexOf('ctx.join(keptDone)'),
        'ctx.join(keptDone)'.length,
        correctionContains: "or don't read 'done', so that",
      ),
      lint(
        code.indexOf('ctx.join(ctx.hashCode'),
        'ctx.join(ctx.hashCode.isEven ? () => other().done : () => kept().done)'
            .length,
        correctionContains: "or don't read 'done', so that",
      ),
      lint(
        code.indexOf('\n  ctx.join(retry);') + 3,
        'ctx.join(retry)'.length,
        correctionContains: "or call 'ignoreFailure()'",
      ),
    ]);
  }

  // A done a body returns, and one in a body that does not name its context,
  // are asked about too, as awaited when returned, and so is a done the
  // action of a waiting call written right there returns. A done any other
  // function returns, a local one inside a body or an action given by its
  // name included, is asked as well: the plugin may know where such a
  // function runs. Task 23 of the tracker, round 5 of its review too, and
  // task 27.
  Future<void> test_returned_and_unnamed() => assertAt(
    '''
$deskApi
Future<void> arrow(DeskContext ctx) async => await own().done;

Future<void> plain(DeskContext ctx) async => own().done;

Future<void> theirs(DeskContext ctx) async => await other().done;

Future<void> helper() async => await own().done;

Future<void> body(DeskContext ctx) async {
  Future<void> local() async => await own().done;
  await ctx.join(local);
}

Future<void> actions(DeskContext ctx) async {
  await ctx.join<void>(() => own().done);
  await ctx.join<void>(() async => await other().done);
}

final job = Job<void>((_) async {
  await own().done;
  own().done;
});
''',
    [
      'await other().[[done]]',
      'async => await other().[[done]]);',
      '  own().[[done]];\n});',
    ],
  );

  // Outside a job body the plugin is asked too, as in a body that does not
  // name its context: it may know the function to run in a job. Task 27 of
  // the tracker.
  Future<void> test_outside_a_body() => assertAt(
    '''
$deskApi
Future<void> run() async {
  await own().done;
  await other().done;
}
''',
    ['await other().[[done]]'],
  );
}

/// `discarded_outcome` with a plugin on top that silences the wait in a named
/// body alone: where the context is `_` and where the body returns the done,
/// it is asked its own question. Task 23 of the tracker.
@reflectiveTest
class DiscardedOutcomeNamedOnlyTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest =>
      DiscardedOutcome(onTop: const NamedOnlyOnTop());

  Future<void> test_asked_apart() => assertAt(
    '''
$deskApi
Future<void> named(DeskContext ctx) async {
  await own().done;
}

Future<void> arrow(DeskContext ctx) async => await own().done;

final job = Job<void>((_) async {
  await own().done;
});
''',
    ['=> await own().[[done]]', '  await own().[[done]];\n});'],
  );

  // A body that assigns to its context is asked about apart, whatever the body
  // around names its own. Round 1 of the review of task 38.
  Future<void> test_context_assigned_to() => assertAt(
    '''
$deskApi
Job<void> unnamed(JobContext other) => Job<void>((_) async {
  Future<void> step(JobContext ctx) async {
    await own().done;
    ctx = other;
    ctx.check();
  }

  await Job<void>(step).value;
});

Job<void> named(JobContext other) => Job<void>((outer) async {
  Future<void> step(JobContext ctx) async {
    await own().done;
    ctx = other;
    ctx.check();
  }

  await Job<void>(step).value;
});
''',
    ['own().[[done]]', 'own().[[done]]'],
  );
}

/// What [DiscardedOutcome] asks the plugin on top.
@reflectiveTest
class DiscardedOutcomeAskedTest extends RuleTest {
  final onTop = RecordingOnTop();

  @override
  AbstractAnalysisRule get underTest => DiscardedOutcome(onTop: onTop);

  // A body that does not name its context asks about an outcome it drops
  // without a wait too, as not awaited; so does a local function with a
  // context of its own named `_` in a body that names its context. Task 23
  // of the tracker.
  Future<void> test_unnamed_context_not_awaited() async {
    await assertAt(
      '''
$deskApi
final job = Job<void>((_) async {
  own().done;
});

Future<void> named(DeskContext ctx) async {
  Future<void> local(DeskContext _) async {
    other().done;
  }

  await local(ctx);
}
''',
      ['own().[[done]]', 'other().[[done]]'],
    );
    expect(onTop.questionsIn(result.unit), [
      'silencesOutcome(own().done, awaited: false) -> false',
      'waitNeverEnds(own().done) -> true',
      'reportsIgnoreFailure(own().done) -> false',
      'silencesOutcome(other().done, awaited: false) -> false',
      'waitNeverEnds(other().done) -> false',
      'reportsIgnoreFailure(other().done) -> false',
    ]);
  }

  // The plugin on top is asked about the future a chain goes on from too: it
  // knows the wait by `done` itself. Round 1 of the review of task 36.
  Future<void> test_no_wait_advised_on_a_chain() async {
    await assertAt(
      '''
$deskApi
Future<void> body(DeskContext ctx) async {
  other().done.then((o) => o).whenComplete(() {});
}
''',
      ['[[other().done.then((o) => o).whenComplete(() {})]]'],
    );
    const chain = 'other().done.then((o) => o)';
    expect(onTop.questionsIn(result.unit), [
      'silencesWait($chain.whenComplete(() {}), awaited: false) -> false',
      'waitNeverEnds($chain.whenComplete(() {})) -> false',
      'waitNeverEnds($chain) -> false',
      'waitNeverEnds(other().done) -> false',
      'reportsIgnoreFailure($chain.whenComplete(() {})) -> false',
      'reportsIgnoreFailure($chain) -> false',
      'reportsIgnoreFailure(other().done) -> false',
    ]);
  }

  // The job awaits what a cleanup written right there returns: the outcome
  // it drops is asked about as awaited, and the plugin on top may name the
  // wait itself. A function given to `unattended` is no cleanup, but what it
  // returns is asked about as any function's. Tasks 26 and 27 of the
  // tracker.
  Future<void> test_cleanup_returns() async {
    await assertAt(
      '''
$deskApi
Future<void> named(DeskContext ctx) async {
  ctx.onDispose(() => own().done);
  await ctx.join(() => 1, dispose: (_) async => await other().done);
  ctx.unattended(() => later().done);
}
''',
      ['await other().[[done]])', 'unattended(() => later().[[done]])'],
    );
    expect(onTop.questionsIn(result.unit), [
      'silencesOutcome(own().done, awaited: true) -> true',
      'silencesOutcome(other().done, awaited: true) -> false',
      'waitNeverEnds(other().done) -> false',
      'reportsIgnoreFailure(other().done) -> false',
      'silencesOutcome(later().done, awaited: true) -> false',
      'waitNeverEnds(later().done) -> false',
      'reportsIgnoreFailure(later().done) -> false',
    ]);
  }

  // Each place of the contract: a statement in a body that names its context
  // asks silencesWait, awaited or not; a done any function returns, a body or
  // a local function or one out of any body, and a statement out of any body
  // ask silencesOutcome, awaited when returned or under `await`. Task 27 of
  // the tracker.
  Future<void> test_every_place() async {
    await assertAt(
      '''
$deskApi
Future<void> run() async {
  await own().done;
  other().done;
}

Future<void> helper() async => await other().done;

Future<void> named(DeskContext ctx) async {
  Future<void> local() async => later().done;
  await ctx.join(local);
  own().done;
}
''',
      [
        'other().[[done]];\n}',
        'await other().[[done]];\n\n',
        'later().[[done]]',
        '  own().[[done]];\n}\n',
      ],
    );
    expect(onTop.questionsIn(result.unit), [
      'silencesOutcome(own().done, awaited: true) -> true',
      'silencesOutcome(other().done, awaited: false) -> false',
      'waitNeverEnds(other().done) -> false',
      'reportsIgnoreFailure(other().done) -> false',
      'silencesOutcome(other().done, awaited: true) -> false',
      'waitNeverEnds(other().done) -> false',
      'reportsIgnoreFailure(other().done) -> false',
      'silencesOutcome(later().done, awaited: true) -> false',
      'waitNeverEnds(later().done) -> false',
      'reportsIgnoreFailure(later().done) -> false',
      'silencesWait(own().done, awaited: false) -> false',
      'waitNeverEnds(own().done) -> true',
      'reportsIgnoreFailure(own().done) -> false',
    ]);
  }
}
