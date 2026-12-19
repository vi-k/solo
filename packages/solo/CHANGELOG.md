## Unreleased

### Documentation

- The README asks for `solo_lints: ^0.5.0`, which carries the rules of
  `async_job_lints` 0.3.0 and sees more waits for the own queue.

## 2.2.2

### Fixed

- A `Solo` and a lane start one job at a time, and a pool stays within its
  places, when code the pump runs while it takes a job — a `canStart` rule, a
  `Solo.debug` callback on a `drop` line — flushes the microtasks of a
  `fakeAsync`. The pass of the pump those microtasks ran started the next
  queued job beside the one being taken: two root jobs of a `Solo` or a lane
  ran together, and a pool ran past its places. For the same reason the
  `queue has no ready jobs` line of a group waiting in a lane or a pool came
  twice. A pass those microtasks ask for now runs once the pass under way ends:
  a job queued there starts after it, not inside the code that flushed them.
- `queue.clear()`, `cancelAll`, a cancelling `close` and a `keepLatest` or
  `restart` that replaces the jobs of a key cost each job they end the same
  again, as in 2.1.1. Since 2.2.0 they cost the square of the number of jobs
  they end: 160 000 queued jobs took 9 seconds to clear, where 2.1.1 took a
  fifth of a second.
- Children of one root that run together cost each the same to end, however
  many there are. The controller took each job that ended out of a list of its
  running jobs, and each removal moved the jobs after it: a root with n
  children paid n² for them, and 64 000 children took seven seconds to end
  where the core took a third of a second.
- Once the body of a job has ended, its rules cancel nothing, whoever reads
  through its context. A child that kept the context of its parent, a callback
  of `each` or unattended work that read `state`, called `check` or waited
  through that context after the body ended cancelled the job by its rules: an
  outcome of `Done` became `Cancelled(rules)`, and the cascade cancelled its
  children too, the reader among them. The read now throws the refusal of the
  rules into the code that read, and the job keeps the outcome its body chose.

### Changed

- Requires `async_job` 1.1.3 (`>=1.1.3 <1.2.0`). The promise below, that a
  debug callback leaves the engine consistent whatever it calls, needs the
  fixes of `Job.debug` in that version.

### Documentation

- The README says where the package compiles: the Dart VM, JavaScript and Wasm;
  that its tests run on the VM; and that on the web an order the guides do not
  promise can differ by a microtask.
- [Cancellation](doc/cancellation.md) says that a minified build for the web
  prints the type in `is not Ready` as a label such as `minified:du`.
- The README, the dartdoc of `Solo.debug` and the diagnostics page say that
  whatever a `Solo.debug` or `Job.debug` callback calls into a controller or a
  job leaves the engine consistent, and that the order and the outcome of such
  a call are not part of the version promise.

## 2.2.1

### Fixed

- `externalSetState` throws its `StateError` when a `Solo.debug` callback on
  its line, or on the `state:` line it says next, lets closing finish by
  flushing the microtasks of a `fakeAsync`. An assertion failed instead, or the
  state of the closed controller moved.
- An `emit` over a write of another lane or pool gets its `emit over a write`
  line from `Solo.debug` when that write comes from a job a `Solo.debug`
  callback woke during the `emit`, on its `state:` line or on a line of the
  warning itself, as it does when the write comes before the `emit`.

## 2.2.0

This package re-exports `async_job` whole, so the changes of the core are this
package's too: see
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Added

- Requires `async_job` 1.1 (`>=1.1.0 <1.2.0`), and re-exports what it adds.

### Changed

- The cancellation `cancelAll` asks of a running job carries the stack trace of
  the `cancelAll` call, as the ones of a cancelling `close()` carry the trace
  of `close()`; its top frame was `JobBase.cancel`.

### Fixed

- `Solo.debug` no longer gets the line `queue has no ready jobs` from a step
  that a cancelling `close()` ended, made from a `canStart` rule, a
  `Solo.debug` callback or a finish handler the step ran.
- A job queued by a `Solo.debug` callback on the `enqueue` line of a
  `Policy.keepLatest` or `Policy.restart` job of its key stays queued: that
  call no longer cancels it.
- A cancelling `close()` made by a `Solo.debug` callback on the line
  `close: draining` cancels the work instead of letting the drain run, and one
  made on the line `close: the drain gives way` no longer repeats that line.
- A state set by a `Solo.debug` callback on the `state:` line of another change
  is taken before that change, and `onChange`, the observers and the listeners
  hear the two in that order instead of hearing the older one last. A
  correction of `ifFailed` or `ifCancelled` whose right that state takes away
  is dropped, and they hear the state set on the line alone.
- A job whose end a `Solo.debug` line announces ends that way: dropped by a
  closed controller, as a duplicate of `Policy.droppable`, replaced by
  `Policy.keepLatest` or `Policy.restart`, turned down by its start rules, or
  failed by a rule that threw. A `cancel()` or a cancelling `close()` the
  callback makes on that line no longer replaces that end, and such a `close()`
  completes only once the job has ended. A `Policy.droppable` call of its key
  made there no longer gets that job back: it is answered as if the job had
  ended already. The `pending` of a drain read there no longer lists it.
- The jobs a `Policy.keepLatest` or `Policy.restart` call replaces, the running
  job of the key a `Policy.restart` call cancels, the jobs `SoloQueue.clear`
  and `cancelAll` take out of the queues, the running jobs `cancelAll` cancels,
  and the jobs a cancelling `close()` ends are that call's from its
  `Solo.debug` line on, and the descendants of a running job it cancels with
  it: the `enqueue` line of the replacing call, the `remove` lines of the jobs
  these calls remove, and the lines `close` and `close: the drain gives way`.
  The same holds without `Solo.debug` in the `whenFinished` and `whenCancelled`
  handlers of the jobs these calls end and in the `onCancel` callbacks of the
  running ones, which run while the rest wait their turn. A `cancel()`,
  `SoloQueue.remove`, `SoloQueue.clear` or cancelling `close()` made there,
  with `force: true` or without, no longer ends them with its own reason: they
  end `Cancelled(replaced)`, `Cancelled(closed)` or with the reason `clear` or
  `cancelAll` names, and a descendant `Cancelled(parent)`. What that code asked
  is made when the call lets go of a job without ending it: a restart whose new
  job that code took out again, a running job that turned the call down or
  holds it back, a removal the key of a pool throws in. A close made there
  waits for these jobs before it finishes, and until they are over `pending`
  names the queued ones among them, printed as
  `SoloPending(closing, 1 queued, ended by another call: ...)`, instead of
  being `null`. A replacement made there leaves them to the first call, and a
  `Policy.droppable` call or `lastJobWhere` made there no longer finds them; as
  before, neither looks at children, and a controller a cancelling `close()`
  closed answers `Policy.droppable` without looking. An event an accumulator of
  an open controller gets there starts a new group instead of joining one the
  call is about to end, and joins one the call leaves alone as before. If that
  new group is the first of a `throttle(startAtOnce: false)`, its interval
  starts once the call has removed the groups it was about to end, not at the
  `add`; if the call lets one of them go instead, that group keeps its place
  and the interval it has served, and the new group starts none. An interval
  already running goes on. `pending` read there before such a close no longer
  lists them, among the queued jobs or as the job in the window of its start
  rules. A not cancellable job turns the call down, as before. A running job in
  an uncancellable section holds the call back, as before, and now keeps it
  ahead of what that code asks: the job ends with the reason of the call, not
  with the one a handler asked meanwhile, and `lastJobWhere` and
  `Policy.droppable` find it running while it is in the section, as they find a
  running job that enters such a section during the call. Once it leaves the
  section during the call, they no longer find it. A running job whose section
  holds back its own `timeout` keeps the reason of the call right behind the
  deadline, instead of the one a handler asked. In both, if the running job was
  in the section when the call took it, a cancellation of its `keepWhile` rule
  that a handler brings about takes the place of what the section holds back at
  once, the deadline and the call among it, as it does without the call. A
  descendant of a running job the call cancels ends with the cascade when a
  handler cancels it also if it started during the call, or if the call took
  the running job over from another call. A child that code starts under a
  running job a cancelling `close()` or `cancelAll` is about to cancel does not
  start: `run`, `start`, `each` and `runAll` turn it away with
  `Cancelled(parent)` and throw the cancellation the running job is about to
  end with, as they do after the call; a body that lets it out ends the running
  job with it. Under a descendant of the running job they throw one made ahead
  of the cascade, with the same chain of reasons: the descendant ends with
  another, which the cascade makes, unless its body lets that refusal out
  before the cascade comes and ends it with that very refusal.
- When the cancellation of one running job throws — a cascade down a chain of
  children deep enough to overflow the stack — `close()` and `cancelAll` still
  cancel every other running job. The first error comes out of the call once
  all of them have heard of it, and a later `close()` returns a future that
  completes once they are over.
- A `Policy.restart` call whose key throws as it looks up the running job of
  the key throws before it queues the new job: the body of that job no longer
  runs, and the job can be queued again.
- Once the end of the new job of a `Policy.restart` call is decided — removed,
  cancelled or turned down by its start rules — the call lets go of the running
  job it was going to cancel at once, before the line that says so: that line
  and the code after it find the running job going on, and a cancellation asked
  of it meanwhile is made before that line. Its descendants stay the call's
  until the call is over, so a cancellation asked of one of them there waits
  behind the cascade of a cancellation of the running job.
- `SoloQueue.remove` and `SoloQueue.clear` count only the jobs that call took
  out: a not cancellable job that refused them and that a `Solo.debug` callback
  then removed with `force: true` on the line of the refusal is counted by the
  forced call alone.
- The `debounce` window of an accumulation group and the first interval of a
  `throttle(startAtOnce: false)` start when the controller queues the group's
  job, before its `enqueue` line, and a new `debounce` window of an
  `AccumulationPolicy.replace` group before its `move` line. Code that runs
  there — a `Solo.debug` callback, an overriding `enqueueJob` — and cancels the
  group, runs the pump or lets time pass finds the window running, as code
  after `add` does.
- `enqueueJob` with `Policy.droppable` throws `StateError` for a job that the
  `==` or `hashCode` of its key took while the call looked the key up — started
  as a child or queued — instead of queueing a job already running or queued.
- A child whose `canStart` ends the body of its parent while it answers,
  completing what the body awaits with a `Completer.sync`, is refused with a
  `StateError` and ends with it. It used to start past the end of the body, and
  a parent with no other child running had already finished without waiting for
  it.

### Documentation

- `doc/riverpod.md` keeps the bridge of a controller under a provider and what
  it costs; the sections on a camera, a form and a price are gone, and the
  side-by-side scenarios stay on `doc/vs-bloc.md`.

## 2.1.1

### Fixed

- A waiting job of a pool that a `Solo.debug` callback makes ready on the line
  `queue has no ready jobs` starts. Removing or moving a waiting group of a key
  from there used to leave the next job of the key queued until the group's
  timer fired, or for good when the group was removed.

### Documentation

- The README asks for `solo_lints: ^0.4.0`, whose rules see the pools of
  `SoloLanes`: `lane_outside_constructor` reports `pool(...)` outside the
  constructor body, and `await_own_queue` reports a body queued in a pool that
  waits for a job of the same pool.

## 2.1.0

### Added

- `SoloLanes.pool(name, concurrency: n)`, which declares a pool in the
  constructor body as `lane` declares a lane, and `pools`, which lists them. A
  pool is one queue whose root jobs run up to `n` at once; a key keeps the
  order of its jobs there under every `Policy`, so a queued job whose key a
  running job of the pool holds waits for that one, and the jobs of other keys
  go past it. A child takes no place. See
  [A pool of places](doc/lanes.md#a-pool-of-places).
- `SoloPool<S>`, a pool, with the members of a lane and `running`, the jobs
  that run now in the order they started, in place of `current`.
- `SoloQueueOwner<S>`, what a lane and a pool have in common, for code that
  reads neither `current` nor `running`. `SoloLane` implements it and gains no
  member.
- `pending` of a `SoloLanes` lists a pool with an entry for each running job
  and one `SoloPendingQueue` for the jobs that wait for a place, which prints
  as `SoloPending(waiting for a place, ...)` outside a drain. A `Solo.debug`
  line says what a queued job of a pool waits for: a key or a place.

### Notes

- A subclass of `SoloLanes` with a member of its own named `pool` or `pools`
  either no longer compiles or overrides the new protected member: rename it.

## 2.0.1

### Documentation

- The README asks for `solo_lints: ^0.3.0`, which brings the warning
  `lane_outside_constructor` and the lint `stale_emit` for the lanes of
  `SoloLanes`.
- [A read at the write](doc/lanes.md#a-read-at-the-write) says that the lint
  `stale_emit` of `solo_lints` reports its first attempt, and that the lint
  does not see a reload whose answer is written whole.
- The feed of [A merge](doc/lanes.md#a-merge) puts back no confirmed mark that
  the posts of a reload cover when a like fails or is cancelled: the posts say
  what the server holds, an unlike from another device included.
- [W on a record](doc/lanes.md#w-on-a-record) says what the writes of
  `StudioController` keep: both keep the camera by hand and change only the
  notice.
- [The table of cases](doc/lanes.md#the-table-of-cases) says that a `droppable`
  continuation queued during a drain gets the job its key has in the other
  lane, as it would before the close.
- The entry of 2.0.0 on the frames of a stack trace names `Solo._pump` and
  `Solo._schedulePump` too, and the frame `SoloController._step` that a job the
  pump cancels at its start gains.

## 2.0.0

### Breaking changes

- **The hooks of `SoloObserver` take a `SoloController<Object>` instead of a
  `Solo<Object>`.** An override that names `Solo<Object>` no longer compiles:
  Dart does not let an override narrow the type of a parameter. Nor does one
  that reads `current` or `queue`, members of `Solo` that `SoloController` has
  not: `solo.pending` gives the job the controller is on and the jobs queued
  behind it.

  ```dart
  if (solo.pending case SoloPendingJob(:final job, :final queued)) {
    // `job` is the one the controller is on, `queued` the jobs behind it.
  }
  ```
- **`SoloUnansweredHandler` takes a `SoloController<Object>` instead of a
  `Solo<Object>`.**
- **`SoloPending` has a new subclass, `SoloPendingLanes`.** An exhaustive
  `switch` over `SoloPending` needs a case for it, in an app with no
  `SoloLanes` too.
- **`SoloJob` has a new member, `lane`.** A fake that implements `SoloJob` by
  hand implements it as well.
- **`SoloStream` is a mixin on `SoloController`, no longer a subtype of
  `Solo`.** A value of type `SoloStream` does not go where a `Solo` is
  expected.
- **Update `async_job_lints` and `solo_lints` with this release.** A
  `solo_lints` that does not know `SoloController` stops reporting
  `await_own_queue` on `close` of a controller with `SoloStream`; the patch
  releases of both plugins that come out with this one know it. The rules about
  lanes come in a minor release of `solo_lints`, which reaches an app once its
  constraint is raised to it.
- **`queue.jobs` is no longer a `List`.** It is still a live view in the order
  of the queue and prints the same, but it is only the `Iterable` its type
  says: `queue.jobs as List` throws.

### Added

- `SoloController<S>`, the base of `Solo` and `SoloLanes`: the state, the
  listeners, closing and the hooks.
- `SoloLanes<S>`, a controller with several queues of root jobs, its lanes,
  over one state, declared in its constructor with `lane(name)` and listed by
  `lanes`. See [Lanes](doc/lanes.md).
- `SoloLane<S>`, a lane, with the members of the queue of a `Solo`, and
  `SoloLaneId`, the identity of a lane with its `name`.
- `SoloJob.lane`, the lane a job runs in, `null` for a job of a `Solo`.
- `SoloPendingLanes`, what `pending` of a `SoloLanes` returns: the snapshot of
  each lane that holds it, a `SoloPendingLane` with the `lane` and its
  `pending`.
- A `Solo.debug` line for an `emit` of a job in a lane over a write that
  another lane made after the job last read the state. See
  [A read at the write](doc/lanes.md#a-read-at-the-write).

### Changed

- The frames `Solo._reevaluate`, `Solo._setState`, `Solo.externalSetState`,
  `Solo._pump` and `Solo._schedulePump` of a stack trace read
  `SoloController.…` now: the members moved to the base. A cancellation by the
  rules at a write keeps the order and the depth of its frames. A job the pump
  cancels at its start, as by `canStart`, has one frame more,
  `SoloController._step`, called from `SoloController._pump`: the pump takes
  the queue of one lane a step. The frames of a stack trace are not part of the
  public API.
- Queuing a job, removing one and starting the next no longer walk the queue,
  and tens of thousands of queued jobs take milliseconds where they took
  seconds. A policy that looks for a job of the same key, `droppable`,
  `keepLatest` or `restart`, asks only the jobs of that key, and an accumulator
  only its own groups. A key is looked up by its `hashCode` now, as the key of
  a `Map` is: two keys equal by `==` need the same hash code.
- Two texts read better where something went wrong. `pending` prints a job made
  without a key as `[no key]`, not `[null]`. `emit` called on a finished job by
  code that outlived its body says so and names the way out: await that code in
  the body, or take a stream with `ctx.each`.

### Documentation

- A new page, `doc/lanes.md`, shows two queues over one state, a write that
  keeps the work of another lane, a snapshot from the server merged into the
  state, an epoch that makes old work stale, rules by type on a record state,
  declaring lanes, and a table of cases.
- The README, `doc/vs-bloc.md`, `doc/mistakes.md`, `doc/state.md`,
  `doc/errors.md` and `doc/streams.md` say that the root jobs of a `Solo` run
  one at a time, and so do those of each lane of a `SoloLanes`; the jobs page
  sends the recipe of the likes to the same feed in one `SoloLanes`.
- `doc/state.md` writes `Logged` as a mixin on `SoloController`, which serves a
  `Solo` and a `SoloLanes` alike.
- `doc/diagnostics.md` names `SoloPendingLanes`, `job.lane` in the lines of an
  observer, and a `SoloLanes` that has no lane yet in `onCreate`; the snapshot
  of `Hangs` is the controller's `pending`, a `SoloPendingLanes` in a
  `SoloLanes`.
- The README lists [Lanes](doc/lanes.md) among its guides and a recipe for two
  kinds of work over one state that must not wait for each other. `doc/jobs.md`
  says that one root job of a queue runs at a time, and `doc/mistakes.md` names
  the cycle across lanes that hangs.
- The dartdoc of the listeners library says that an application listens through
  `SoloController.addListener`.
- The README counts the frames of a stack trace, with the text of error
  messages and of debug output, among what is not part of the public API.
- `doc/mistakes.md` shows two more mistakes: a stream listened to in a job
  instead of `ctx.each`, and a copy of the state read before the wait in a
  lane. The README offers the page to a coding agent, and a section of it,
  [Where another package fits better](README.md#where-another-package-fits-better),
  names the cases where `solo` is the wrong layer. `doc/lanes.md` says that
  lanes are for kinds of work rather than for each item of a list.
- `doc/riverpod.md` shows a price riverpod reads and a controller saves: the
  price is invalidated once the `done` of the save completes, not when the save
  is queued.

## 1.1.1

### Documentation

- The dartdoc of `SoloCancelReason` and `ReplacedCancelReason`, the row of
  `doc/reference.md` and the table of `doc/cancellation.md` name `SoloListener`
  of `flutter_solo`, which cancels a reaction a newer change replaces with
  `ReplacedCancelReason`. `doc/vs-bloc.md` sends `BlocListener` for a change
  the screen did not make to `SoloListener`.

## 1.1.0

### Added

- `Solo.addChangeListener` and `removeChangeListener`: a listener that gets
  every change as a pair, the previous state and the current one,
  synchronously, after the `addListener` listeners of the same change. A change
  written during the pass comes as the next pair.

### Documentation

- `doc/state.md` shows `addChangeListener` under "Observing state", next to
  `addListener`, and the README table sends a reader who needs every change
  with what it replaced there.
- The README asks for `solo_lints: ^0.2.0`, which brings the warnings
  `discarded_outcome` and `outcome_after_await` on the outcome of a job.
- The example program awaits `value` of `init()` and `dispose()` instead of
  dropping the outcome of `done`, so a failed open or close is thrown.
  `doc/mistakes.md` asks to read the outcome of `job.done`, not just
  `job.done`.
- `doc/jobs.md` says what an outcome does not say about the work of a job: a
  `Cancelled` job may have paid, and a job that has to know refuses
  cancellation. `doc/cancellation.md` says the same of a section that held the
  cancellation back.
- `doc/state.md` says what an emit outside the working type leaves behind: the
  handlers do not run, the state stays what the emit wrote, and the next call
  is refused. `ctx.uncancellable` and `ctx.pause` join the list of the calls
  that end such a job.

## 1.0.1

- `doc/reference.md` sends the reader for the table of the context to the
  reference page of `async_job`, where the table moved from its README.
- `pubspec.yaml` names the documentation site, and pub.dev links to it.
- The README and `doc/jobs.md` no longer say that an `enqueue` without type
  arguments works with the whole of `S` in its body: there `ctx.state` is
  `Object?`. The README also says that the working type holds from the start of
  the job to its end.
- A new page, `doc/riverpod.md`, shows a controller under a riverpod 3.5
  provider: the bridge between the two, a camera closed when the screen goes, a
  form sent once, and what the controller costs there.
- A new page, `doc/bloc.md`, puts a controller under a bloc: the bridges for
  its jobs and its states and what they cost, three requirements where the
  controller takes a workaround off the bloc, and the scenarios where the
  answer stays with bloc.

## 1.0.0

This package re-exports `async_job` whole, so the changes of the core are this
package's too: see
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Breaking changes

- **`ctx.wait` of `async_job`, deprecated in favour of `ctx.abandonable` in
  0.3.0, is removed.**
- **`Policy.replace` is renamed `Policy.keepLatest`.** The name says what stays
  in the queue: the latest of the queued jobs with that key. A removed job
  still ends `Cancelled(replaced)` with a `ReplacedCancelReason`, and
  `AccumulationPolicy.replace` keeps its name.
- **`HandlerCancelReason` of `async_job` is renamed `BodyCancelReason`, and its
  `name` is `body` instead of `handler`.**
- **`SoloContext.each` returns `SoloJob<void>`, as `SoloContext.child` does.**
  A class that implements `SoloContext` itself returns that type too.

### Added

- `Solo.debug` prints `drop` with the job and its `Cancelled` when the rules of
  its working type turn a queued job down at its start.

### Documentation

- The README says what each kind of change comes in from 1.0.0 on: a fix in a
  patch release, an addition in a minor one, a break in a major one, and that
  `solo` comes out with each minor release of `async_job`, whose engine
  protocol it builds on.
- The README names the analyzer plugin `solo_lints` in `Install`, and the page
  of common mistakes says that the plugin reports most of them.
- The diagnostics page says what its observer prints, and that an observer
  whose log leaves the device prints only what the application chose to send.
- The quick start of the README fits one screen: a controller, a load, and a
  refresh cancelled before its answer, with what the program prints;
  `example/bin/quick_start.dart` runs it. The controller with its key, policy,
  state handlers and expected errors, which the guides build on, opens the jobs
  page as [The profile controller](doc/jobs.md#the-profile-controller).
- The jobs page ends with
  [A tap that does not wait for a reload](doc/jobs.md#a-tap-that-does-not-wait-for-a-reload):
  the likes of a feed in a controller of their own, so that a like does not
  wait behind a reload of the feed.
- The README says that a new value of an enum or a new subclass of a sealed
  class comes in a major release, names the enums and sealed classes of the
  package, and says who `package:solo/listeners.dart` is for.
- The README says that a job is not a `Future`, and that a job the rules turn
  down at its start ends `Cancelled` with a `RulesCancelReason`, not `Failed`.
- The reference page lists `cancelAll` with `force` and `reason`, the fields of
  `SoloPending`, `SoloPhase` and `SoloUnansweredHandler`.
- The pages of cancellation, resources and errors give the whole route of an
  error nobody answers for: `onUnanswered`, then `Solo.unansweredHandler` or
  the zone. The errors page names `keepWhile` asked at the start among the
  start rules, and says where the error goes on in a Flutter app.
- The pages of jobs, streams, children, accumulation, camera and mistakes say
  what a reader of the examples needs: that `queue`, `lastJobWhere` and
  `current` are protected, that `ctx.each` returns a `SoloJob<void>`, what
  `_Op` is, why an accumulator lives in a `late final` field, which line of the
  camera cancels the job, and that a catch publishing a failure state gains
  nothing on a cancelled job.
- The cancellation page says that an `uncancellable` section holds a deadline
  as well, and that a job made with `cancellable: false` takes no `timeout`: a
  call that gives both throws `ArgumentError`.

## 0.6.0

### Breaking changes

- **Dart 3.10.0 is the lowest SDK the package supports, up from 3.6.0.**
- **`Solo.job`, `Solo.enqueue`, `Solo.collect` and `Solo.accumulate` take the
  named `isExpectedError`.** A subclass that overrides one of them must accept
  it.

### Added

- `isExpectedError` names the errors a job expects: `onError` hears them with
  `JobErrorAnswer.never`, and nobody is asked to answer for them, while a bug
  still goes to the answerers and the zone. See
  [Naming the expected errors](doc/errors.md#naming-the-expected-errors).

## 0.5.0

### Breaking changes

- **`Solo.onError` and `SoloObserver.onError` take
  `{required JobErrorAnswer answer}`, as `JobObserver.onError` of the core
  does.** See [Reporting an error](doc/errors.md#reporting-an-error).
- **`SoloContext` gains `child`, the `ctx.child` of the core: it makes a job of
  the same controller with the working type and `keepWhile` of the job that
  made it.** Code that holds only a `JobContext` makes with it a child the
  controller accepts, where a `Job.deferred` is refused. A class that
  implements `SoloContext` itself adds it. See
  [Children and chains](doc/children.md) and
  [the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Documentation

- [A delayed start](doc/jobs.md#a-delayed-start) shows how to start a job later
  without holding the queue, with a wait that `cancelAll` and `close` take
  back.
- [A notice the screen accepts](doc/state.md#a-notice-the-screen-accepts) shows
  news that waits on the screen until the user closes it, without holding the
  work of the controller.

## 0.4.0

This package re-exports `async_job` whole, so the changes of the core are this
package's too: see
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Documentation

- When a group is ready, which group an event joins, and how a group's job
  starts, is cancelled, fails and ends on `close()` left
  [Event accumulation](doc/accumulation.md) for
  [Accumulation rules](doc/accumulation-rules.md).

## 0.3.0

This package re-exports `async_job` whole, so the changes of the core are this
package's too: see
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Breaking changes

What to write instead, with the `0.2.0` name on the left; each has its entry
below.

| `0.2.0` | `0.3.0` |
|---|---|
| `SoloBase<S>` | `Solo<S>` |
| `Solo<S>`, the class with `stream` | `Solo<S> with SoloStream` |
| `controller.state` | `controller.currentState` |
| `onError:` of `run` and `job` | `ifFailed:` |
| `onCancel:` of `run` and `job` | `ifCancelled:` |
| `run(body)` | `enqueue(body)` |
| `add(job)` | `enqueueJob(job)` |
| `Job<T>` of a helper handed to `ctx.run` | `SoloJob<T>` |
| `onChange(previous, current)` | `onChange(transition)` |
| `SoloObserver.onChange(solo, previous, current)` | `SoloObserver.onChange(solo, transition)` |
| `SoloQueue.lastWhere` | `Solo.lastJobWhere` |
| `Job.ignore()` | `Job.ignoreFailure()` |
| `JobBase.debug` | `Job.debug` |

- **`Solo.onError` is a notice, and the new `Solo.onUnanswered` answers for an
  error nobody else has: one no outcome carries, and a `Failed` nobody
  observes.** To keep such an error out of the zone, set
  `Solo.unansweredHandler`, a `SoloUnansweredHandler`, or override
  `onUnanswered`: setting `Solo.observer`, or overriding `onError` without
  calling `super`, no longer does it. A `Failed` nobody observes goes to the
  handler or to the overridden `onUnanswered`, a microtask after the job ends,
  and reaches the zone, as in `0.2.0`, only when neither is set. So does the
  failure of a `canStart` that threw. See
  [Answering for an error](doc/errors.md#answering-for-an-error).
- **`Job.ignore()` is renamed to `Job.ignoreFailure()`** in `async_job`.
- **`JobBase.debug` is `Job.debug`** in `async_job`, which no longer exports
  `JobBase` from its main library.
- **A job is continued once, by one `then` or by handles of `shared()`,** in
  `async_job`: a second `then` on a job of `enqueue` throws a `StateError`. A
  job `Policy.droppable` may hand to another caller, and the job of an
  accumulator group, refuse a plain `then` from the first call: every caller
  continues it through a handle of `shared()`. See
  [Queue and policies](doc/jobs.md#queue-and-policies) and
  [Start, cancellation and errors](doc/accumulation-rules.md#start-cancellation-and-errors).
- **The state handlers of `enqueue` and `job` are renamed: `onError` to
  `ifFailed`, `onCancel` to `ifCancelled`.**
- **`SoloBase` is renamed to `Solo`, and the former `Solo` — the class that
  carried the broadcast stream — becomes the mixin `SoloStream`.** A controller
  whose `.stream` is read adds `with SoloStream`. See
  [Observing state](doc/state.md#observing-state).
- **`Solo.run` is renamed to `enqueue`, and `Solo.add` to `enqueueJob`.** `run`
  of the controller put a job at the tail of the queue, while `ctx.run` starts
  a child at once, past the queue; `add` shared its name with the `add` of an
  accumulator, which takes an event. See
  [Creating and scheduling jobs](doc/jobs.md#creating-and-scheduling-jobs).
- **`job`, `enqueueJob`, `enqueue`, `collect` and `accumulate` are
  `@protected`.** Give the controller a method for each operation called from
  outside. See
  [Creating and scheduling jobs](doc/jobs.md#creating-and-scheduling-jobs).
- **`SoloStream.publish` is `@protected`.**
- **The hooks `onStart`, `onFinish`, `onError`, `onUnanswered`, `onLog`,
  `onChange` and `onClose` are `@protected`.**
- **`SoloJob` is a `ChildJob`, the type `ctx.run` and `ctx.runAll` of
  `async_job` take now.** A job of `job(...)` held as a `Job` no longer
  compiles there: type the helper that makes it `SoloJob`, as
  `SoloJob<void> _recordPath(String path) => job(...)`. A continuation of
  `then`, which `ctx.run` refused with an `ArgumentError`, no longer compiles
  there either. See
  [Chaining completed work](doc/children.md#chaining-completed-work).
- **The controller's synchronous read is `currentState`, not `state`.** A body
  reads `ctx.state`. See
  [Why `currentState` and not `state`](README.md#why-currentstate-and-not-state).
- **The state of a closed controller is final.** Once the engine has finished
  closing, `externalSetState` throws a `StateError`: the new `Solo.isFinished`
  is the guard, and the new hook `Solo.onClose` is the last place a write goes
  through. See [externalSetState](doc/state.md#externalsetstate).
- **`Solo.close` takes a `SoloCloseMode`.** The default,
  `SoloCloseMode.cancel`, is what `close` always did; `SoloCloseMode.drain`
  runs what is already queued instead of dropping it. See
  [Three ways to stop](doc/cancellation.md#three-ways-to-stop).
- **The change hooks take a `SoloTransition<S>` instead of a pair of states:**
  `Solo.onChange(transition)` and `SoloObserver.onChange(solo, transition)`.
- **A subclass with a member named like a new member of `Solo` stops compiling,
  or overrides it.** The new instance members are `currentState`, `isFinished`,
  `isDraining`, `pending`, `enqueue`, `enqueueJob`, `onClose`, `onUnanswered`,
  `addListener`, `removeListener`, `hasListeners` and `onListenerError`.
- **A class that implements `SoloContext` itself adds `abandonable`,
  `heldCancellation`, `pause`, `runAll` and `start`,** the new members of
  `JobContext` in `async_job`, its `run` takes `dispose` and `discard`, and its
  `each` takes `key` and `describe`.
- **`Policy.droppable` refuses a key held by a job of another result type with
  an `ArgumentError`, and refuses before it takes the new job.** See
  [A key for each request](doc/jobs.md#a-key-for-each-request).
- **A job dropped by `Policy.droppable` ends with the new
  `DuplicateCancelReason`, not a `ManualCancelReason`.**
- **A job that `Policy.replace` or `Policy.restart` puts a newer one in place
  of ends with the new `ReplacedCancelReason`, not a `ManualCancelReason`.**
- **`collect` and `accumulate` default to `AccumulationPolicy.join`, not
  `adjacent`.** A job of another kind queued between two events is no longer a
  boundary; name `adjacent` where it has to be one. See
  [Commands where only the last one counts](doc/accumulation.md#commands-where-only-the-last-one-counts).
- **`AccumulationPolicy.replace` moves the waiting group's job to the tail
  instead of building a new job and cancelling the old one.** Every event of
  one group now shares its handle and outcome under every policy.
- **`SoloQueue.lastWhere` is gone.** `Solo.lastJobWhere` finds the same job and
  looks at the running one as well.
- **`cancelAll` and `SoloQueue.remove`, `removeWhere` and `clear` take a
  `reason`.**
- **`SoloQueue.jobs` and `Solo.current` hand out `SoloJob<Object?>`, and the
  predicates of `SoloQueue.removeWhere` and `Solo.lastJobWhere` take one.** A
  predicate written for `Job<Object?>` compiles as it did; an override of
  `current` or `lastJobWhere` and a class that implements `SoloQueue` take the
  new types.
- **`job`, `enqueue`, `collect` and `accumulate` take `timeout`.** An override
  passes it on to `super`, or `enqueue(timeout: ...)` loses its deadline
  without a word.
- **`collect` and `accumulate` take `ifFailed` and `ifCancelled`.** An override
  passes them on to `super`, or the groups of its accumulators lose their state
  handlers without a word.

### Deprecated

- `ctx.wait` in `async_job` is deprecated in favour of `ctx.abandonable` and
  goes away in the next release.

### Changes you will see on upgrade

Errors that `0.2.0` lost, or kept to the hooks, now reach
`Solo.unansweredHandler`, or, with no handler set, the zone the job was created
in. In a test that zone is the test's, and the test fails:

- an error no outcome carries, in an application that sets `Solo.observer` or
  overrides `onError` without calling `super`;
- the failure of the body of a job that ends `Cancelled`: an operation that
  stops at a token the job cancels through `ctx.onCancel` throws one on every
  cancellation. `Job.isCancellationError` names the errors a cancellation
  causes, once, in `main`, and they reach `onError` and go no further;
  `job.ignoreFailure()` silences the failure of that job alone;
- the late failure of an action the body walked away from through `.timeout` or
  `Future.any`, arriving once the job is over;
- the failure of a source's own cleanup when `ctx.each` lets go of a stream.

A job that gives up through `ctx.check()` inside a call `ctx.abandonable` has
let go of no longer reaches `onError` as a failure.

`onError` of the controller and of the observer hears each failure and each
`Cancelled` inside a `ParallelWaitError` in a call of its own, where `0.2.0`
handed it the whole error once. A `Failed` with such an error that nobody
observes reaches `Solo.unansweredHandler`, or the zone, failure by failure and
without its cancellations, where `0.2.0` passed the zone the whole error. See
[Answering for an error](doc/errors.md#answering-for-an-error).

A dropped duplicate prints `Cancelled(duplicate)`, a job replaced under
`Policy.replace` or `Policy.restart` prints `Cancelled(replaced)`, and several
error messages are reworded.

The stack trace of a job its rules cancelled is taken where the rules noticed.

`ctx.each` asks the rules of the job before it starts the child, as `ctx.state`
does. After the job's own `emit` of a state they refuse, it ends the job
`Cancelled` by the rules, and `ifCancelled` does not run, as at any checkpoint
of the rules. `0.2.0` handed back a child the same rules had refused to start:
the stream was never listened to, a job that did not read the child ended
`Done`, and one that read its `.value` ended cancelled by the child, with
`ifCancelled` run. See
[Processing a stream](doc/streams.md#processing-a-stream).

The body of a queued job runs in the zone the job was created in, with its
deadline and its `onStart` hooks, where `0.2.0` ran them in the zone of
whatever woke the queue, often another call's: a body awaiting a future of its
own zone waited for good when the future failed while the body ran under a
different `runZonedGuarded`. See
[Creating and scheduling jobs](doc/jobs.md#creating-and-scheduling-jobs).

`keepWhile` may not set the state: a write while it answers throws a
`StateError`, and the rule throws with it, as any rule that throws. `0.2.0` let
the write through and asked the rule again about the new state, and a rule that
wrote every time it was asked ran out of stack. `canStart` may still write: it
is asked once.

An `ifFailed` or `ifCancelled` handler that hands back the state it was given,
or a `const` the state already holds, publishes nothing and leaves in place a
write it made itself, where `0.2.0` published that state again as a change.

The lines of `Solo.debug` about a job being queued begin with `enqueue`, not
`add`.

### Added

- **`ctx.start` of `async_job` starts a child the body does not wait for.** The
  rules of the controller decide as they do for `ctx.run`: a child they turn
  away ends `Cancelled(rules)`, and `start` returns as usual; a `canStart` that
  throws throws from `start`. A failure of the child goes to `onUnanswered`.
- **`timeout` gives a job of the controller a deadline of its own.** `job`,
  `enqueue`, `collect` and `accumulate` take it; when it runs out, the job ends
  `Cancelled(timeout)` with the new `TimeoutCancelReason` of `async_job`. See
  [A deadline of a job](doc/cancellation.md#a-deadline-of-a-job).
- **`collect` and `accumulate` take `ifFailed` and `ifCancelled`, the state
  handlers of `job`.** A group that wrote a state of its own while it ran takes
  it back through them when it fails or is cancelled; it calls one of them at
  most once, however many events it holds. See
  [Start, cancellation and errors](doc/accumulation-rules.md#start-cancellation-and-errors).
- **`Job.isCancellationError` of `async_job` names the errors a cancellation
  causes.** A failure of a cancelled job that it names reaches `onError` and
  goes no further: neither `onUnanswered` nor `Solo.unansweredHandler` hears
  it. See [The token](doc/cancellation.md#the-token).
- **`Job.whenFinished` of `async_job` hears the end of a job without observing
  its outcome.** A listener gets the outcome, and a failure nobody observes is
  still answered for. See [Jobs and results](doc/jobs.md#jobs-and-results).
- **`ctx.each` of a controller takes the `key` and `describe` of `async_job`**
  to name its child. The `key` is a name only: queue policies govern root jobs,
  and the child is not one.
- **`SoloObserver.all` makes one observer of several** for `Solo.observer`. See
  [A cancellation that never lands](doc/diagnostics.md#a-cancellation-that-never-lands).
- `Solo` carries its own listeners: `addListener` and `removeListener`, and the
  protected `hasListeners` and `onListenerError` beside them. See
  [Observing state](doc/state.md#observing-state).
- `Solo.pending`: what is holding the controller, for a `close` that has not
  come back, or `null` when nothing does. It is a `SoloPending`, one of three:
  a `SoloPendingJob` with its `SoloPhase`, a `SoloPendingQueue` or a
  `SoloPendingStream`. See
  [What is holding the controller](doc/diagnostics.md#what-is-holding-the-controller).
- `AccumulationTiming.throttle` takes `startAtOnce`. With `startAtOnce: false`
  the interval is counted before the first group as well.
- `AccumulationTiming` has `==`, `hashCode` and a `toString` that prints the
  kind, the duration and `startAtOnce` in the shape of the constructor.
- `package:solo/listeners.dart`: `Listeners`, the list of listeners a notifier
  walks, for a package that builds a delivery of its own on top of `solo`.
- `Solo.debug` names the running job on the line of a job queued while it runs:
  `while Job(outer) is running: it starts after Job(outer) ends`; the line of a
  duplicate that `Policy.droppable` hands back says so too, and a duplicate of
  the running job ends
  `which is running: if awaited from inside Job(x), it waits for itself`.

### Fixed

- A state `canStart` writes while it answers is held to `W` and `keepWhile`:
  the job started under it even when it no longer matched them.
- `Policy.replace` and `Policy.restart` queue the new job before they cancel
  the jobs it replaces. A job of the same key that `onFinish` or
  `whenCancelled` queued as a replaced job ended came in ahead of the new job,
  and both ran: the last request lost to the one before it.
- A child that its own `canStart` cancels while it answers yes reaches its
  parent as its cancellation, as a refusal does: the parent ended `Failed` with
  a `StateError` that the child had already finished.
- A child that a start rule of its own runs again is refused with a
  `StateError`: the parent stopped waiting for the child, whose body went on
  running, and the child's `onDispose` never ran.
- `Policy.droppable` and `Solo.lastJobWhere` no longer hand back a job that is
  not going to do the work: `cancelAll()` and a fresh request a line later
  answered the second call with the handle the first had just cancelled.
- `cancelAll` and the removals of `SoloQueue` reach the job the engine is about
  to start: called from that job's start rules, they missed the job, which
  started anyway.
- `Policy.droppable`, `replace` and `restart` reach the job the engine is about
  to start: called from that job's start rules with its key, they missed it,
  and two jobs of one key ran one after the other.
- A `publish` that throws no longer holds back the changes queued behind it,
  and the rules of the running jobs are asked all the same: a job the new state
  rejects is cancelled.
- A predicate of `SoloQueue.removeWhere` or `Solo.lastJobWhere` that removes a
  job no longer walks into a `ConcurrentModificationError`.
- A finished job lets go of its body, of its state handlers and of the job that
  ran it: one kept handle held the whole tree of finished jobs it came out of.
- A job one controller's `ctx.unattended` work starts on another controller
  starts in the zone the work was started from: a bare `unawaited` error in its
  body reached the `onError` of the controller whose job started the work.
- A `Cancelled` a hook of the controller or of the observer throws no longer
  reaches the zone.

### Documentation

- The README is a starting page, and the reference moved to `doc/`, one page
  per subject: [Jobs and the queue](doc/jobs.md), [State](doc/state.md),
  [Cancellation](doc/cancellation.md),
  [Resources and cleanup](doc/resources.md),
  [Children and chains](doc/children.md), [Streams](doc/streams.md),
  [Diagnostics](doc/diagnostics.md), [Errors](doc/errors.md),
  [Testing](doc/testing.md) and [Camera example](doc/camera.md). The Flutter
  section went to `flutter_solo`.
- Two pages to look things up: [Reference](doc/reference.md), every member of
  `Solo`, its context, jobs, queue and accumulators and every parameter of
  `enqueue`, `job`, `collect` and `accumulate` with the section that explains
  it, and [Common mistakes](doc/mistakes.md), seven mistakes and the right way
  for each.
- One recommendation of `0.2.0` is replaced: a source of external states is
  stopped in `onClose`, not before `close`, and a callback that can still
  arrive after that guards its write with `isFinished`.
- The camera example no longer sticks in `Preparing` when an opening is
  cancelled half way.
- The camera example no longer publishes `Ready` over a failure the hardware
  reports while the camera opens.
- Each scenario of [solo and bloc, side by side](doc/vs-bloc.md) ends with a
  line of what solo gives.

## 0.2.0

The first published release. 0.1.0 never left the tree, so nothing below is a
migration anybody has to make; what changed since it is at the end, for a tree
that followed the package before it went out.

- Add `onError` and `onCancel` state handlers to `run` and `job`. They apply
  state after children and cleanup, before the next queued job, while
  preserving the failed or cancelled outcome. Incompatible external state
  changes suppress correction, including during cleanup and for descendants.
  The quick start now uses sealed loading/result/error states.

- Add `AccumulationTiming.debounce` and `.throttle` to `collect` and
  `accumulate`. Debounce seals a group after a pause between events; throttle
  spaces actual group starts. Waiting groups let ready jobs pass, while
  handlers, children and cleanup remain sequential. `collect` retains every
  event; `accumulate` retains the `merge` result. Closing cancels timing timers
  and queued groups without a final batch.

- **Breaking:** `ctx.run(child)` returns the child's result as `Future<T>`.
  Replace `await ctx.run(child).value` with `await ctx.run(child)`; keep the
  original child handle to cancel it or inspect its outcome. After success,
  `run` checks the parent's cancellation and state rules before returning.
  Concurrent starts must handle or explicitly ignore the returned future.
  Controller `run` and `ctx.each` still return job handles immediately.

- Add `collect` and `accumulate` factories returning `SoloAccumulator`: gather
  events in a list or merge them into one value before execution.
  `AccumulationPolicy` selects adjacent grouping, replacement at the queue's
  tail with data transfer, or joining an existing queued group. Groups use
  ordinary `SoloJob` lifecycle, state rules and cancellation.
- Re-export `Job.then` and `ChainCancelReason` from the core. Continuations
  support cancellation chains and have their own `JobContext`; they do not
  inherit controller state, rules, observers or a queue slot.

- `SoloBase<S>` engine: one root job at a time, exclusive state ownership.
- `Solo<S>` with a broadcast `stream`, delivered on the next microtask.
- Jobs as `async` bodies with a working type `W`, `canStart` and `keepWhile`
  rules, `cancellable: false`.
- Keep a replacement cancelled by a synchronous listener out of the queue, so
  it cannot absorb a later `droppable` job.
- Requires `async_job: ^0.2.0`: `job.whenCancelled(callback)` registers a
  synchronous listener receiving `Cancelled` and returns an unregister
  function.
- `Job<T>` handle: `done`, `value`, `outcome`, `whenCancelled`, `cancel`,
  `ignore`.
- `Outcome<T>`: `Done`, `Failed`, `Cancelled` with `CancelReason`.
- A `Failed` outcome nobody observed goes to the zone that created the job, the
  way Dart reports an unhandled `Future` error. Reading `done` or `value`, or
  calling `ignore`, counts as observing it; `Cancelled` never reaches the zone.
- `JobContext` of the kernel: `check`, `wait`, `join`, `uncancellable`,
  `unattended`, `onCancel`, `run`, `each`, `log`.
- `SoloContext<S, W>` on top of it, where the state lives: `state`, `stateAs`,
  `emit`.
- A body does not `await` on its own: every call goes through the context, and
  the member it picks says what a cancellation does to that call. `wait` ends
  the waiting and lets the action run on; `join` waits for all of the action
  and gives up afterwards, so a device call is never left mid-flight;
  `uncancellable` holds the cancellation for the length of the call and gives
  up once the step is over; `unattended` does not wait at all and hands the
  work to the engine, which hears it fail even after the job is over.
- `ctx.unattended(action)` for work a body starts and does not wait for. It
  runs in an error zone of its own, and whatever it leaves uncaught — now, or
  long after the job is over — reaches `onError` instead of the process.
- **Behaviour change.** With no `SoloBase.observer` and no override of
  `SoloBase.onError`, an error with nowhere else to go no longer stops in the
  empty hook: it goes to the zone the job was created in, the way the core
  reports one when a job has no observer. That covers a disposer, an `onCancel`
  callback, a late failure of an abandoned call or of unattended work, and a
  `canStart` or `keepWhile` that threw instead of answering while the job runs.
  A `Cancelled` is the one exception and never goes there. Install an observer,
  or override the hook, and the route is yours again; call `super.onError(...)`
  from the override to keep it. A rule that throws *before* the job starts is
  not on this route at all: it becomes a `Failed` outcome and reaches the zone
  as any unobserved failure does, whatever the observer.
- A cleanup stack instead of a `finally` in the body: `ctx.onDispose` releases
  whatever the outcome, `ctx.onDiscard` only when the job does not end `Done`,
  and `wait` and `join` take the same two as `dispose` and `discard` for the
  value they hand over — a connection or a file an abandoned action opened is
  still closed. The engine unwinds the stack after the children and before the
  outcome, and `close` waits for it; `ctx.disown(value)` takes a registration
  back when the body hands the value over itself.
- `JobContext.uncancellable` is `wait`'s counterpart: it runs a step that
  cannot be taken back — a payment on its way to the server — with the
  cancellation held until the step is over, and `close` waits for it.
- **Breaking:** `ctx.each(stream, (child, event) { ... })` returns a child
  `Job<void>` immediately. Await `.value` for a throwing result, inspect
  `.done`, or cancel the subscription separately through `.cancel()`. The
  callback receives a `SoloContext<S, W>` retaining the parent's working type
  and `keepWhile`, without inheriting `canStart`. The parent waits for this
  child even without an explicit await, and observers see the child. Parent
  cancellation cascades to it.
- Cancelling `each` removes the subscription immediately, then waits for the
  running callback before child completion and cleanup. Use child context
  checkpoints to respond to cancellation; a plain `await` can delay
  cancellation and `close()`. Source cleanup from subscription cancellation is
  still not awaited. `each` is now a context method and follows `run`'s
  restrictions on when and where children can start.
- `JobContext.onCancel` hands a cancellation to something that can really
  stop — a device's cancel token, an HTTP abort. `wait` ends the waiting, not
  the work.
- Child jobs via `ctx.run`; a parent finishes after its children.
- `SoloQueue` with `remove`, `removeWhere`, `clear`, `lastWhere`; policies
  `sequential`, `droppable`, `replace`, `restart`.
- `externalSetState` for hardware listeners; every change re-evaluates the
  rules of running jobs.
- `SoloObserver` and instance hooks; `SoloBase.debug` engine tracing.
- A hook that throws changes nothing: the engine hands its error to the current
  zone and carries on, and the hook next to it is still called.

### Since 0.1.0

- The job kernel now lives in `package:async_job` and is re-exported whole:
  `package:solo/solo.dart` stays the only import. Code using the old reason API
  must migrate to the reason classes. The job's lifecycle, context, outcomes
  and observer moved to the kernel; the state, queue and rules stay in `solo`.
- `CancelReason` is an extensible class hierarchy: `ManualCancelReason`,
  `ParentCancelReason` and `HandlerCancelReason` from the core, plus
  `RulesCancelReason` and `ClosedCancelReason` from `solo`. Inspect types;
  `name` is only a log label, with no equality by name. Custom subclasses can
  carry arbitrary data through `job.cancel(reason: reason)`. Parent and child
  propagation retain the original cancellation in `cause`.
- `Cancelled.by({reason, started, description, stackTrace})` is public: an
  engine of a domain builds cancellations with a reason of its own.
- `JobContext<S, W>` is renamed to `SoloContext<S, W>`, and the name
  `JobContext` now belongs to the interface of the kernel: cancellation, the
  waiting family and children, without the state. `SoloContext` implements it
  and adds `state`, `stateAs` and `emit`. Job bodies do not write the name, so
  code written against the README keeps compiling.
- The job and its context are split along the seam the kernel will be taken out
  at: `JobBase<T>` and `JobContextBase` carry the lifecycle, the waiting
  family, the children and the outcome, and the solo subclasses add the state,
  the rules and the queue. Nothing moves in the public API of a controller.
- The list of children a job waits for now shrinks as they finish: a long-lived
  job starting children in a loop no longer grows one entry per child. The
  description of a parent's own outcome is unchanged — the link from an outcome
  to the child that carried it lives in an `Expando`, so a child without a key
  still shows in it.
- A value a body returned after its cancellation had already arrived is
  released rather than dropped: the body registers it on the cleanup stack, the
  outcome stays the cancellation, and `close` waits for the release.
- A job says who may adopt it: `ctx.run(child)` refuses a job of another
  controller with `ArgumentError` and a job still waiting in the queue with
  `StateError`, and a job of `solo` is refused by a context of the bare kernel.
  A child without an observer of its own inherits the parent's.
- `JobBase.debug` traces the life of a job, `SoloBase.debug` the queue, the
  state and the closing. Set both to follow both.
- `JobObserver` is the observer of a single job: `onStart`, `onFinish`,
  `onError` and `onLog`, without the controller in the signatures. A controller
  feeds its own `SoloObserver` and its instance hooks from it, so nothing
  changes for a user of `solo`.
- `isQueued` moves from `Job<T>` to the new `SoloJob<T>`, returned by `job`,
  `add` and `run`. The queue is the controller's, not the job's. `JobStatus` is
  public and has three values: a queued job is `created` until it starts, and
  `isQueued` is computed from the queue itself — inside `canStart` a job taken
  from the queue is no longer queued.

## 0.1.0

Never published.
