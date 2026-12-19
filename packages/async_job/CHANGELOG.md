## Unreleased

### Documentation

- The README asks for `async_job_lints: ^0.3.0` and turns on its three lints by
  name, `async_on_cancel` among them: a callback of `onCancel` that returns a
  future.

## 1.1.3

### Fixed

- A job an engine ends by hand with `finish` while its body still runs stays as
  it ended when the body then throws a cancellation, a child's included. The
  core took that for the body cancelling itself: the job answered `isCancelled`
  with `true` beside an outcome of `Done`, and the children it had not waited
  for were cancelled with a cause their parent never had. Now that cancellation
  turns around on the finished job, as a `cancel()` from outside and a failure
  of the body there do: nothing is marked, and the children go on. Nor does a
  branch of `runAll` such a body ends inside `finish` — an engine's `finished`
  hook that hands it a late error on the spot — fail its group any more: the
  group stopped the siblings and failed with nothing to throw, though the
  branch had ended `Done`.
- A child cancelled before its parent runs it is taken as cancelled. `ctx.run`
  of such a job hands back its cancellation, and a parent that lets it out ends
  `Cancelled` by its child, as when the cancellation comes a moment after the
  start; `ctx.start` leaves it as it is, and `ctx.runAll` takes it for a branch
  cancelled at its start. Before, each threw a `StateError` that said the job
  had run already, and the parent ended `Failed`: which outcome it got depended
  on which came first.
- An action `ctx.abandonable` stopped waiting for no longer reports a failure
  when it goes on through the context after the cancellation: a `ctx.join`, a
  `ctx.pause` or a child it starts once the body has ended throws the same
  `StateError`, and the action stops there, but the error reaches neither
  `onError` nor the zone, alone or with others in one `.wait`, as the job's own
  cancellation does not. Before, each cancellation of a helper with a retry
  under `ctx.abandonable` sent that error to the zone, and a plain Dart program
  ended with it. Work of `ctx.unattended` is taken the same way. A cleanup that
  waits through the context, a registration on a finished job and a job that
  ended otherwise still report it.
- A `Job.debug` callback that calls into a job on a line of its end finds the
  job over. On the line of a cancellation before start, a `start()` no longer
  runs the body of a job that ends as never started. On the line of the
  cleanups a job finished by hand left pending, a `cancel()` no longer leaves
  the job cancelled and `Done` at once, and the same failure handed in again is
  not told twice. `heldCancellation` reads `null` on these lines. A
  continuation still waiting for its source is the exception: on its line it is
  cancelled and ends with its source. On the line of a deadline dropped as the
  body ends, the deadline is gone: a section the callback lets go of there no
  longer lands it and turns the value of the job into `Cancelled(timeout)`.

### Documentation

- The README says where the package compiles: the Dart VM, JavaScript and Wasm;
  that its tests run on the VM; and that on the web an order the guides do not
  promise can differ by a microtask.
- [Children](doc/children.md) says that a tree whose stack runs out while it is
  built ends on the VM, that compiled to JavaScript it can hang instead, and
  that compiled to Wasm a stack that runs out is not a Dart error, so no
  `catch` sees it and `done` of the root may never complete.
- The README, the dartdoc of `Job.debug` and the error rules page say that
  whatever a debug callback calls into a job leaves the core consistent, and
  that the order and the outcome of such a call are not part of the version
  promise.

## 1.1.2

### Fixed

- A job an engine ends by hand with `finish` from inside the cascade of a
  cancellation it accepted no longer leaves a `JobContext.abandonable` call
  waiting for its action. `finish` drops the `onCancel` callbacks before the
  pass of that cancellation reaches them, and the call waited until its action
  returned a value, or for ever if it never did, though it promises to end the
  wait when the cancellation arrives. It now ends there with that `Cancelled`,
  and a value that comes later goes to `dispose` or `discard`. An error the
  action throws on a cancelled job before the call hears the cancellation, from
  an `onFinish` of such a `finish` or after a raw callback of
  `addCancelCallback` threw, no longer reaches the caller either: the call ends
  with the cancellation, and the error goes to `onError` as a late one.

## 1.1.1

### Fixed

- `JobContext.join` with `onCancel` lets go of the callback once. A value the
  action returned at once had it let go of twice, and an engine whose override
  of `addCancelCallback` hands out a remover that takes no second call failed a
  call that had succeeded and lost the value without its `dispose`.

## 1.1.0

### Added

- `onCancel` of `JobContext.join`: a callback that hears a cancellation the job
  accepts until the action has handed `join` its value, and only then, in the
  place of `ctx.onCancel` around one call. It is let go of as the action ends,
  whatever its end: a value the action returns at once lets it go there, a
  future once `join` has its value. A cancellation the checkpoint of `join`
  takes before the action never reaches it. The error the stopped call throws
  is thrown as before, and a `Job.isCancellationError` filter can name it. A
  class that implements `JobContext` by hand must add the parameter to compile;
  one that extends `JobContextBase` and leaves `join` alone inherits it.

### Engine protocol

- `onCancel` of `JobContext.join`, for an engine that overrides `join`: the
  override must take the parameter to compile, and hand it on to the `join` it
  delegates to.
- `JobBase.holdsOwnTimeout`, for an engine: whether the cancellation a section
  holds is the request of the job's own deadline. A domain asks it to tell its
  deadline from a request with a `TimeoutCancelReason` given by hand, which the
  type of the reason cannot. It turns false once the deadline is lifted and a
  request that arrived behind it takes its place.
- `JobContextBase.childRefusal`, for an engine: the cancellation a child
  started now is turned away with. It answers the cancellation the job has
  accepted, and an override may answer one its domain knows the job is about to
  accept: `run`, `start`, `runAll` and every branch of a group turn the child
  away with it at once, as they do once the job has accepted it. While the
  answer stays the same it is the same instance. It is asked again once the
  rule of the domain lets the child in, and a group turns all its branches away
  with the refusal it got first, whatever the code of a branch turned away does
  to the answer or to its handle. In a domain that also overrides
  `pendingCancel`, a group whose rule refused a branch with the cancellation
  `pendingCancel` confirms starts the handles after it as the groups of such a
  domain did, and asks the member for each of them. A body that throws out a
  refusal it was given ends the job with that very instance, whatever the
  answer is by then, unless the job has accepted another cancellation in the
  meantime, which stands: the core asks the member neither when the body ends
  nor once a branch of a group is refused. An override that answers for a
  cascade coming from above answers a cancellation that is not the one the job
  ends with, nor its cause. An override that throws ends the child it was asked
  for. A domain that overrides `pendingCancel` and not this member starts its
  children and goes on past such a cancellation in a group as before: the
  default reads the cancellation off the job. A group stops a branch it starts
  that way and waits for it, as for any other, before it throws: its error then
  comes through its future and not out of the call, as it did, even when the
  domain ended every such branch in its start.

### Fixed

- A child that a rule of the domain, or an override of `childRefusal`, lets in
  after ending the body of the parent, or the parent, while it answered is
  refused with the `StateError` a start at that point gets, and ends with it.
  Such a rule completes what the body awaits with a `Completer.sync`. The child
  used to start past the end of the body, and a parent with no other child
  running had already finished without waiting for it.
- A group reads whether a branch runs or is over from the status the core
  keeps, not from the `isRunning` and `isFinished` an engine may override, and
  an error of `pendingCancel` while a group tells a refusal goes to the job as
  an error of the engine: the group still stops its other branches and fails
  with the error of the rule. Such a getter that threw used to throw the group
  out before it stopped them.

## 1.0.6

### Fixed

- A call of `ctx.abandonable` the body walked away from hands whoever holds its
  future the job's cancellation, not the value, when the value comes after a
  cancellation the call never heard: an engine ended the job by hand while the
  cancellation went down to its children, or a raw cancel callback registered
  before the call threw.
- The release of such a value keeps a job still running from ending until the
  release is over, whether the body waits for the call or walked away from it.

### Documentation

- [Building on the core](doc/extending.md) says that a job already unwinding
  its cleanup stack when an engine calls `finish` goes on with the unwinding,
  and that a branch of `ctx.runAll` finished by hand between its two passes
  runs neither.
- [Cleanup rules](doc/cleanup-rules.md) says that once the job has ended,
  whoever holds the future of a call the body walked away from gets the value
  already released.

## 1.0.5

### Fixed

- A call of `ctx.abandonable` whose job an engine ends by hand while the job's
  cancellation goes down to its children throws that cancellation when its
  value comes, not a `StateError`; a body that let it through reported an error
  to `onError` and the zone.

## 1.0.4

### Documentation

- The README asks for `async_job_lints: ^0.2.1` in place of `^0.1.1`, which let
  in neither 0.2.0 nor 0.2.1.
- The dartdoc of `Job.key` adds that `solo` looks keys up by `hashCode` too.
- The README says that `Solo` of `solo` runs one root job at a time and
  `SoloLanes` one at a time in each of its lanes, in place of exclusive access
  to state.
- [Time](doc/time.md) shows how to wait whole for a call that may not come
  back: `ctx.join` around `Future.timeout`, whose `TimeoutException` the body
  turns into what a call without an answer means.

## 1.0.3

### Documentation

- [Why a job](doc/why.md) reads the outcome of its fuller example right after
  the job is made, before anything waits, and [Chains](doc/chains.md) does the
  same in three answers: a failure during the wait comes back in the outcome
  instead of going to the zone first. The table of [Outcomes](doc/outcomes.md)
  adds awaiting `done` and dropping the outcome, where nobody answers for the
  failure.
- [Outcomes](doc/outcomes.md) says that an outcome is the job's, not that of
  the work it waited for: an action `ctx.join` waited out has ended, whether it
  went through or failed, and the job ends `Cancelled` all the same.

## 1.0.2

### Documentation

- The README says that a plain `await` in a body is no checkpoint and that
  `await job.value` throws the error of the body or `Cancelled`. Its `Install`
  shows the yaml that turns on the two lints of `async_job_lints`, which are
  off until named, and the trace of its Quick start shows the read that
  `ctx.join` waited for.
- [Reference](doc/reference.md) says that `ctx.pause` throws at once when the
  job is cancelled. It, [Errors](doc/errors.md) and [Outcomes](doc/outcomes.md)
  count a handle of `shared()` among the ways to observe a failure.
- [Children](doc/children.md) says that a `Job(...)` made in a body is no child
  even when the body waits for it, and [Cancellation](doc/cancellation.md) that
  awaiting `ctx.job.cancel()` in a body never ends.
- [With riverpod and bloc](doc/riverpod-and-bloc.md) runs against riverpod 3.5,
  where a `ProviderObserver` no longer hears the `Cancelled` of a disposed
  provider, and drops the observer that passed it over.
- [Why a job](doc/why.md) ends with the pages to read next, and
  [With riverpod and bloc](doc/riverpod-and-bloc.md) no longer calls its
  `Database` the one of the README.

## 1.0.1

### Documentation

- The README is a short entry with a section on `ctx.abandonable`: `Why` and
  `A fuller example` moved to [Why a job](doc/why.md), and the table of the
  context and `Four words` to [Reference](doc/reference.md).
- The README names the analyzer plugin `async_job_lints` in `Install`, which
  holds the rules for code on `async_job`; code on `solo` names `solo_lints`,
  as its section `solo` says.
- "A deadline for one step" on the time page calls `ctx.check()` first in the
  clause that catches the child's deadline. Without it, a job whose own
  `timeout` ran out before `ctx.run` took its own `Cancelled(timeout)` for the
  child's and went on: the reason of a deadline does not say whose it is.
- [With riverpod and bloc](doc/riverpod-and-bloc.md) says that a bloc handler
  with a single call needs no job: a stream whose cancellation stops the call
  goes into `emit.forEach`, and a job pays off when the handler takes several
  steps over resources.
- [Cleanup rules](doc/cleanup-rules.md) names the `bare_await` rule of
  `async_job_lints` rather than of `solo_lints`.

## 1.0.0

### Breaking changes

- **`ctx.wait`, deprecated in favour of `ctx.abandonable` in 0.3.0, is
  removed.**
- **`HandlerCancelReason` is renamed `BodyCancelReason`, and its `name`, which
  outcomes and traces print, is `body` instead of `handler`.** The reason says
  that the body cancelled itself, directly or by letting the cancellation of a
  child out.

### Added

- `Job.debug` prints `awaited before start` the first time `done` or `value` of
  a `Job.deferred` is read while nobody has started it: a wait for such a job
  does not end until somebody starts or cancels it.

### Documentation

- The README says what each kind of change comes in from 1.0.0 on: a fix in a
  patch release, an addition in a minor one, a break in a major one. The engine
  protocol of `engine.dart` is outside that promise and can change in a minor
  release; [Building on the core](doc/extending.md) tells an engine to hold
  `async_job` to one minor version.
- The README names the analyzer plugin `solo_lints` in `Install`.
- The description of the package and the first paragraph of the README say what
  it is for in the words it is searched by: cancelling async work, and
  structured concurrency.
- The observing page says that the name of a job goes into the error messages
  of the core as well, so `key` and `describe` hold an identifier rather than
  personal data.
- A new page, [With riverpod and bloc](doc/riverpod-and-bloc.md), puts a job
  under a riverpod provider or notifier and a bloc handler, and aborts an HTTP
  request of http or dio with the job.
- The README says that a new value of an enum or a new subclass of a sealed
  class comes in a major release, and that a switch over `CancelReason`, which
  is open, keeps a default case.
- The README says that a job is not a `Future`: `await job` waits for nothing,
  and the `await_only_futures` rule of `package:lints` flags it.
- The streams page says what a second `each` on a single-subscription stream
  does: the job it makes fails, and the call does not throw.
- The time page says that a negative pause counts as zero.
- The error rules page names the `Job.debug` line of a deferred job awaited
  before its start.

## 0.6.0

### Breaking changes

- **Dart 3.10.0 is the lowest SDK the package supports, up from 3.6.0.**

## 0.5.0

### Breaking changes

- **`JobContext` gains `child`, and `JobContextBase` implements it.** A class
  that implements `JobContext` itself adds it, a subclass of `JobContextBase`
  with a member of that name renames it or makes it an override, and an
  extension on `JobContext` with a member named `child` is shadowed without a
  warning. An engine that makes children of its own, in `createEachJob` or
  elsewhere, or keeps rules in `check()`, overrides `child` with `@useResult`:
  the default is a `Job.deferred`, which such an engine refuses or which does
  not ask its rules.

### Added

- **`ctx.child(body, key:, describe:, timeout:)` makes an unstarted child that
  the engine of the job accepts,** for code that holds the context and does not
  know the engine. In `JobContextBase` it is a `Job.deferred`. An engine whose
  children are jobs of its own overrides it, and `ctx.each` takes its child
  from there. `ctx.child` starts and checks nothing: `ctx.run`, `ctx.start` and
  `ctx.runAll` do the refusing. See
  [Running a child](doc/children.md#running-a-child); the step of
  [A deadline for one step](doc/time.md#a-deadline-for-one-step) is made this
  way.

### Documentation

- [Time moved by the test](doc/testing.md#time-moved-by-the-test) says how to
  test a job that does real input and output: fake the timers alone.
- [Work in an isolate](doc/cancellation.md#work-in-an-isolate) shows how to run
  work in an isolate that the job's cancellation kills in the middle of a step.

## 0.4.0

### Breaking changes

- **`JobObserver.onError` takes `{required JobErrorAnswer answer}`: what the
  job does about the error.** `answered`: it asks for an answer, through
  `JobAnswerer.onUnanswered` or the zone. `cancellation`: it never does,
  because the error is a cancellation. `never`: it never does for another
  reason, such as `ignoreFailure()`. `later`: the outcome that carries the
  error may still be read, and nothing is promised. For an error no outcome
  carries, and for the failure of the body of a job that has accepted a
  cancellation by the time the body throws, `Job.isCancellationError` is now
  asked before `onError`, not after it: an `onError` that cancels its own job
  no longer sends that error under the filter, a filter set once `onError` has
  heard the failure is not asked about it, and the error of a filter that
  throws reaches the zone before `onError` hears the error the filter was asked
  about. The core no longer announces through the `@protected`
  `notifyObserver`: an override of it hears only what the engine itself sends,
  and `onError` is told `later` about each of those, even after
  `ignoreFailure()`. See
  [Where each error goes](doc/error-rules.md#where-each-error-goes).

### Documentation

- The queue and the rule left [Building on the core](doc/extending.md) for a
  page of their own, [An engine of your own](doc/engine.md).
- A resource handed to another job, cleanup without a call and the order of
  cleanup left [Cleanup](doc/cleanup.md) for
  [Cleanup rules](doc/cleanup-rules.md).
- The way of each kind of error, the debug channel, an error that holds several
  failures and the rare cases left [Errors](doc/errors.md) for
  [Error rules](doc/error-rules.md).

## 0.3.0

### Breaking changes

What to write instead, with the `0.2.0` name on the left; each has its entry
below.

| `0.2.0` | `0.3.0` |
|---|---|
| `Job.ignore()` | `Job.ignoreFailure()` |
| `JobBase.whenDone` | `JobBase.untilFinished` |
| `JobBase.debug` | `Job.debug` |
| `JobBase`, `JobContextBase`, `JobStatus` from `package:async_job/async_job.dart` | from `package:async_job/engine.dart` |
| `Job<T>` handed to `ctx.run` | `ChildJob<T>`, or `DeferredJob<T>` for `start()` |
| `ctx.wait` | `ctx.abandonable` |

- **`JobObserver.onError` is a notice, and the new `JobAnswerer` answers for an
  error nobody else has: one no outcome carries, and a `Failed` nobody
  observes.** An observer from `0.2.0` compiles unchanged, and the errors it
  used to swallow reach the zone; see
  [Answering for errors](doc/errors.md#answering-for-errors).
- **`Job.ignore()` is renamed to `Job.ignoreFailure()`, and `JobBase.whenDone`
  to `JobBase.untilFinished`.**
- **A job is continued once: by one `then`, or by handles of the new
  `Job.shared`.** A second `then`, a `then` on a job with a handle and `shared`
  on a job with a `then` throw a `StateError`: give each branch a handle of
  `shared()`, see
  [A handle for each branch](doc/chains.md#a-handle-for-each-branch).
- **`ctx.run` takes a `ChildJob`.** A handle declared `Job<T>` no longer
  compiles there: declare it `ChildJob<T>`, or `DeferredJob<T>` where the code
  calls `start()`, and give the jobs of an engine `implements ChildJob<T>`.
- **A class that implements `Job` or `JobContext` itself adds the new members,
  and a subclass of `JobBase` renames its own member whose name a new one now
  takes.** `Job` gains `whenFinished` and `shared`, `JobBase` gains
  `untilFinished`, and `JobContext` gains `abandonable`, `heldCancellation`,
  `pause`, `runAll`, `start` and the `dispose` and `discard` of `run`; `then`,
  `shared` and `each` take `key` and `describe`, in an override too; an
  extension on `Job` or `JobContext` with the name of a new member is shadowed
  without a warning.
- **`JobBase`, `JobContextBase` and `JobStatus` moved to
  `package:async_job/engine.dart`, and `JobBase.debug` is `Job.debug`.** See
  [Building on the core](doc/extending.md).
- **The protected surface of an engine changed.** `JobContextBase.check`,
  `JobBase.finish` and `JobContextBase.startChild` are `@mustCallSuper`;
  `started`, `finished`, `adoptedBy`, `createContext`, `execute`,
  `createEachJob` and `beforeChildStart` are `@visibleForOverriding`;
  `cascadeToChildren` and the `level` setter are gone in favour of
  `cancelWith`, `cancelOwnJob` and `startChild`; `inUncancellableSection`,
  `heldCancel`, `creationZone` and `requireShared` are new; `createEachJob`
  takes the `key` and `describe` of `ctx.each`, and an override hands them to
  the job it makes.
- **The core announces a `Failed` an engine hands to `finish`:** an engine that
  called `notifyObserver` before `finish` drops that call, or the observer
  hears the error twice.
- **A cancellation inside a `ParallelWaitError` is a cancellation again:** a
  child cancelled under `[ctx.run(a), ctx.run(b)].wait` ends the parent
  `Cancelled`, where it ended it `Failed`.
- **A body that cancels itself is cancelled the way a cancelled job is:** its
  children are asked to stop, then its `ctx.onCancel` callbacks run and
  `whenCancelled` fires.

### Deprecated

- `ctx.wait` is deprecated in favour of `ctx.abandonable` and goes away in the
  next release.

### Changes you will see on upgrade

Errors that `0.2.0` lost, or told only to the observer, now reach the zone the
job was created in, and a test fails on them:

- the failure of the body of a job that ends `Cancelled`, such as an operation
  stopping at a token the job cancels;
- the failure of the body of a job an engine ends by hand;
- the late failure of an action the body left under `ctx.abandonable` through
  `.timeout` or `Future.any`;
- an error no outcome carries, of a job that has an observer;
- the failure of a source's own cleanup when `ctx.each` lets go of a stream.

`Job.isCancellationError`, set once in `main`, stops the errors a cancellation
causes at `onError`, `job.ignoreFailure()` silences the first two for one job,
and an observer that mixes in `JobAnswerer` answers for the rest; see
[Where errors go](doc/errors.md#where-errors-go).

A job that gives up inside a call it walked away from no longer reaches
`onError` as a failure.

`ctx.check()` throws the job's `Cancelled` in the cleanup of a cancelled job,
where `0.2.0` threw a `StateError`.

`onError` hears each failure and each cancellation inside a `ParallelWaitError`
in a call of its own, and the zone gets each failure of one nobody observes on
its own, where `0.2.0` passed on the whole error once.

A child's cancellation that the body lets out prints as
`Cancelled(handler: Job(thumbnail): Cancelled(timeout))`, where `0.2.0` printed
`child thumbnail`.

`JobBase.children` is a copy taken at the call, where `0.2.0` returned a live
view.

With asserts on, an `AssertionError` reaches the zone when an engine ends two
children of one job with one `Cancelled` instance.

A `Job<void>` or a `then<void>` continuation whose body or callback returns a
job of `Job.deferred` nobody has started, and a child of `ctx.each` whose
callback does it for an event, end `Failed` with an `ArgumentError`, where
`0.2.0` ended them `Done`.

Several error messages are reworded: a test that matches them by text needs the
new wording.

### Added

- **`ctx.start` starts a child the body does not wait for;** its outcome stays
  with whoever holds the child and leaves the parent's alone.
- **`ctx.runAll` runs children side by side and asks the rest to stop as soon
  as one of them goes wrong,** with the new `SiblingCancelReason`. See
  [When one failure makes the rest pointless](doc/groups.md#when-one-failure-makes-the-rest-pointless).
- **`ctx.pause` is a delay a cancellation ends.**
- **`ctx.heldCancellation` names the cancellation an `uncancellable` section
  holds back** at the moment it is read. See
  [Holding the cancellation back](doc/cancellation.md#holding-the-cancellation-back).
- **`ctx.run` takes `dispose` and `discard`,** as `ctx.abandonable` does.
- **`Job.whenFinished` hears the end of a job without observing its outcome.**
- **`timeout` gives a job a deadline of its own,** after which it ends
  `Cancelled(timeout)` with the new `TimeoutCancelReason`.
- **`Job.each` makes a root job that follows a stream.**
- **`then`, `shared` and `ctx.each` take `key` and `describe`** and name the
  job they make as any job is named; without a `describe` it is described
  `then`, `shared` or `each`. See [A job's name](doc/observing.md#a-jobs-name).
- **`JobObserver.all` makes one observer of several.**
- **`JobObserver` is an `abstract mixin class`,** so that an observer that
  extends another class mixes it in.
- **`Job.isCancellationError` names the errors a cancellation causes:**
  `onError` hears them, and nobody is asked to answer for them. See
  [Errors of a cancellation](doc/errors.md#errors-of-a-cancellation).
- **`Job.visitErrors` hands each failure and each cancellation inside an error
  to a callback of its own.**
- **`started` of `Cancelled.by` is optional and defaults to `true`.**
- The debug channel names a job that dropped the conditional registrations of a
  value it handed over, and a job that ended `Done` without handing over such a
  value: unless the value is inside the result, nothing will dispose of it.

### Fixed

- `ctx.run` and `ctx.each` refuse a class that implements `JobBase` instead of
  extending it with the `ArgumentError` they promise, not a
  `NoSuchMethodError`.
- A value that comes to a call of `ctx.abandonable` the cancellation has
  already ended is released at once; held until the children had ended, it left
  a child waiting for the same lock for good.
- An error thrown by `JobBase.started` goes to `onError`, and the body runs;
  the job was left running with no body, forever.
- Jobs equal by `==` are no longer taken for one another: a parent of two such
  children finished while one of them still ran.
- A key or a `describe` that throws prints as a mark in the job's name instead
  of replacing the core's error message.
- A child, a cancel callback or a listener leaves its list without a search:
  thousands of them in one job took time quadratic in their number.
- A body that throws `Cancelled` accepts that cancellation at once: until the
  children were done, `isCancelled` answered `false`, and a `cancel()` put its
  own reason over the one the body chose.
- A finished job lets go of its body, its parent and the cleanups it never ran,
  and a job made inside work handed to `ctx.unattended` lets go of the job that
  started the work: a kept handle held everything they captured.
- The remover that `whenCancelled` or `ctx.onCancel` returns lets go of the
  callback once called or once the job ends: an owner that kept its removers
  until its own end kept everything the callbacks captured.
- The remover that `ctx.onDispose` or `ctx.onDiscard` returns lets go of the
  cleanup and of the job once called, once the cleanup has run and once the job
  has ended without running it: an owner that kept its removers until its own
  end kept the job and everything the disposers captured.
- A job made by `Job(...)` inside work handed to `ctx.unattended` runs in the
  zone the work was started from, so a bare `unawaited` error in it no longer
  reaches the observer of the job that started the work.
- `ctx.join` releases the value through `dispose` or `discard` when the
  checkpoint after the action throws anything, not only a `Cancelled`.
- `ctx.join` and `ctx.abandonable` called from work handed to `ctx.unattended`
  no longer hand that work a resource they have already closed.
- A value that comes back after the body has ended no longer makes the core
  throw `Future already completed`.
- A value arriving for a job an engine ended by hand is released instead of
  leaking.
- A tree of jobs that runs out of stack while it is being built ends with the
  `StackOverflowError`, where its root could be left running for good, and a
  cancellation that runs out of stack in a deep tree still runs the `onCancel`
  callbacks of the jobs it reached.
- A call of `ctx.abandonable` the body did not await no longer sends the job's
  cancellation to the zone when the job accepts it after the body has ended.
- Thousands of jobs that wake up together no longer cost about two milliseconds
  each under JIT.
- A `then` attached to a job whose failure has already been answered for no
  longer answers for it a second time.

### Documentation

- The README is a starting page, and the reference moved to twelve pages:
  [Outcomes](doc/outcomes.md), [Cancellation](doc/cancellation.md),
  [Time](doc/time.md), [Children](doc/children.md), [Groups](doc/groups.md),
  [Chains](doc/chains.md), [Streams](doc/streams.md),
  [Cleanup](doc/cleanup.md), [Observing](doc/observing.md),
  [Errors](doc/errors.md), [Testing](doc/testing.md) and
  [Building on the core](doc/extending.md).
- `on Cancelled { rethrow; }` in front of the `catch`, which the `0.2.0` README
  recommended, logs an operation stopped by its token as a failure;
  [Asking the job](doc/cancellation.md#asking-the-job) calls `ctx.check()` in
  the `catch` instead.

## 0.2.0

- **Breaking:** `ctx.run(child)` returns `Future<T>` instead of the child's
  handle. Use `await ctx.run(child)` to await its value, children and cleanup;
  successful completion checks the parent's cancellation before continuing.
  Keep the original `child` for cancellation or outcome inspection. Handle the
  returned future's errors, or use `.ignore()` for an intentional concurrent
  start whose result is unused. Start validation still throws synchronously.
  `ctx.each` continues to return its child handle immediately.
- Add protected `JobContextBase.startChild` for domain adoption and start
  checks shared by `run` and `each`, without observing the child's result.

- Add `Job.then` with a separate context per continuation, forward outcome
  propagation and cancellation in both directions. Cancelling the tail waits
  for unfinished predecessors and their cleanup. `ChainCancelReason` retains
  each adjacent cancellation in `cause`. Continuations are core root jobs with
  their own optional observer, independent of domain queues.

- **Breaking:** `ctx.each(stream, (child, event) { ... })` returns a child
  `Job<void>` immediately. Await `.value` for a throwing result, inspect
  `.done` for the outcome, or call `.cancel()` to stop it separately. The
  callback receives the child's context. The parent waits for the child even
  when its body does not await it, and observers see the child.
- Cancelling `each` immediately removes the subscription and stops event
  delivery, then waits for the running callback before child completion and
  cleanup. Use child context checkpoints to respond to cancellation; a plain
  `await` cannot be interrupted. Source cleanup from subscription cancellation
  is still not awaited.
- **Breaking:** `each` is a `JobContext` method; the `JobStream` extension is
  removed. `JobContextBase.createEachJob` is a protected factory for domain
  engines. As with `run`, `each` is rejected from `unattended` and after the
  parent body ends.
- **Breaking:** reasons are extensible classes: `ManualCancelReason`,
  `ParentCancelReason` and `HandlerCancelReason`. Replace named constants with
  constructors and inspect types instead of comparing names. `CancelReason` is
  abstract; subclasses can carry arbitrary data.
- `job.cancel(reason: reason)` accepts a custom reason, preserved by identity
  in callbacks and outcomes. A body throwing `Cancelled.by` now preserves its
  explicit reason as well.
- Parent cancellation and a child's cancellation escaping the body retain the
  source `Cancelled` in `ParentCancelReason.cause` and
  `HandlerCancelReason.cause` respectively.
- **Breaking:** replace the `Job.whenCancelled` future with
  `job.whenCancelled((cancelled) { ... })`. The callback receives the full
  `Cancelled` and runs synchronously; registering after cancellation calls it
  immediately. The returned function unregisters the callback.
- Release unused cancellation listeners when a job finishes without
  cancellation. Registration does not observe a failed outcome.
- Route synchronous listener errors through `onError`, or the creation zone
  without an observer, as for `ctx.onCancel`. Async callbacks are not awaited.

## 0.1.0

Initial release. The job kernel taken out of `solo` before its own first
release.

- `Job<T>`: a cancellable piece of asynchronous work with an outcome, children
  and a cooperative cancellation. Created by `Job(body)`, which starts on the
  next microtask, or by `Job.deferred(body)`, which waits for `start()`.
- `Outcome<T>`: `Done`, `Failed`, `Cancelled` with an open `CancelReason` and a
  public `Cancelled.by` for engines built on this one.
- A waiting family that says what a cancellation does to a call: `ctx.wait`
  ends the waiting and not the work, `ctx.join` waits for all of the action and
  gives up afterwards, `ctx.uncancellable` holds the cancellation until the
  step is over, `ctx.unattended` does not wait at all and hands the work to the
  engine, `ctx.onCancel` hands the cancellation to whatever can really stop,
  and `ctx.check` gives up where there is no call to wrap. `ctx.each` follows a
  stream for as long as the job lives, waiting for an asynchronous `onData` and
  taking the subscription with it whatever the outcome.
- A cleanup stack: `ctx.onDispose` releases whatever the outcome,
  `ctx.onDiscard` only when the job does not end `Done`, and `wait` and `join`
  take the same two as `dispose` and `discard` for the value they hand over.
  The engine unwinds the stack after the children and before the outcome,
  waiting for every disposer; `ctx.disown(value)` takes a registration back
  when the body hands the value over itself.
- Children through `ctx.run`: the parent finishes after them, a cancellation
  cascades, and a child that is not cancellable refuses it.
- `JobObserver` with `onStart`, `onFinish`, `onError` and `onLog`; a child
  inherits the parent's. A `Failed` outcome nobody observed goes to the zone
  that created the job, and so does an error with nowhere else to go when there
  is no observer — but never a `Cancelled`: a cancellation is a decision
  somebody made, not a failure, and the observer is the only place it is heard.
- `ctx.unattended(action)` for work the body starts and does not wait for: it
  runs in an error zone of its own, and whatever it leaves uncaught — now, or
  long after the job is over — reaches `onError` instead of the process.
  `ctx.run` and `ctx.uncancellable` are refused from inside it, and a job
  created in there reports to the zone the body runs in, not to the observer of
  the job that started the work.
- `JobBase<T>` and `JobContextBase` for an engine of a domain to subclass: the
  protected surface, the virtual checkpoint `check()`, and the hooks
  `started()`, `finished()` and `adoptedBy()`. The protected surface also
  carries `reportToZone`, for a domain whose own route for an error with
  nowhere to go ends with nobody — it keeps a `Cancelled` out of the zone
  exactly as the core does, so a domain does not write that rule again — and
  `throwIfUnattended`, for a member of its context that must not be called from
  unattended work.
