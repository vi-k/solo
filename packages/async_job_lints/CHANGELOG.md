## Unreleased

- The context in parentheses, `(ctx).run(kid)`, is the context for every rule.
  `bare_await` reported a wait through it, and the other rules left it alone.
- A body that assigns to its context, `ctx = parent;`, has no context for the
  rules: the name may stand for the context of another job, and what goes
  through it is left alone. They took it for the context of the body.
  `contextNamed` gives `null` for such a parameter, `jobContextOf` and
  `jobContextOfMethod` give it with `assigned:`, and `discarded_outcome`, which
  reports in such a body all the same, asks the plugin on top there as in one
  that names its context `_`.
- `discarded_outcome` asks the plugin on top a new question,
  `PluginOnTop.reportsIgnoreFailure`, with the units of the library, about each
  outcome it reports, `false` by default; of a waiting call about the one value
  its action returns too, and of a `?:` about both branches. Where the answer
  is `true`, it does not advise `ignoreFailure()`, with codes of its own: the
  plugin reports the call on that job.
- `discarded_outcome` asks the plugin on top a new question,
  `PluginOnTop.waitNeverEnds`, about each outcome it reports, `false` by
  default. Where the answer is `true`, it advises to leave `done` unread or to
  call `ignoreFailure()`, with a code of its own: a wait for the job there may
  never end.
- `discarded_outcome` asks the plugin on top about every place it would report
  a dropped outcome: `silencesWait` about a `done` dropped in a body that names
  its context, `silencesOutcome` about one dropped anywhere else, in a body
  that names it `_` or outside any body, and about a `done` any function
  returns. Before, it asked only inside a job body it found itself and reported
  the rest without asking. A plugin on top that follows bodies given by their
  names answers there; one that answers `true` too widely now keeps quiet in
  more places.
- `outcome_after_await` takes `ctx.start(child)` of a job context for the start
  of the child, as `start()` of a job of `Job.deferred`: the waits after the
  call count. Before, it took the child handed there for one it no longer
  follows and kept quiet. `bare_await` takes a cascade for its target, so the
  value of a child held as `final value = child.value..ignore();`, as the
  advice of `outcome_after_await` writes it, is waited for through the context.
- `waitingContext` and `cleanupContext` take an action or a cleanup a condition
  picks, `ctx.join(quick ? () => a() : () => b())`, as they take it given
  alone. `catch_without_check` and `outcome_after_await` took such an action
  for a function that runs on its own. `ctx_in_cleanup` looks into each branch
  of such a cleanup, and `discarded_outcome` asks the plugin on top about what
  each branch of such an action hands back.
- `discarded_outcome` asks about a `done` dropped in a local function with a
  context of its own as that context says, named or `_`, not as the body around
  does.
- `discarded_outcome` asks the plugin on top a new question,
  `PluginOnTop.silencesOutcome`, about a `done` in a body that names its
  context `_` and about a `done` a body, a cleanup or an action written right
  in a waiting call returns, as awaited, and about it again where a statement
  drops, or a body returns, the outcome such a call hands back, through nested
  waiting calls too; it reported those without asking. By default the answer is
  that of `silencesWait`. `jobContextOf`, `jobContextOfMethod` take `wildcard:`
  to give a context named `_`.
- `waitingContext` takes any expression given as the action, the name of a
  local function included, `ctx.join(finish)`.
- `waitedTogether` takes a group, a list or a record held in a final local
  variable of the same function, a list only where the wait is the one place
  its variable is named, `.wait` on a name, an element `?future`, and an
  `eagerError` given by a constant `false`; a variable holding another such
  variable, `final b = a;`, is followed to the group. With `anywhere: true` the
  variable may be one of a function around. `bare_await` asks the plugin on top
  about the futures of such groups one by one, about a final variable named
  again only once for each type it is read with.
- `catch_without_check` sees a getter read in a cascade or with `?.` in the try
  block, and takes a catch that begins with `ctx.state++` or a compound
  assignment of a getter the plugin on top names for one that asks the job; a
  plain write is still reported. The quick fix writes `ctx?.check();` for a
  context that may be `null`, and is not offered where the body declares the
  name of the context again.
- `ctx_in_cleanup` looks into a cleanup passed to a cleanup member of
  `JobContext` that a context of the user's own declares again.
- `outcome_after_await` takes a call typed by a type parameter bounded by a
  `Job` for one that makes a job, and asks the plugin on top about it.
- `bare_await` reports a body of a child, or a callback of `ctx.each`, that
  hands back the future of a wait through the context of the parent with no
  `await`, `(step) => ctx.abandonable(commit)`, and `ctx.check()` through that
  context. Both hear only the parent's cancellation; the rule reported only an
  `await` of such a wait.
- `bare_await` and `catch_without_check` take a method whose first parameter is
  a `JobContext` for a job body, as they take a top-level function: an
  instance, a static and an extension method alike. A body written as
  `Future<void> _suggest(JobContext ctx, String text)` and run as
  `Job<void>((ctx) => _suggest(ctx, text))` waited bare with no diagnostic.
  `bare_await` leaves a method every reference of which goes to a job made with
  `cancellable: false`, and a method whose context may be `null` is no body.
  Code that writes bodies as methods gets new diagnostics.
- A new lint, `async_on_cancel`, turned on by name: a callback of
  `ctx.onCancel` or of `onCancel:` of `ctx.join` that returns a future, an
  `async` literal, a literal that returns a future or a function torn off that
  returns one. Nobody awaits that future, and its failure goes past every
  observer.
- `bare_await` takes a final local variable that holds another name of a
  context, `final parent = ctx;`, for that context, and leaves alone a context
  captured by a function declared in a body or by a literal kept in a variable:
  such a function may be called with the very context it captures.
- `discarded_outcome` takes `done.then(...)` whose callback reads its outcome,
  `(outcome) => kept = outcome`, as a read of it. A callback that only hands
  the outcome on, `(outcome) => outcome`, is still reported.
- The rules know async_job alone, and a plugin on top tells them about its
  package. Breaking for such a plugin: `registerAsyncJobLints` takes `onTop`, a
  `PluginOnTop`, in place of `ownQueueReportedElsewhere` and
  `ownLaneReportedElsewhere`. The plugin extends the class and answers three
  questions: whether a wait is to be left alone, whether a member of a context
  is a checkpoint, and whether a job runs only once something starts it.
- Breaking for a plugin on top: `plugin_api.dart` no longer exports the
  recognizers of solo, `isSolo` and the others by the names of its types,
  `isSoloMember`, `readsState`, `controllerAround`, `ownQueueCall`,
  `queueLaneOf`, `QueueLane`, `queuedBodyOf`, `isPoolField` and
  `declaresQueueOwner`, which solo_lints holds for itself and does not export,
  and `queueCallOf` and `declaresLane`, which are gone. New there are
  `PluginOnTop`, `contextNamed`, `isTypeFrom`, `jobContextOfMethod`,
  `finalLocalValue` and `waitedTogether`, the futures of `Future.wait([...])`
  and of a literal list or record before `.wait`.
- With this plugin named on code of solo, where the README has solo_lints named
  instead, four rules answer otherwise; under solo_lints they answer as before.
  `discarded_outcome` reports a dropped `done` of the own queue in a job body
  too. `emit`, `state` and `stateAs` of a `SoloContext` are no checkpoints:
  `ctx_in_cleanup` does not report them in cleanup, and `catch_without_check`
  reports a catch that begins with one and leaves alone a try block that
  reaches nothing else. `outcome_after_await` leaves alone a `SoloJob`, which
  is a `ChildJob`, until a `start()`.
- The README gives a `test/analysis_options.yaml` that turns
  `discarded_outcome` and `outcome_after_await` off under `test/`, and says
  that a plugin the analysis server cannot load looks like clean code.
- `waitingContext` and `cleanupContext` take an action or a cleanup written in
  parentheses, `ctx.join((() async { ... }))`, as they take it without them.
  `catch_without_check` and `outcome_after_await` took such an action for a
  function that runs on its own, and `discarded_outcome` did not ask the plugin
  on top about the outcome it hands back.
- `bare_await` follows each final variable of a wait through the context once.
  A group named twice in the next one, `Future.wait([a, a])`, made it follow
  the chain anew at every reading, twice as long at each level: twenty levels
  took a minute of analysis.
- The quick fix of `release_on_the_call` takes a release written in
  parentheses, `ctx.onDiscard((() => a.close()))`, as it takes it without them;
  it offered nothing there.

## 0.2.4

- `plugin_api.dart` exports `isSoloQueueOwner`, `isSoloPool`,
  `declaresQueueOwner` and `isPoolField`, for the rules of a plugin on top
  about the pools of `SoloLanes` in `solo` 2.1. `isSoloQueueOwner` tells a
  `SoloQueueOwner`, a `SoloLane` or a `SoloPool`, and `declaresQueueOwner`
  tells whether a `lane(...)` or a `pool(...)` on `this` or `super` declares a
  lane or a pool right in a constructor body; `declaresLane` still speaks of
  `lane(...)` only. A `SoloPool` field declared there by `pool(...)` is a field
  of the own queue for `queueLaneOf`, as a lane field is: a wait in a body of
  the pool for a job of the same pool is `QueueLane.own`, one for a job of
  another pool or lane `QueueLane.other`, and under `ownLaneReportedElsewhere`
  `bare_await` and `discarded_outcome` leave the wait for the own pool to the
  plugin on top. `queuedBodyOf` gives such a field as the lane of a body, and
  `isPoolField` tells a pool by the `pool(...)` that declares the field: a
  field typed `SoloQueueOwner` holds a lane or a pool alike. `isSoloMember`
  takes a member of a pool for that of a `Solo`, as it takes one of a lane:
  `outcome_after_await` sees that `job` of a pool makes a job without queueing
  it.
- solo_lints 0.3.1 takes this version by its `^0.2.3` and sees the pools with
  it: a wait for the own pool from a body queued in it is its
  `await_own_queue`, with the message about a lane, rather than `bare_await` or
  `discarded_outcome`, and its `key_per_request` and
  `ignore_failure_hides_bugs` take the members of a pool as those of a lane.
  solo_lints 0.4.0 speaks of the pool.
- The README says in the sections of `bare_await` and `discarded_outcome` that
  a wait for the own pool goes to `await_own_queue` of solo_lints, as a wait
  for the own lane does.

## 0.2.3

- `queuedBodyOf` takes a child made on the context of a job of another
  controller for a body of that controller, not of this one: `await_own_queue`
  and `stale_emit` of `solo_lints` no longer report `close()` or `emit` in the
  child of a job that a `SoloLanes` hands to a `Solo`. A call on `super` is the
  controller's own, as a call on `this` is: `await super.close()` in a job body
  waits for the own queue, and a body given to `super.enqueue(...)` is queued
  here.

## 0.2.2

- `plugin_api.dart` exports `isSoloLanes`, `controllerAround`, `declaresLane`,
  `callsOn` and `readsState`, for the rules of a plugin on top about the lanes;
  `solo_lints` 0.3.0 requires them. `declaresLane` tells whether a `lane(...)`
  on `this` or `super` declares a lane where `SoloLanes` lets it, right in a
  constructor body, and `queueLaneOf` takes a lane field from the same place: a
  field assigned from `super.lane(...)` is the controller's own now, as one
  from `lane(...)` is.

## 0.2.1

- The rules know `solo` 2.0: `SoloController`, the base of `Solo` and of the
  new `SoloLanes`, and `SoloLane`, a lane of `SoloLanes`. `outcome_after_await`
  takes `job` of a lane as it takes `job` of a `Solo`, as a job that does not
  run until it is queued.
- `plugin_api.dart` exports `isSoloController`, `isSoloLane`, `queueLaneOf` and
  `QueueLane`, and `queueCallOf` and `queuedBodyOf`, which a rule on top asks
  to agree with `bare_await` on the call a wait is for and on the body queued
  on the controller. `queueLaneOf` tells whether a wait in a job body is for
  the lane the job runs in, for another lane or not known, and `isSoloMember`
  with `Solo` takes the member of the same name of `SoloLane` too, so the rules
  of a plugin on top that name `enqueue`, `enqueueJob`, `job`, `collect` and
  `accumulate` of a `Solo` see those of a lane.
- `registerAsyncJobLints` takes `ownLaneReportedElsewhere`: with it,
  `bare_await` and `discarded_outcome` leave a wait for the own lane to the
  plugin on top. Without it, as from `solo_lints` 0.2.0, which knows no lanes,
  they report that wait as any other. `ownQueueCall` keeps its signature and
  its answers for a `Solo`, and finds `close` and `cancelAll` of a `SoloStream`
  mixed into a `Solo`.
- `bare_await` and `discarded_outcome` leave a wait for the own lane to the
  plugin on top only from a body queued in that lane, where the plugin reports
  it, and `discarded_outcome` only an awaited one: a `done` dropped without
  `await` waits for nothing. A lane field is the controller's own only when
  every write to it in its class is `lane(...)` in a constructor body: a lane
  the controller takes, from a constructor parameter, an initializer list or a
  setter, may be another controller's, though a constructor declares it too.
  For the own queue of a `Solo` both rules answer as in 0.2.0.

## 0.2.0

- Two new warnings on the result of a job, on as soon as the plugin is named:
  `discarded_outcome` reports an outcome of `done` that is awaited and dropped,
  where the failure reaches nobody, and `outcome_after_await` reports the first
  read of a job's result that comes after a wait, where the failure has gone to
  the zone before the read. `dart analyze` fails on code it passed before, so
  the release is a minor one.
- The README sends the reader for the table of the context to the reference
  page of `async_job`, where the table moved from its README.

## 0.1.1

- The message of `bare_await` and its section of the README no longer set
  `ctx.join` beside `ctx.abandonable` and `ctx.pause` as a wait that a
  cancellation cuts short, with only `ctx.uncancellable` for steps that must
  run to the end. `join` waits for the whole call and throws only after it; the
  message and the README now say what each of the four is for.

## 0.1.0

- The first release. The five rules for code on async_job, `ctx_in_cleanup`,
  `release_on_the_call`, `catch_without_check`, `sync_fake_async` and
  `bare_await`, and the quick fixes of `release_on_the_call` and
  `catch_without_check` come from solo_lints 0.1.4 and behave as they did
  there, with two changes: `bare_await` reports a wait for a job of the own
  queue of a solo controller, which solo_lints leaves to `await_own_queue`, and
  the ids of the quick fixes begin with `async_job_lints.fix.` instead of
  `solo_lints.fix.`.
- `package:async_job_lints/plugin_api.dart` registers the rules in another
  plugin, for analyzer plugins built on top of this one.
- The package has an example: a recorder on async_job with three mistakes, the
  lines the plugin reports and the same job fixed.
