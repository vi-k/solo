# async_job_lints

`async_job_lints` is an analyzer plugin for code built on
[async_job](https://pub.dev/packages/async_job). It reports the mistakes that
compile, run and often pass a first test: a wait in cleanup that never happens,
a resource lost to a cancellation, a catch that resets a working device, a test
that never moves its fake clock, a wait that a cancellation does not end, an
outcome awaited and dropped, a result read after its failure has gone to the
zone. Each rule links to the page of async_job that shows the mistake and the
right way.

Code built on [solo](https://pub.dev/packages/solo) or
[flutter_solo](https://pub.dev/packages/flutter_solo) needs
[solo_lints](https://pub.dev/packages/solo_lints) instead: it includes these
rules and adds those of the controller. Name one of the two plugins, not both:
the analysis server resolves the versions of all plugins together, and when
they disagree, no plugin runs.

Also on the
[documentation site](https://docs.yet-another.dev/async_job_lints/), with
search.

## Install

Name the plugin in `analysis_options.yaml` at the root of the package or the
workspace:

```yaml
plugins:
  async_job_lints: ^0.3.0
```

The analysis server fetches the plugin itself, so it is not a dependency in
`pubspec.yaml`. Plugins need Dart 3.10 or later. `dart analyze` and the editor
report its diagnostics. Run `dart analyze` on the root of the package or on
single files: on a folder below the root, such as `dart analyze lib`, it shows
none of them. `flutter analyze` reports them on Flutter 3.38, but from Flutter
3.44 on it shows none of them; in a Flutter package, run `dart analyze` for the
plugin. An editor sees a change to the `plugins` section after its analysis
server restarts.

The warnings are on as soon as the plugin is named. The three lints,
`catch_without_check`, `async_on_cancel` and `bare_await`, are turned on by
name:

```yaml
plugins:
  async_job_lints:
    version: ^0.3.0
    diagnostics:
      catch_without_check: true
      async_on_cancel: true
      bare_await: true
```

A rule takes a severity in place of `true`: `error`, `warning` or `info`.
`bare_await: warning` turns the lint on as a warning, and `dart analyze` then
fails on it, as on any warning. `false` turns a warning off.

A diagnostic is silenced with the name of the plugin in front of the rule:
`// ignore: async_job_lints/ctx_in_cleanup` on the line above it, or
`// ignore_for_file: async_job_lints/ctx_in_cleanup` for the whole file.

In tests, `discarded_outcome` and `outcome_after_await` mostly report code that
is right there: a test awaits `done` to wait for the end and then looks at
something else, and a read after a wait costs it nothing. A file
`test/analysis_options.yaml` turns them off under `test/`:

```yaml
include: ../analysis_options.yaml

plugins:
  async_job_lints:
    version: ^0.3.0
    diagnostics:
      bare_await: true
      discarded_outcome: false
      outcome_after_await: false
```

It takes the rest of the analysis from the root through `include`, but its
`diagnostics` replace those of the root, so it names again the lints the root
turns on. Dart 3.10 to 3.13 warn `plugins_in_inner_options` on this file and
apply it all the same; `plugins_in_inner_options: ignore` under
`analyzer: errors:` in the root file silences the warning. Dart 3.14 does not
warn. A single line is kept quiet in place instead: a test that waits only to
look at the job afterwards reads `job.outcome` after `await job.done;`,
`await job.value` takes the failure, and `// ignore:` covers a read after a
wait whose failure is taken care of.

The quick fixes are offered in the editor. `dart fix` does not apply them: it
applies the fixes of the analyzer itself, not those of plugins.

On Dart 3.12, `dart analyze` in a package that names a plugin prints each
diagnostic of the analyzer itself twice. Dart 3.13 prints it once.

The library `package:async_job_lints/plugin_api.dart` is for analyzer plugins
built on top of this one, such as solo_lints, and not for the code a plugin
checks.

## Rules

| Rule | Kind | Reports |
| --- | --- | --- |
| `ctx_in_cleanup` | warning | a waiting member of the context called in cleanup |
| `release_on_the_call` | warning | a release registered on the line under the call that brings the resource |
| `catch_without_check` | lint | a broad catch in a body that acts before asking the job |
| `async_on_cancel` | lint | a callback of `onCancel` that returns a future |
| `sync_fake_async` | warning | an `async` callback of `fakeAsync` |
| `bare_await` | lint | an `await` in a job body that does not go through the context |
| `discarded_outcome` | warning | an outcome of `done` that is awaited and dropped |
| `outcome_after_await` | warning | the first read of a job's result that comes after a wait |

A job body that assigns to its context, `ctx = parent;`, has no context for the
rules: the name may stand for the context of another job, and what goes through
it is left alone. `discarded_outcome` reports there all the same.

### ctx_in_cleanup

```dart
ctx.onDispose(() async {
  await ctx.join(() => device.flush()); // ctx_in_cleanup
});
```

Cleanup runs after the body, where `join` throws `StateError`, so the buffer
stays unflushed however the job ended. Wait there with a plain `await`. The
rule looks into the functions given to `ctx.onDispose` and `ctx.onDiscard` and
to `dispose:` and `discard:` of `join`, `abandonable` and `run`, also where a
context of your own declares these members again, literals, and local functions
and final variables holding a literal passed by name, and reports the members
that throw there: the checkpoints, `onCancel`, `start` and `each`. `onDispose`,
`onDiscard`, `disown`, `log` and `unattended` are left alone. Under solo_lints
the checkpoints include those solo adds to its context, such as `emit`. See
[Cleanup](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cleanup.md#dispose-for-what-the-job-keeps).

### release_on_the_call

```dart
final db = await ctx.join(Database.open);
ctx.onDispose(db.close); // release_on_the_call
```

A cancellation during the open throws before the second line, and the open
database is lost. Pass the release to the call that brings the resource:
`ctx.join(Database.open, dispose: (db) => db.close())`. The rule takes `join`,
`abandonable` and `run` with no release of their own, followed at once by
`onDispose` or `onDiscard` that mentions the variable. See
[Registering on arrival](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cleanup-rules.md#registering-on-arrival).

The quick fix removes the `onDispose` or `onDiscard` and passes the release to
the call as `dispose:` or `discard:`, so the lines above become
`ctx.join(Database.open, dispose: (db) => db.close())`. It is offered for a
release that is a tear-off of a method of the variable, such as `db.close`, or
a function literal without parameters.

### catch_without_check

```dart
try {
  await ctx.join(hw.open);
  await ctx.join(() => hw.setZoom(zoom));
} on Object { // catch_without_check
  await hw.reset();
  rethrow;
}
```

`Cancelled` implements `Exception`, so a catch without `on`, or on `Object`,
`Exception` or `Outcome`, takes it along with the failures it was written for,
and a cancelled job resets a camera nobody broke. Make `ctx.check()` the first
line of the catch. The rule looks at a job body, at the local functions
declared in it and at the actions it waits for through `join`, `abandonable`
and `uncancellable`; cleanup and unattended work are left alone. It is quiet
when the try block neither awaits nor reaches a checkpoint, and when the catch
begins with a checkpoint, after any `if (...) rethrow;` lines, begins with
`if (ctx.job.isCancelled) rethrow;`, or ends in `rethrow;` with no wait and no
checkpoint on the way, as a synchronous release or a log does. It is a lint
rather than a warning because a catch that has to wait for a release on a
cancellation too is reported as well: there `ctx.check()` first would leave the
resource behind, and the catch keeps its lines under an `// ignore:`. See
[Catching errors of the operation](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#catching-errors-of-the-operation).

Under solo_lints `ctx.emit`, `ctx.state` and `ctx.stateAs` of a `SoloContext`
are checkpoints as well, in the try block and in the catch. In the try block
the rule sees `ctx.state`, `ctx..state` and `ctx?.state`. A catch that begins
with `ctx.state++` or `ctx.state += 1` reads the state and asks the job; one
that begins with `ctx.state = 1` only writes it and is reported.

The quick fix inserts `ctx.check();` as the first line of the catch, or
`ctx?.check();` where the context may be `null`. Where the body declares the
name of the context again, in a variable, a pattern, a parameter, a type
parameter or a local function, there is no fix: the name may stand for
something else at the catch.

### async_on_cancel

```dart
ctx.onCancel(() async { // async_on_cancel
  await device.stop();
});
```

A callback of `onCancel` is synchronous, and the core catches only what it
throws synchronously. The future an `async` one returns is awaited by nobody:
the job ends before the device stops, and a failure of the stop goes to the
zone it runs in, past every observer. Keep the callback synchronous and hand
the stop to the core: `ctx.onCancel(() => ctx.unattended(device.stop))`. The
rule takes the callback of `ctx.onCancel` and of `onCancel:` of `ctx.join`, and
reports the `async` of a literal, a literal that returns a future and a
function torn off that returns one. See
[A stop that takes time](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#a-stop-that-takes-time)
on the cancellation page.

### sync_fake_async

```dart
fakeAsync((async) async { // sync_fake_async
  async.elapse(const Duration(milliseconds: 10));
  await job.cancel();
  expect(job.outcome, isA<Cancelled>());
});
```

An `await` in the callback suspends it, and nobody is left to move the fake
clock: the test hangs, or ends green with nothing run. Keep the callback
synchronous, move the clock with `elapse` and read `job.outcome`. The rule
reports the `async` of a callback given to `fakeAsync` or `FakeAsync.run`. See
[A cancelled open](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/testing.md#a-cancelled-open).

### bare_await

```dart
final job = Job<void>((ctx) async {
  while (true) {
    use(await ctx.abandonable(database.readAll));
    await Future<void>.delayed(const Duration(seconds: 1)); // bare_await
  }
});
```

A plain `await` does not hear a cancellation: the job is cancelled, and the
body still sits the delay out and goes on to the next line. Wait through the
context: `ctx.pause` instead of `Future.delayed`, `ctx.each` instead of
`await for`, which the rule reports with a message of its own, and for a call
`ctx.join` or `ctx.abandonable`. The two differ in what a cancellation does to
the call. `join` is for a call that must finish: it accepts the cancellation at
once, so `onCancel` can stop the call, waits for the call to come back and
throws only then. `abandonable` stops waiting at the cancellation and leaves
the call in flight. Steps that must not hear a cancellation until they end go
into `ctx.uncancellable`. See
[The context at a glance](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/reference.md#the-context-at-a-glance)
on the reference page of `async_job` and
[Letting time pass](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/time.md#letting-time-pass)
on its time page.

The rule looks at a job body, a function literal, a top-level function or a
method whose first parameter is a `JobContext`, also when it is named `_`. A
body that assigns to this parameter, `ctx = parent;`, is left alone: the name
may stand for the context of another job. Functions declared inside the body
are left alone: the actions of `join` and `uncancellable`, cleanup,
`unattended` work, local functions. A local function is reported where the body
awaits its call. The rule is quiet on a wait through a member of the context of
this body: `join`, `abandonable`, `uncancellable`, `pause`, `run` and `runAll`.
It is quiet on `value`, `done` and `cancel()` of a child that `ctx.each` brings
or that the body passed to `ctx.start` before in a final variable or a final
field, and on `Future.wait`, `[...].wait` and `(...).wait` of such futures, a
conditional of them and a final local variable holding one. A call that passes
the context to a parameter typed `JobContext`, positional or named, waits
through it. A release right after `ctx.disown(v)`, on the next line or under
`if (ctx.disown(v))`, has to run for a cancellation too. It is quiet on a value
that is not a future, in `finally`, in a catch that is `on Cancelled`, and in a
catch that takes a cancellation, untyped, `on Object`, `on Exception` or
`on Outcome`, and ends in `rethrow;` with no `return` and no `break` or
`continue` out of it before. A check at the top of a catch is not enough: it
hears a cancellation that has come, not one that comes during the wait after
it. A body of a job made with `cancellable: false`, as a literal or a constant,
is left alone, and so is a top-level function or a method every job of which is
made so.

In the body of a child, or a callback of `ctx.each`, the context of the parent
is in scope too, and a wait through it hears only the parent's cancellation.
The rule reports such a wait whether the body awaits it or hands its future
back, `(step) => ctx.abandonable(commit)`, and reports `ctx.check()` through
that context with a message of its own. `ctx.start` and `ctx.run` of the
parent's children from there are what they look like, and only a wait for them
counts. A function with a context declared in a body, or a literal kept in a
variable, may be called with the context it captures, and the rule does not
call that context another job's there.

A loop of plain waits inside one `ctx.join(() async { ... })` is not reported,
although a cancellation does not end it either. A child held in a `var`, a
parameter or a field that is not final, and a `...` in the list of
`Future.wait`, are reported though they wait through the context. So are a
local function that waits through the context itself, where the body awaits its
call, a future of the context taken further by `timeout` or `then`,
`Future.any`, a mapped list such as `jobs.map(ctx.run)` and a variable of a
pattern.

In a solo controller, a job that waits for a job of the controller's own queue
waits for itself: the job it waits for is queued behind it. In a `SoloLanes`
that holds within one lane, since a job of another lane runs on that lane's
pump. A pool runs several jobs at once, and a job that waits for a job of its
own pool waits for good under its own key, and under any once every place is
taken by such waits. This rule alone knows nothing of queues and reports such a
wait like any other plain one. Under solo_lints `await_own_queue` reports it
from a body queued on that controller, with a message about the queue, the lane
or the pool, and `bare_await` is quiet there.

It is a lint rather than a warning because tests wait in bodies on purpose, to
cancel a job midway. A project that gates CI on it turns it on as
`bare_await: warning` and puts `// ignore_for_file: async_job_lints/bare_await`
into the test files that hold a body on a plain wait.

### discarded_outcome

```dart
final upload = Job<void>((ctx) => ctx.join(() => api.upload(file)));
await upload.done; // discarded_outcome
showUploaded();
```

Reading `done` tells the core that the failure is handled, and the outcome it
brings is dropped here: a failed upload goes on to `showUploaded()`, and
nothing answers for the failure, not an observer's `onUnanswered` and not the
zone. Only an observer's `onError` hears it. Read the outcome with a `switch`,
await `value` to have the failure thrown, or call `ignoreFailure()` on the job
if its failure is not wanted. `value` throws a cancellation too, as
`Cancelled`, so it fits code for which a cancellation is a failure; other code
switches over the outcome. See
[A switch over `done`](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/outcomes.md#a-switch-over-done).

The rule reports a statement that awaits or just reads a `Future` of an
`Outcome` of async_job, `await job.done;` or `job.done;`, and such a future
returned, awaited or not, from a function whose return type, declared or
expected by the parameter or the variable it is given or assigned to, through
parentheses, `?:` or `??` as well, is `void`, `Future<void>` or
`FutureOr<void>`, as in `onRefresh: () => controller.load().done`. It goes by
the type, so a function of your own that returns `done` is reported where its
result is dropped. It is quiet when the job is a local variable or a parameter
whose `outcome`, `value` or `done` is read later in the same function, and when
`ignoreFailure()` was called on it before, as a statement or in a cascade of
its declaration. It is quiet on `then` too whose callback, written right there,
reads the outcome, `job.done.then((outcome) => record(outcome))`. A test that
waits for a job only to look at it afterwards reads `job.outcome` after
`await job.done;` and keeps the rule quiet that way.

Under solo_lints the rule is quiet only where `await_own_queue` reports the
wait: on an awaited or returned `done` of the own queue, lane or pool from a
body queued there, whatever the body names its context. A wait there is a wait
of the job for itself, a deadlock rather than a dropped failure. Elsewhere the
rule reports as it does without solo_lints, and a `done` of the own queue that
is not awaited is reported too. Waiting there for the job is the deadlock that
`await_own_queue` reports, so the report advises no wait: leave `done` unread
or call `ignoreFailure()`. On a job that names its expected errors, where
`ignore_failure_hides_bugs` reports that call, it advises only to leave `done`
unread.

The failure is answered for without anybody reading the outcome when the job is
continued with `then` or a handle of `shared()`, when it runs under `ctx.run`
or in `ctx.runAll`, or when the method that made it has called
`ignoreFailure()`. The rule does not see that and reports the line. A job of
solo with `isExpectedError` keeps an expected error away from `onUnanswered`,
but an unexpected one still goes there, and `await job.done;` silences exactly
that one. Switch over the outcome and rethrow what was not expected, or wait
for the end without observing the job through `whenFinished`, as
[Hearing the end without the failure](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/outcomes.md#hearing-the-end-without-the-failure)
shows.

The rule does not report `final _ = await job.done;`, `unawaited(job.done)`,
outcomes dropped in a list given to `Future.wait` or `[...].wait`, a callback
of `done.then` that does not look at the outcome or keeps or passes on the
outcome it gets, `(o) => kept = o`, `ctx.run(child).ignore()`, or a function
returning `done` that is itself returned from a function or put in a
collection.

### outcome_after_await

```dart
final upload = Job<void>((ctx) => ctx.join(() => api.upload(file)));
await saveDraft();
final outcome = await upload.done; // outcome_after_await
```

A failure nobody has observed is answered for one microtask after the job ends:
by the observer's `onUnanswered` if it mixes in `JobAnswerer`, otherwise by the
zone the job was made in. If the upload fails during `saveDraft()`, the zone
gets the error, and `outcome` brings the same failure a second time. Read
`done` right after the job is made, `final outcome = upload.done;`, and await
that outcome where the result is needed. For `value`, take the future at once
and mark it, `final value = upload.value..ignore();`: an early `value` alone is
a future that fails with nobody listening, and `ignore()` silences only that
report, while `await value` still throws. `await job.done;` after a wait with
the outcome dropped is reported by both rules, and the answer
`discarded_outcome` gives, `value` or `ignoreFailure()` on that line, is still
a read after the wait: read early and use the outcome. See
[Telling the core it is handled](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/outcomes.md#telling-the-core-it-is-handled).

The rule takes a local variable that is final or never assigned again, made by
a call, without a cascade and without `await`, whose type is a `Job` of
async_job or a subtype, or a type parameter bounded by one. It reports the
first observation of the job, `done`, `value`, `ignoreFailure()`, `then` or
`shared()`, when a wait stands between the declaration and it in the same
function: `await`, `await for`, or `yield` in an `async*` function. The actions
of `join`, `abandonable` and `uncancellable` count as the same function, since
they run when the call is made. A `ChildJob`, such as a job of `ctx.child` or
`Job.deferred`, does not run until it is started, so a wait before its start
does not count. A job of `Job.deferred` starts at its own `start()`, and a
child at `ctx.start(child)` of a job context: the waits after either count. A
child handed to `ctx.run` the rule no longer follows, as any argument below. A
`SoloJob` of solo is a `ChildJob` too, and solo_lints takes it for a job the
queue starts, so the waits after its declaration count, unless `job(...)` of
the controller, a lane or a pool made it, or `ctx.child` in a body of solo:
such a job is taken as any `ChildJob` not started yet. A `late` job that runs
at once is made at the first read of its variable, so for it only a wait after
that read counts; when the rule cannot tell that the read runs, as inside a
branch, after `&&`, `||` or `??`, behind `?.` or `?[` or in another `late`
initializer, it does not report the job. A `late` `ChildJob` is followed from
its start, as any other. `await job.cancel()` of the job itself is not such a
wait: its future ends before the failure is answered for. The members that do
not observe the job, such as `outcome`, `isRunning`, `cancel()`, `whenFinished`
and `start()`, do not stop the search. Any other use first, as an argument,
`ctx.run(job)` included, an assignment, a return, an element of a collection or
a variable captured by a closure, hands the job to code the rule does not
follow, and the rule is quiet.

The early read has a cost the rule does not hide. It marks the job observed, so
if the function leaves before it awaits the outcome, by an exception, a
`return` or, in a job body, a cancellation at a checkpoint, nobody hears the
failure. In a body a cancellation is an ordinary way out, so there run the job
as a child with `ctx.run`, whose failure the parent answers for, or wait in a
`try` and read the outcome in its `finally`.

A read after the wait costs nothing when the failure is taken care of
elsewhere: by an observer with `JobAnswerer` whose `onUnanswered` handles it,
by an `unansweredHandler` of a solo controller that takes it, by a method that
returns a job it has already observed, or in a test that waits for a job ending
in `Done` or `Cancelled`. Such a line is silenced with
`// ignore: async_job_lints/outcome_after_await`. The rule does not see an
observation in a loop whose wait stands later in the text but ran earlier, in
the previous pass, a job held in a field, a job made in one function and read
in another, or an observation in a closure other than the action of a waiting
call.

## Versions

The plugin works on Dart 3.10 and later, with `analyzer` from 12.1 to 14. A
Dart SDK that needs `analyzer` 15 does not load this version, and its rules
stay silent until a release lifts the bound.

A plugin the analysis server cannot build or load reports nothing, and
`dart analyze` prints “No issues found!” as on clean code. After an update of
Dart or Flutter, run it on a file a warning reports and see the diagnostic:

```dart
import 'package:async_job/async_job.dart';

Future<void> lose(Job<void> job) async {
  await job.done; // discarded_outcome
}
```

The rules know the types of async_job by their names and the library they come
from, without depending on the package. On a version of it where a name has
changed, a rule stays silent rather than reports code that is right. The rules
also know `wait`, the name of `abandonable` before async_job 1.0, so they check
code on 0.x the same way.
