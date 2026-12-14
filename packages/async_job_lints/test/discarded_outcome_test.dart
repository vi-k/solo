// test_reflective_loader runs the methods named test_*.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:async_job_lints/src/rules/discarded_outcome.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'support/rule_base.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(DiscardedOutcomeTest);
    defineReflectiveTests(DiscardedOutcomeOwnLaneReportedElsewhereTest);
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

  // bare_await and await_own_queue name this wait already.
  Future<void> test_own_queue_in_a_body() => assertAt('''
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
''', []);

  // The same in a body written as a method.
  Future<void> test_own_queue_in_a_method_body() => assertAt('''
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
''', []);

  // The answer of 0.2.0: a dropped outcome of the own queue of a Solo is
  // not reported in a body, awaited or not. Reporting it would add
  // diagnostics in a patch.
  Future<void> test_own_queue_not_awaited() => assertAt('''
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
''', []);

  // The answer of 0.2.0 for bodies the Solo does not queue: one given to
  // another controller, one of a core job and one that takes a JobContext.
  Future<void> test_own_queue_from_bodies_not_queued_here() => assertAt('''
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
''', []);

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

  // A plugin of the old API leaves a wait for a lane to the core: its rule of
  // the own queue does not see the lanes.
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

/// `discarded_outcome` as solo_lints registers it: `await_own_queue` reports
/// a wait for the own lane.
@reflectiveTest
class DiscardedOutcomeOwnLaneReportedElsewhereTest extends RuleTest {
  @override
  AbstractAnalysisRule get underTest =>
      DiscardedOutcome(ownLaneReportedElsewhere: true);

  // The wait for the other lane is no deadlock, and its outcome is dropped.
  Future<void> test_lanes() => assertAt(_lanes, ['reload().[[done]]']);

  // A lane the controller does not declare by lane(...) is not seen as its
  // own: the outcome is dropped.
  Future<void> test_injected_lane() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed(this._audit) : super(0);

  final SoloLane<int> _audit;

  Job<void> record() => _audit.enqueue<int, void>((ctx) async {
    await _audit.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['{}).[[done]]'],
  );

  // A pool declared in the constructor body is the controller's own: an
  // awaited done of the pool the body runs in is left to await_own_queue,
  // one of another pool is a dropped outcome.
  Future<void> test_pools() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = pool('likes', concurrency: 4);
    _saves = pool('saves', concurrency: 2);
  }

  late final SoloPool<int> _likes;
  late final SoloPool<int> _saves;

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    await like().done;
    await _likes.enqueue<int, void>((ctx) async {}).done;
    await _saves.enqueue<int, void>((ctx) async {}).done;
  });
}
''',
    ['_saves.enqueue<int, void>((ctx) async {}).[[done]]'],
  );

  // Not awaited, the outcome is dropped and nothing waits for itself.
  Future<void> test_own_lane_not_awaited() => assertAt(
    '''
import 'package:solo/solo.dart';

final class Feed extends SoloLanes<int> {
  Feed() : super(0) {
    _likes = lane('likes');
  }

  late final SoloLane<int> _likes;

  SoloJob<void> like() => _likes.enqueue<int, void>((ctx) async {});

  Job<void> likeTwice() => _likes.enqueue<int, void>((ctx) async {
    like().done;
  });
}
''',
    ['like().[[done]]'],
  );
}
