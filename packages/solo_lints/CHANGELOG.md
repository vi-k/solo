## Unreleased

- `await_own_queue` takes a future that an `async` body of a future value
  returns, `Future<Future<int>> step(...) async => save().value`, for the value
  of the job and not for a wait where the body is given to `enqueue` or is a
  child such a body returns, written right in `run`: the queue goes on before
  it completes. A child or an action whose value its parent may wait for still
  counts. Before, the rule reported a deadlock there.
- `await_own_queue` leaves alone an inherited method a subclass gives by its
  plain name, `enqueue(step)`: it runs with `this` of the subclass, where what
  it calls may be overridden, as with `super.step`. Before, the rule read the
  methods of the base class and reported a deadlock an override did not have.
- `await_own_queue` sees the lane of a child or a `job(...)` that a local
  function starts on the context every call of it gives, `launch(ctx)` in the
  body that makes the job, by its name or another local name it is kept under.
  Before, the lane was not known, and the rule kept quiet about a deadlock in
  the lane.
- `discarded_outcome` does not advise `ignoreFailure()` on a job that
  `ignore_failure_hides_bugs` reports it on, one that names its expected errors
  with `isExpectedError`: the advice is to read the outcome or to leave `done`
  unread. Before, following the advice led to the other warning.
- `await_own_queue` follows a method given by its name to a place of a body
  written in a body given by a local name, `ctx.child(_save)` in a `step` given
  to `enqueue`: it runs where a body written in its place would. Before, the
  rule kept quiet in such a method, about a deadlock too.
- `await_own_queue` sees the lane of a child, of a handler of `each` and of a
  `job(...)` started in the job of a body queued in a lane, and of a handler of
  `collect` or `accumulate` of a lane: a wait there for a job of the same lane
  is a deadlock. Before, it named one only right in the body.
- The context in parentheses, `(ctx).emit(...)`, is the context for every rule
  of the plugin, those of async_job_lints included. They left it alone, and
  `bare_await` reported a wait through it.
- `await_own_queue` follows a body given by a local name, a local function or a
  local variable the file writes only with function literals and other such
  names, to every place the file gives it: `enqueue(step)` here or on a lane,
  `ctx.child(step)` or `job(step)` started by the context, an action or a
  cleanup given to a waiting call the body waits for, `await ctx.join(finish)`,
  a cleanup given to `onDispose`, and a call with the context,
  `await step(ctx)`. A function runs in the queue when every place of it does,
  and bodies that start each other when every way into them from outside does.
  Before, the rule kept quiet in such a body, about a deadlock too. A wait in a
  child for a group, a list, a record or a condition the parent holds, a job
  made by `job(...)` held in a final variable the body starts, a job or a
  future under a second name, and one made in the initializer of a `late`
  variable read only in the body it is declared next to count as well. So does
  a cleanup, an action or a child a child gives to the context of its parent.
  The rule only adds: no report it gave before goes, and `bare_await` and
  `discarded_outcome` keep quiet on such a wait only where `await_own_queue`
  reports it.
- `await_own_queue` takes a child its parent queues with `enqueueJob` for a job
  of its own: a wait there for a job the parent made before it is no deadlock,
  and the rule reported one. A child and a job made in a body count only where
  the file shows them started; one never started, held in a field or handed on
  is left alone. So is a held condition of the parent waited for in a function
  it gives by its name to other jobs alone.
- `await_own_queue` reports a wait for a child or a job the body makes and
  queues here itself, `enqueueJob(kid)` and then `await kid.done`: the job
  starts after the body, which waits for it. One the body also runs by its
  context is left alone, and so is one that may end without its turn: the body
  cancels it anywhere, or `Policy.droppable` drops it, which the file shows by
  the key of the job around or by a check for it, `identical(taken, kid)` or
  `kid.isFinished`.
- `bare_await` and `discarded_outcome` leave every wait `await_own_queue`
  reports to it: one in a cleanup of an action nobody waits for and one for a
  held condition in a function that is no body, `await () async {...}()`, got
  two warnings.
- `discarded_outcome` advises no wait on an outcome of the own queue, lane or
  pool dropped in a body queued there, `save().done;`: it advises to leave
  `done` unread or to call `ignoreFailure()`. It advised to await `value`, a
  wait `await_own_queue` then reported as a deadlock.
- `await_own_queue` is quiet on a wait in a function nobody waits for: the
  action of a dropped `join`, `abandonable` or `uncancellable`, alone or in a
  group, `unawaited(ctx.join(() async {...}))` or `unawaited(calls.wait)` of a
  list, a set or a record, a generator given as an action whose stream nobody
  reads, a cleanup of the call included, what `Future.microtask`,
  `Future.delayed` or `then` runs for a dropped future, a literal called and
  dropped right there, a callback of a timer, and a local function whose name
  is used only in these ways. The job ends without it, and the rule reported a
  deadlock. `discarded_outcome` reports the outcome dropped there.
- A body that assigns to its context, `ctx = parent;`, has no context for the
  rules: the name may stand for the context of another job. `await_own_queue`
  reported a deadlock in a cleanup or a child given to it; a wait of the body
  itself it reports as before.
- `stale_emit` sees a body in a lane the same whichever is declared first, when
  bodies start each other as children and give a method to a child: a method
  they all run in a lane runs there too. Before, one order of the declarations
  lost the write of that method.
- `await_own_queue` sees a wait for the own queue in a branch of a condition,
  `await (flag ? save(1).value : save(2).value)`, the same held in a final
  variable of the job or handed back by a cleanup, an action or a cleanup a
  condition picks, and a cleanup registered from `onCancel`, from `onCancel:`
  of `join` or from `unattended` work that is not `async`, nested in each other
  too: the job waits for that cleanup as well. `bare_await` and
  `discarded_outcome` keep quiet on such a condition, as on any wait
  `await_own_queue` reports.
- `await_own_queue` sees a body of this controller that types its context as a
  `JobContext`, `(JobContext ctx) async { … }` given right there to `enqueue`
  say: the place it is given to decides where it runs. It took such a body for
  one it does not know, and `bare_await` and `discarded_outcome` advised there
  a wait that hangs the queue the same.
- `await_own_queue` sees a wait in a body that names its context `_`, and
  `discarded_outcome` there, and on a `done` a body returns, is quiet only
  where `await_own_queue` reports the wait.
- `await_own_queue` sees the futures of a group, a list or a record held in a
  final local variable of the body, and reports the wait for it once, at the
  wait, also under a second name, `final b = a;`. It sees `.wait` on a name, an
  element `?future`, and an `eagerError` given by a constant `false`.
- `await_own_queue` takes a job or a future held in a variable only when it is
  made within the waiting job: in the text of the waiting body or of a body
  that runs the waiting one right there as a child, `ctx.child(...)`,
  `ctx.each(...)` or `ctx.run(job(...))` with `job` of this controller or of
  its lane. It reported a deadlock on one made before the body was queued, also
  in a body that names its context.
- `await_own_queue` takes a body for one of this controller only when it is
  written right there as the argument of a member of solo on it or on a lane, a
  member the controller declares again with `@override` included, or of `child`
  or `each` of a body queued here. It leaves alone a body kept in a local
  variable or declared as a local function, which it took for one of this
  controller wherever it went, and a body given to another controller or to a
  method of your own, one named `child` included.
- `discarded_outcome` is quiet on a `done` that an action written right in
  `join`, `abandonable` or `uncancellable` returns, and on the outcome such a
  call hands back, where `await_own_queue` reports the wait; it reported the
  outcome too.
- `stale_emit` sees a body kept under a local name and given to a lane or a
  pool, also one assigned in a nested function or given in parentheses.
- `bare_await` and `discarded_outcome` leave a wait for the own queue to
  `await_own_queue` only where it reports the wait: awaited, in a body queued
  there. A job or a group with a job of the own queue awaited in a body that
  `await_own_queue` does not see queued there, as in a body of another
  controller or of a core job, is reported as any other wait, an element under
  `if` or `for` included; so is an outcome of the own queue that nothing
  awaits. Before, a single job of the own queue of a `Solo` was left alone in
  any body, awaited or not.
- `outcome_after_await` takes a call typed by a type parameter bounded by
  `SoloJob` for a job the queue starts.
- `outcome_after_await` takes a child of `ctx.child` in a body of solo for one
  that runs only once it is started, as in the core: it reported a read of the
  child after a wait and before `start()`, where the child cannot have failed.
- `lane_outside_constructor` and `await_own_queue` take the body of a primary
  constructor as a constructor body.
- `await_own_queue` takes a method for one that queues on this controller only
  when every value it returns is a job of this controller, and leaves alone a
  method that hands on a job of another controller, where it reported a
  deadlock. `bare_await` and `discarded_outcome` no longer leave a wait for
  such a job to it.
- `await_own_queue` sees a wait for a job of the own queue held in a final
  local variable, `final job = sync(item);` and later `job.value`, or its
  future, `final outcome = sync(item).done;` and later `await outcome`, and the
  futures of `Future.wait([...])` and of a literal list or record before
  `.wait`. A held job is reported at the wait. A job made by `job(...)` and
  held is left alone, since the body may start it itself, and so is
  `Future.wait` with `eagerError: true`.
- `await_own_queue` and `stale_emit` take a method whose first parameter is the
  context for a job body when every reference gives it by name, `_like` or
  `_like<int>`, to a call that queues it there, `_likes.enqueue(_like)`, or to
  `child` or `each` of a body that runs there; `await_own_queue` also checks
  what such a method returns.
- The rules of the core are those of the next `async_job_lints`, with the new
  lint `async_on_cancel`, turned on by name, and methods as job bodies.
- The recognizers of solo moved here from `async_job_lints`, whose rules now
  ask this plugin about solo. No diagnostic changes by that.
- The README gives a `test/analysis_options.yaml` that turns
  `discarded_outcome` and `outcome_after_await` off under `test/`, and says
  that a plugin the analysis server cannot load looks like clean code.
- `await_own_queue` sees a wait in an action of a waiting call or in a cleanup
  written in parentheses, `ctx.onDispose((() async { ... }))`, positional or
  named; it kept quiet there.
- `await_own_queue` sees a future of the own queue that a cleanup hands back
  instead of awaiting it, `ctx.onDispose(() => close())` or
  `dispose: (_) => save().value`: the job waits for its cleanup, and the queue
  stood still with no warning. `discarded_outcome` is quiet on a `done` such a
  cleanup returns where `await_own_queue` reports the wait, and reports it on
  another controller.
- `await_own_queue` reports a wait in a cleanup with advice of its own: a
  cleanup takes no child, and the advice to run the job with `ctx.run` led
  there from the deadlock to a `StateError`.
- The rules read each method of the controller once when they ask whether it
  brings a job of the own queue: a chain of methods that call the one before in
  both branches of `?:` was read anew from each branch, the work doubling at
  every level, two seconds at twenty.

## 0.4.0

- Five rules learn the pools of `SoloLanes` in `solo` 2.1.
  `lane_outside_constructor` reports `pool(...)` outside the constructor body,
  with a message of its own: a pool is sealed with the lanes. `await_own_queue`
  reports a body queued in a pool that waits for a job of the same pool, with a
  message of its own: a job of the same key never starts while the waiting one
  runs, and with every place taken by such waits no job of the pool does, so
  the rule reports the wait whatever the key. `stale_emit` takes a body given
  to a pool as one given to a lane. `key_per_request` and
  `ignore_failure_hides_bugs` take the members of a pool as those of a lane.
  The README describes the pools in the sections of `lane_outside_constructor`,
  `await_own_queue` and `stale_emit`. Requires `async_job_lints` 0.2.4, which
  recognizes the pools. Under that version 0.3.1 already reports a wait for the
  own pool, with the message about a lane, and its `key_per_request` and
  `ignore_failure_hides_bugs` already take the members of a pool as those of a
  lane. `lane_outside_constructor` is a warning, on as soon as the plugin is
  named, so `dart analyze` fails on code with a pool that it passed before, and
  the release is a minor one.

## 0.3.1

- Requires `async_job_lints` 0.2.3. `await_own_queue` and `stale_emit` no
  longer report `close()` or `emit` in the child of a job that a `SoloLanes`
  hands to a `Solo`: the child runs in that `Solo`. `await super.close()` and
  `await super.cancelAll()` in a job body are reported as `await close()` is,
  and a body given to `super.enqueue(...)` counts as queued here.

## 0.3.0

- Two new rules for the lanes of `SoloLanes` in `solo` 2.0. `stale_emit`, a
  lint, reports `ctx.emit` in a job of a `SoloLanes` that writes a value built
  on the state as the job read it before an `await`: the other lanes write
  while the job waits, and the copy goes over what they wrote. It is a
  heuristic, and it does not see the answer of a server written whole, which
  loses those writes as well. `lane_outside_constructor`, a warning, reports
  `lane(...)` of `SoloLanes` called anywhere but right in a constructor body,
  as in a `late final` initializer or a method, where it throws once the set of
  lanes is sealed. The warning is on as soon as the plugin is named, so
  `dart analyze` fails on code it passed before, and the release is a minor
  one. The README describes both rules. They require `async_job_lints` 0.2.2,
  which exports what they ask of it.

## 0.2.1

- `await_own_queue` knows the lanes of `SoloLanes` in `solo` 2.0. It reports a
  job that waits for a job of the lane it runs in, queued by
  `_likes.enqueue(...)` or by a method that queues in `_likes`, from a body
  queued in `_likes`, and names the lane. A wait for another lane is no
  deadlock and stays with `bare_await`, as does a wait where the lane is not
  seen: a lane from a getter, a lane the controller takes rather than declares
  by `lane(...)` in its constructor body, a lane declared in another file (a
  superclass there or another part of the library), a job from a field or a
  parameter, a body of a child or a handler of an accumulator. `close` and
  `cancelAll` are reported for any controller, `SoloLanes` and a controller
  with `SoloStream` included.
- `discarded_outcome` leaves a wait for the own lane to `await_own_queue`, as
  it leaves the wait for the own queue of a `Solo`.
- `key_per_request` and `ignore_failure_hides_bugs` take `enqueue`,
  `enqueueJob`, `job`, `collect` and `accumulate` of a lane as they take those
  of a `Solo`.
- Requires `async_job_lints` 0.2.1, which knows the lanes.

## 0.2.0

- The two new warnings of `async_job_lints`, `discarded_outcome` and
  `outcome_after_await`, come with it: an outcome of `done` that is awaited and
  dropped, and the first read of a job's result that comes after a wait. They
  are on as soon as the plugin is named, so `dart analyze` fails on code it
  passed before, and the release is a minor one. The README lists them among
  the seven rules of the core.

## 0.1.5

- The five rules of the core, `ctx_in_cleanup`, `release_on_the_call`,
  `catch_without_check`, `sync_fake_async` and `bare_await`, come from the new
  package `async_job_lints`, for code on async_job alone. This plugin includes
  them under the same names, so `diagnostics:` and `// ignore:` stay as they
  are. Their changes are listed in the changelog of `async_job_lints`. The ids
  of the quick fixes of `release_on_the_call` and `catch_without_check` begin
  with `async_job_lints.fix.` instead of `solo_lints.fix.`, so an editor
  binding that names an old id needs the new one. Name one of the two plugins,
  not both.
- The README describes the package as the plugin for solo and flutter_solo, and
  the rules of the core link to the README of `async_job_lints`.
- The package has an example: a recorder with three mistakes, the lines the
  plugin reports and the same job fixed.
- `pubspec.yaml` names the documentation site, and pub.dev links to it.
- The blocks of the README ask for this version.

## 0.1.4

- The tests run against async_job and solo 1.0.0; the rules have not changed.
- The README no longer names `wait` among the members of the context, since
  async_job 1.0 has no `ctx.wait`. Its Versions section says that the rules
  still know `wait`, the name of `abandonable` before 1.0.
- The blocks of the README ask for this version.

## 0.1.3

- The README links to the page of the package on the documentation site.
- The README says that `dart analyze` shows the diagnostics of the plugin on
  the root of the package or on single files, but not on a folder below the
  root, such as `lib`.

## 0.1.2

- The README no longer says that `flutter analyze` reports the diagnostics of
  the plugin: from Flutter 3.44 on it shows none of them, and a Flutter package
  runs `dart analyze` for the plugin.

## 0.1.1

- `bare_await`, a lint: an `await` in a job body that waits past the context,
  so a cancellation of the job does not end the wait, and an `await for` that
  reads a stream past `ctx.each`. It is quiet in cleanup, in the actions of
  `join` and `uncancellable`, in `unattended` work, in `finally`, in a body
  made with `cancellable: false` and on a release right after `ctx.disown`.
- The README says how to raise a rule to a warning, that `dart fix` does not
  apply the quick fixes of a plugin, and that Dart 3.12 prints each diagnostic
  of the analyzer twice in a package that names a plugin.

## 0.1.0

Initial release. An analyzer plugin for code built on `async_job` and `solo`,
for Dart 3.10 and later.

- `ctx_in_cleanup`, a warning: a waiting member of the context called in
  cleanup, where it throws `StateError`.
- `release_on_the_call`, a warning: a release registered on the line under the
  call that brings the resource, where a cancellation loses it.
- `catch_without_check`, a lint: a broad catch in a body that acts before
  asking the job whether it was cancelled.
- `sync_fake_async`, a warning: an `async` callback of `fakeAsync` or
  `FakeAsync.run`.
- `await_own_queue`, a warning: a job of a `Solo` controller that waits for a
  job queued on the same controller, or for its `close()` or `cancelAll()`.
- `key_per_request`, a lint: a `Policy.droppable` job whose key reads no
  argument while its body does, so a later caller gets the result of the first.
- `ignore_failure_hides_bugs`, a lint: `ignoreFailure()` on a job that names
  its expected errors in `isExpectedError`, which hides the bugs the predicate
  lets through.
- Quick fixes for `release_on_the_call` (the release moves into `dispose:` or
  `discard:` of the call), `catch_without_check` (`ctx.check();` becomes the
  first line of the catch) and `key_per_request` (the arguments the body reads
  go into the key).
