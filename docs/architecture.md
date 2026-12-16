# Architecture

This file holds what changes rarely: purpose, concepts, invariants, boundaries
and the module map. The current state of work and the detailed designs are kept
by the maintainer outside the repository.

## Purpose

A state management library for Dart and Flutter, grown out of what bloc cannot
do: manage the event queue, wait for a specific event to complete, keep
parallel handlers from corrupting each other's state, and not continue work
after cancellation.

The scope is twofold: controllers of resources with a lifecycle (camera, BLE
device, player, sync), where state can change from outside, and ordinary app
screens. The core has no Flutter dependency.

## Concepts

- **State** `S` — a single immutable object, usually a sealed hierarchy with
  union interfaces (`Initialized`, `NotFailed`), so that jobs can declare a
  working type wider than one class.
- **Controller** — the owner of the state and of the root job queues. From
  outside it is a class with ordinary methods; the methods create jobs and put
  them in a queue. The base is `SoloController<S>`: the engine, `currentState`,
  listeners, closing and hooks. Its constructor is private, and only two kinds
  from the same library extend it: `Solo<S>` with one queue and `SoloLanes<S>`
  with lanes (design: `2026-11-10-solo-lanes-design.md`). Beyond that the
  hierarchy is not a fork from the base but mixins on top of it:
  `SoloStream<S>` mixes in `stream`, `SoloListenable<S>` in the `flutter_solo`
  package mixes in `ValueListenable`. Both are `mixin … on SoloController<S>`
  and mix into both kinds; a common ancestor of app controllers that serves
  both kinds is also a mixin on `SoloController<S>`. The type argument in
  `with` is inferred from the superclass, and a controller with both deliveries
  is written `extends Solo<S> with SoloStream, SoloListenable` (specs
  `2026-09-15[14]-solo-stream-mixin-design.md` and
  `2026-09-18[1]-solo-listenable-mixin-design.md`). The `ValueListenable` face
  is hung on the leaf, so a shared controller base can live in a package
  without Flutter. The mixins differ in what they add to the engine:
  `SoloStream` adds delivery through the protected `publish`, `SoloListenable`
  adds a `ValueListenable` face over the engine's own listeners; reading the
  state is available in all of them.
- **Job** — a unit of work with a body `Future<T> Function(ctx)`, a key, rules
  and a handle `Job<T>` through which one can await the outcome or cancel.
- **Working type** `W extends S` — the state subtype the job agrees to work
  with. It is checked before start, on every state change and on every read
  from the body.
- **Rules** — `canStart` is checked once before start, and failing means “drop
  from the queue”; `keepWhile` is checked continuously, and failing means
  “cancel”. Before start `keepWhile` is checked too, together with `canStart`:
  a job whose invariant is already broken does not start at all, instead of
  starting and dying on the first read.
- **Queue** — a first-class object. `Solo` has one, `SoloLanes` has one per
  lane. A subclass of the controller sees it and manages it directly; the
  policies `droppable`, `keepLatest`, `restart` are sugar for the single-key
  case.
- **Lane** — a separate root job queue of `SoloLanes`: `SoloLane<S>` with the
  queue members of `Solo` (`job`, `enqueueJob`, `enqueue`, `collect`,
  `accumulate`, `queue`, `current`, `lastJobWhere`, `pending`), without `close`
  and `cancelAll` — those belong to the controller and go across all lanes.
  Lanes are declared in the constructor body with the protected `lane(name)`;
  the microtask after the constructor, the first `enqueueJob` of any lane, or
  `close` seals their set, and a later declaration throws. One pump walks the
  lanes in declaration order. Within each lane root jobs run one at a time,
  while lanes run side by side over one state, and a write by one lane
  re-evaluates the rules of the other lanes' jobs, like `externalSetState`. A
  job knows its lane through `SoloJob.lane` (`SoloLaneId`; for a `Solo` job it
  is `null`); a lane rejects a job of another lane or of another controller.
  The rakes of lanes: writing a whole state read before an `await` loses what
  other lanes wrote in the meantime. Write forms that do not lose it: reading
  at the moment of the write (`ctx.state` where the write is), merging a server
  snapshot with the current state, and an epoch that makes old work stale. The
  walkthrough is in `packages/solo/doc/lanes.md`.
- **Pool** — a root job queue of `SoloLanes` whose jobs run up to `concurrency`
  at once: `SoloPool<S>`, declared with the protected
  `pool(name, concurrency: n)` in the constructor body next to the lanes and
  sealed together with them; the pump walks lanes and pools in declaration
  order. A pool has the same members as a lane, only instead of `current` it
  has `running`, the running jobs in start order; what a lane and a pool share
  is the interface `SoloQueueOwner<S>`. A key in a pool keeps order under any
  policy: a job whose key is held by a running job of the pool waits for its
  end, while jobs of other keys overtake it, and an accumulator group waiting
  for its window holds the ready jobs of its key behind it. A child does not
  take a slot. `job.lane` of a pool job is the pool's `id`: slots have no
  `SoloLaneId` of their own. The walkthrough is the section “A pool of places”
  in `packages/solo/doc/lanes.md`.
- **Accumulator** `SoloAccumulator<E, T>` — a factory of pending groups,
  created once. `collect` gathers a list, `accumulate` synchronously folds
  events through a pure `merge` into one value. The state is changed only by
  the handler of an ordinary `SoloJob`, when the group runs.
  `AccumulationPolicy.join`, the default, adds to the last pending group of the
  same accumulator, where it stands; `adjacent` adds only to the one at the
  tail; `replace` moves its job to the tail, keeping the handle. Compatibility
  is defined by the accumulator's identity, not by the key. Debounce closes the
  group's membership after a pause in events; throttle keeps an interval
  between the actual starts of groups of one accumulator, and with
  `startAtOnce: false` also before the first group. Without debounce,
  extraction from the queue closes intake before the start rules and hooks.
  Waiting for time lets ready Jobs go ahead; running groups are not added to.
- **Cancellation** — cooperative: a job learns of it when it touches the
  context or through `abandonable`. In Dart one cannot interrupt someone else's
  `await`.
- **Children** — jobs started from the body of another job, bypassing the
  queue. A parent is complete when its body and all its children are complete.
  `ctx.run(child)` starts the given `ChildJob` at once and returns a
  `Future<T>` of its result. After the successful completion of the child, its
  children and cleanup, `run` checks the parent's cancellation and rules. The
  original `child` stays a handle; its outcome is not replaced by the parent's
  cancellation. Synchronous start errors are preserved. `ctx.runAll(children)`
  starts several children at once and, on the first failure, asks the rest to
  stop with the reason `SiblingCancelReason`, waits until all have wound down,
  and throws that very error itself — so cancellation arrives as cancellation,
  and no envelope that needs unwrapping arises. Ownership in the group is
  governed by the same `dispose` and `discard` as everywhere (on them, see
  “Cooperative cancellation” below). What a branch holds for itself
  (`onDispose`) is closed on any outcome of the branch. A value the branch
  returns to the group (`onDiscard`, `discard` of `abandonable`, `join` and
  `run`) waits for the group's decision. On success the group hands the values
  to the caller in one synchronous step, ownership passes, and the branches'
  `discard` does not run. On any other outcome, each branch that failed or
  accepted cancellation — a stop from the group or the parent's cancellation —
  closes its value itself, before the group throws. So does a branch whose body
  returned a value before a neighbour failed: it waits for the group's decision
  and accepts the stop. A branch with `cancellable: false` declines both the
  stop and the parent's cancellation. If its body returned a value, it ends
  `Done`: the value leaves through its `Job.value`, its `discard` does not run,
  and closing the resource is up to the holder of the handle. If the body
  failed, the branch ends `Failed` and closes its own, like any failed branch.
  `runAll` has no `dispose` and `discard` of its own: the list is an ordinary
  value, and its recipient is the body. Branches wait for each other on
  purpose. Holding a branch until the group decides is the only thing that
  closes, through `discard`, the value of a branch that ended `Done` before a
  neighbour failed: released, it would hand the value to a group that would
  hand it to nobody. A group mode without waiting runs into the same thing: the
  branches' values would be closed by the group, and the group has no `dispose`
  and `discard` of its own. The price of waiting is a hang: a branch that waits
  for a neighbour, or for something the neighbour releases in its cleanup, for
  example a shared lock taken through `dispose`, hangs the group with no error
  and no timer. This is stated in the dartdoc of `runAll` and on `groups.md`
  and is held by guards in `run_all_test.dart`. A core change that would unwind
  a branch before the barrier did not work out —
  `2026-09-26-run-all-one-barrier-design.md`; the hang is closed by documents —
  `2026-09-27-run-all-shared-lock-report.md`. A finding about it is closed with
  a reference to these records, not with a new design.
- **Chain** `job.then((ctx, value) => ...)` — separate root `Job`s of the core:
  each continuation waits for the full completion of its predecessor and
  receives its value and its own context. An error is passed on. Cancellation
  goes both ways along the dependency, while waiting goes only backward. A
  continuation cancelled before start waits for the source even when the
  cancellation is refused. The observer is set separately; the state, the rules
  and the `solo` slot are not inherited. The controller's `close` does not own
  an already running continuation. A continuation is never a child: it starts
  by itself, after the source, and it is not a `ChildJob`, so `ctx.run` does
  not accept it; to an engine that passes it to `startChild` the core answers
  with `ArgumentError`.
- **Subscription** `ctx.each` — a child `Job<void>` that processes events
  sequentially and passes its own context to the callback. The parent waits for
  it even without an explicit wait in the body. Cancellation removes the
  subscription at once and stops delivery, then the child waits for the current
  callback before completing and cleaning up. The Future of cancelling the
  subscription itself is not awaited: the source's asynchronous cleanup remains
  separate work, and its failure goes to the child's `onError` and
  `onUnanswered`, like any error without an outcome. In `solo` the child keeps
  `W` and `keepWhile` but does not inherit the parent's `canStart`.
- **External state** — a notification of a change that has already happened in
  an external source (a device, a socket). It re-evaluates the rules of the
  bodies and the right of finishing Jobs to correct the state.
- **State correction** — the parameters `ifFailed`/`ifCancelled` of
  `enqueue`/`job` and of the accumulators `collect`/`accumulate`. They
  synchronously return a new S on error/cancellation after the children and
  cleanup, with the outcome already fixed, before the queue is freed and before
  onFinish. They neither observe nor change the outcome; errors of the handlers
  are diagnosed. Discarded and never-started Jobs do not call the handlers.
- **Outcome** `Outcome<T>` — `Done`, `Cancelled` with a reason, `Failed` with
  an error.
- **Outcome observation** — accessing `Job.done` or `Job.value`, or calling
  `Job.ignoreFailure()`, and also passing `Failed` to a `then` continuation. A
  `ctx.run` that successfully started a child observes `child.value` and hands
  responsibility for the error to its own Future: that Future must be awaited
  or handled. `child.ignoreFailure()` does not replace handling the Future from
  `run`. `each` only starts the child and does not observe its outcome. A
  cancelled continuation does not observe a source failure that was not passed
  to it. Observation distinguishes a failure someone took on from a failure no
  one is there to notice: the engine hands the second to the zone. The engine's
  own waits (`close`, `cancel`, a parent waiting for its children) do not count
  as observation — they wait for completion rather than look at the result.
  Observation concerns the failure the outcome carries: the body failure of a
  job that ended `Cancelled` does not lie in the outcome, and reading the
  outcome does not clear it. `Job.ignoreFailure()` is more than observation: it
  also silences such a failure and a `runAll` branch failure that the group did
  not throw (the flag `_ignored`); `onError` hears them, and there is no
  answer.
- **Cooperative cancellation** — the engine marks the job cancelled, and the
  job must stop on its own. The body does not do an `await` by itself: every
  call goes through the context, and the chosen member says what cancellation
  will do to this call. `abandonable` stops the waiting but not the work: the
  action runs to the end, and its result is thrown away. `join` waits for the
  whole action and gives up after it — a call to a device is not abandoned
  halfway. `uncancellable` does not refuse cancellation but holds it back for
  the duration of the call and delivers it when the section closes.
  `unattended` does not wait at all: the work is handed to the core,
  cancellation does not touch it, and its failure — right away or long after
  the job's end — is heard by the `onError` of the job's observer and answered
  by `onUnanswered`, by default in the job's creation zone, as without an
  observer. To make the work itself stop, cancellation is passed to whoever can
  do that: `ctx.onCancel` calls a callback at the moment of marking, and
  through it go the device's cancel token or the request abort. A bare `await`
  in the body remains where there is nothing to wrap with: cleanup after a
  cancellation that has already happened — all three members throw on entry. A
  bare `unawaited` stands in the same place as a bare `await`: outside the
  doctrine, with its failure going to the zone. `abandonable`, `join` and `run`
  have `dispose:` and `discard:` — where to put a value that did not reach the
  body. `dispose` is called on any outcome, `discard` only when the job ended
  without passing the value to anyone. The registration is made when the value
  arrives, before the checkpoint: a checkpoint that threw there would otherwise
  carry the value away with it. A value that arrives at an `abandonable` that
  cancellation has already finished will reach no one: it is released at once
  on arrival, in parallel with the body and the children. For unwinding, this
  is a callback registered at the moment of arrival: stack callbacks registered
  later may run in parallel with it, while those registered earlier wait for
  the end of the release; only the wait for this release goes onto the stack.
  This is the only cleanup callback that overlaps others. The job does not end
  before it, but it does not hold the value until unwinding either, where a
  child waiting for the same slot would wait for it in vain. A `runAll` branch
  waiting for the group between the cleanup stack and the second wave has
  already unwound its stack and also releases at once: a neighbour's cleanup
  callback may be waiting for the same slot. What arrives while the job is
  running its stack goes onto the stack — stack callbacks do not overlap one
  another — and what arrives after the job's end is released by itself, with no
  one waiting for it. The value of a call the body left without cancellation
  still waits for unwinding on the stack: the body could have handed the call's
  future to a child, and the value will reach it.
- **Change delivery** — `currentState` is the source of truth and is updated
  synchronously, as the first action. The stream `SoloStream.stream` is
  asynchronous: an event leaves on the next microtask and by the time of
  delivery may be older than `currentState`. The controller's listeners,
  including `SoloListenable`, are called synchronously, in subscription order;
  the controller has no stream until `SoloStream` is mixed in.
- **Reentrancy** — from the `onChange` hook, from the observer and from a
  `SoloListenable` listener one may call `externalSetState` again: they run
  synchronously inside the current change. A nested change joins the common
  publication queue, and changes go out in the order they arose, not
  inside-out. A stream listener is never reentrant: it runs on its own
  microtask, and by then the current change is over. A cancellation that
  happened inside such a nested change reaches the emitting body: `emit` checks
  cancellation after the write too, not only before it. If the delivery threw,
  `emit` gives the body its error, and the cancellation waits for the next
  checkpoint.

## Invariants

The last line of an item names the oracles that guard it: `Cn` — exploration of
the core's event orders, `Sn` — random chains of bodies on `solo`; both are run
by `tool/invariants.py`. An item without an oracle is guarded by tests.

1. At any moment at most one root job runs in `Solo`; in `SoloLanes`, at most
   one in each lane and at most `concurrency` in each pool, of them at most one
   per key. While a lane's job runs, no other job of its queue touches the
   state. Jobs of other lanes and neighbours in a pool write it alongside, and
   their writes re-evaluate its rules (invariant 2). Oracle: `S1`.
2. Any state change re-evaluates the rules of all running jobs except the one
   that made it and except those whose body has already ended. The emitting job
   is checked lazily, on the next read: the rules are looked at by `state`,
   `stateAs`, `check`, `abandonable`, `join`, `uncancellable` and `each`, but
   not by `emit`, `ctx.onCancel`, `log`, `onDispose`, `onDiscard`, `disown` and
   `unattended`. `run` checks the rules after the child's successful result,
   not at the start itself. Oracle: `S2`.
3. Cancellation does not change the outcome retroactively: if a job is marked
   cancelled, its outcome is that cancellation, whatever the body returns or
   throws afterwards. After the body ends, the rules no longer cancel the job:
   they have nothing left to guard, and the value the body returned is already
   on its way to the caller. `cancel`, `close` and the parent's cascade still
   reach it. The right of state correction is checked after the body's
   end/cancellation too. An incompatible external transition or a W/keepWhile
   error forbids the handlers for good, including those of descendants. A
   transition back does not restore them; the job's own emit and canStart do
   not take part. The additional checks run only for Jobs with handlers. A
   parent without them no longer checks the rules after its body ends; a child
   that keeps working is bounded by its own rules. The right check comes before
   the notifications, ordinary cancellation after them: an observer can change
   the predicate's data without replacing the state. Oracles: `C2`, `C13`,
   `S3`, `S14`, `S16`.
4. An error is never lost silently: `Failed` of any job, including a child,
   calls `onError`, once. A body failure is announced where it was caught; a
   source failure that a `then` continuation received is announced on the
   continuation; a `Failed` that the domain engine passed to `finish` by hand
   is announced by `finish` itself. The core remembers the announced error
   (`_announcedError`), and the same error arriving by a second path is not
   announced a second time: the body threw what the engine had already ended
   the job with, or the engine passed what the body had already failed with.
   The comparison is by identity: two errors equal via `==` are still two. The
   announcement in `finish` comes after the job is marked ended and before the
   `finished` hook: an `onError` that cancels the job finds it ended, and the
   observer hears the error before the engine's bookkeeping and `onFinish`. A
   child refused by a throwing `beforeChildStart` rule or by a context that
   failed to build is announced the same way: the core ends it `Failed` through
   `finish`, and the same error goes as a throw into the parent's body, which
   is free to swallow it, as it would swallow it with an ordinary `try/catch`.
   A `Failed` passed on top of the mark goes differently: the outcome is
   decided by the cancellation, and the `Failed` is announced in `onError` and
   follows the route of an error without an outcome, described below. A
   `Failed` passed to a job that has already ended follows the same route: the
   outcome stays, and the error has nowhere to lie. That is how one hears a
   child that a rule first ended and then threw, and a `solo` root whose start
   rule cancelled the job or closed the controller and threw. The general rule:
   a `Failed` that no one observed is handed by the engine to the job's
   creation zone through `handleUncaughtError` — exactly as Dart does with an
   unhandled `Future` error. Observation may happen before the job completes or
   in the same microtask after it. If a `then` is attached in that window, the
   check waits for the microtask that passes the outcome: the continuation must
   have time to take responsibility for the failure or to refuse it on
   cancellation. The body failure of a job that ended `Cancelled` does not lie
   in the outcome: whoever reads the outcome — `value`, `done`, `ctx.run`, a
   `ctx.runAll` group — gets the cancellation. Such a failure is an error
   without an outcome: synchronously after `finish` it goes to the
   `onUnanswered` of the job's observer (`_reportCovered`), and without an
   observer to the zone; `Job.ignoreFailure()` leaves only `onError` of it. The
   answer is synchronous so that the parent hears the cancellation after it,
   and `ignoreFailure()` is in time only if it is called before the job ends,
   or from `onFinish`, or from a `whenCancelled` callback registered before the
   end. The same answer is given to the body failure of a job that the domain
   engine ended by hand, before that failure or after it: the engine decided
   the outcome, and the failure does not lie in it unless the engine passed the
   same error. The exception is a `runAll` branch to which the engine passed a
   value after the group had heard of the body failure by an early word. The
   group proceeds by the failure as if the branch had ended with it: it throws
   it or answers for it, as for any branch failure it did not throw, and
   `ignoreFailure()` on the branch leaves only `onError` of that answer. The
   branch itself does not answer for the failure (`_failureWentToGroup`,
   `_RunAllGroup._takeFailure`). The group puts no hold on an ended branch and
   does not read its body: the group goes by its outcome. The body failure of a
   cancelled job can also be the error of the stop itself: an operation stopped
   by a token throws it on every cancellation. A migration stopped by a
   `ctx.onCancel` callback throws `DatabaseStopped`, and without a filter every
   cancellation would reach the zone as a crash. Such an error is named by the
   app, once, in the static field `Job.isCancellationError`. One door asks it,
   `_verdicts`, and only for a job that has accepted cancellation: the filter
   is read once per traversal, walks `ParallelWaitError` like `visitErrors`,
   and removes the named failures from the answer — from `onUnanswered` and
   from the zone. On the `notifyError` path the decision is made before
   `onError` and given to it as a `JobErrorAnswer` value: `answered` or
   `cancellation`. On the body path of a job that has already accepted
   cancellation, the decision is also made before `onError`, in
   `_announceBodyFailure`, and is kept in `_bodyVerdicts` until
   `_reportCovered`: the filter is still asked once. The body of a job that was
   not cancelled hears `later`, and the filter is asked about it only if
   cancellation comes later. The filter does not touch the outcome. If the
   filter threw, its error goes to the job's creation zone past the answer, and
   the failure does not count as named. `Cancelled` never goes to the zone:
   cancellation is not a failure but someone's decision, and a cancelled action
   often fails because of the cancellation. The engine has one door for this:
   both the core's route — without an observer and through the default body of
   `onUnanswered` — and `reportToZone`, which an extension uses, go through one
   filter in `JobBase`, so `solo` does not repeat this rule. The two cases
   where `Cancelled` is still visible in the zone are not engine routes. A
   `Failed` that someone deliberately built around a cancellation reaches the
   zone like any unobserved failure: there the outcome decides, not what it
   carries. Such a `Failed`, passed on top of the mark, follows the route of an
   error without an outcome, and the filter discards it. And a future from
   `ctx.abandonable` that no one awaits is handed to the zone by Dart itself,
   and the cure for that is `ignore()` at the caller. An error that reached the
   engine only through hooks (an abandoned `abandonable` action failed later; a
   cleanup handler or an `onCancel` callback; a rule that threw on
   re-evaluation) is the business of whoever answers for it, **while there is
   one**. In both the core and `solo`, notification and answer are two hooks.
   In the core `JobObserver.onError` only notifies, and the answer is asked of
   `JobObserver.onUnanswered`, whose default body hands the error to the job's
   creation zone — the same place it would go without an observer; an observer
   written to watch does not change the route. An engine that answers for its
   jobs' errors itself does so through an observer it hangs on every job: that
   is how `solo` reaches its hooks. In `solo` the controller is offered the
   answer: `SoloController.onError` only notifies, and the answer is asked of a
   separate hook `SoloController.onUnanswered`, whose default body calls the
   static `Solo.unansweredHandler`, shared by `Solo` and `SoloLanes`. The
   `solo` observer only watches: with it the error goes where it would go
   without it. If neither a handler nor an `onUnanswered` override is set,
   there is no one to answer, and such an error goes to the job's creation
   zone: the extension is silent where the core is silent, and no quieter. This
   includes the body error of a job that ended `Cancelled`, except the one the
   app named in `Job.isCancellationError`: only `onError` hears that one. It
   does not include a start rule failure: that becomes a `Failed` outcome and
   reaches the zone like any unobserved failure, not by this route. Oracles:
   `C3`, `C10`, `C11`, `C16`, `C17`, `C20`, `S4`, `S8`.

5. The handle does not implement `Future`: calling a method without `await` is
   legal and is not caught by lints. No oracle.
6. Root jobs of `Solo` run one at a time: it has one queue, and it has no
   parallel queue and will not have one. `SoloLanes` holds several explicit
   lanes declared in the constructor, and in each of them root jobs also run
   one at a time; a `SoloLanes` pool runs up to `concurrency` root jobs at
   once, and one per key. Parallelism of root jobs exists only between lanes
   and pools and inside a pool. Besides them, parallelism lives in three
   places: children inside one job, separate controllers, and external
   activities that bring in state through the external setter. Oracle: `S1`.
7. `close` does not abandon work halfway: the queue — in `SoloLanes` the queue
   of each lane and each pool — is drained with `Cancelled(closed)` outcomes,
   every running job of every queue is cancelled, and a non-cancellable one
   (`cancellable: false`) is waited for by `close`. Therefore `await close()`
   from the body of the current job never completes — it waits for itself,
   whichever lane or pool it is called from. The same holds for `cancelAll`,
   which in `SoloLanes` also goes across all lanes and pools. Work that the
   pump holds between removal from the queue and start — while it asks the
   work's start rules, and that is someone else's code — remains queue for
   both: `close` drops it, `cancelAll` cancels it, and `cancellable: false`
   refuses just as it would have refused in the queue. Oracles: `S9`, `S10`,
   `S13`.
8. Only a running job changes the state and starts work. `emit`, `ctx.run`,
   `runAll`, `each`, `abandonable`, `join`, `uncancellable` and `unattended`
   from a finished job throw `StateError`: a leaked context does not write the
   state outside the critical section and does not start an action next to the
   next job that is already running — neither the queue nor `close` counts such
   an action. `onCancel`, the cleanup registrations (`onDispose`, `onDiscard`)
   and `disown`, which removes a registration, throw the same way: there will
   be no more cleanup on an ended job. `StateError` is not thrown by the reads
   (`state`, `stateAs`, `check`), by `log`, `job` and `child`: `child` only
   makes a child, and the members that start it are the ones that refuse; on a
   job that ended `Cancelled`, a read throws its cancellation.
   `externalSetState` answers with the same `StateError` when the engine has
   finished closing: the state of a closed controller is final, and
   `isFinished` says whether this line has been reached. Before it — including
   the whole time of `drain` and a synchronous write from inside
   `observer.onClose` and the controller's own `onClose` hook — the write goes
   through. The hook is called once, after the observer and after the last job,
   so the subscription to the source and anything else the controller holds
   besides jobs is shut down in it, not in a `close` override.

   A separate phase is cleanup: between the end of the children and the outcome
   the engine unwinds the stack of cleanup handlers, and there the body's
   context is closed entirely. Only `log`, `job`, `child`, the registrations
   themselves (`onDispose`, `onDiscard`, `disown`) and `unattended` are legal —
   a cleanup handler that hands work off to the background is what this window
   exists for; reads throw `StateError` too — a read checks the rules against
   the state the body itself emitted, and on a successful job it would flip the
   outcome. Oracles: `S6`, `S12`; the cleanup phase is guarded by tests.
9. Cancellation is either declined or held. `cancellable: false` from the
   constructor is a final refusal from the moment of start: cancellation from
   an actor (`cancel`, the queue, the parent, `close`) is not accepted at all,
   and `close` waits for the body. Before start the body has nothing to
   protect, and the core removes such a job with a `Cancelled` outcome, like
   any other. `solo` keeps the job in the queue itself and refuses on its
   behalf there, but not to everyone: `cancel`, `cancelAll` and `clear` without
   `force` leave the job in place, while `close` and `clear(force: true)`
   remove it without asking (invariant 7). `ctx.uncancellable(action)` is not a
   refusal but a delay: while the section is open, the job is not marked, and
   when the outer section closes the held cancellation is applied, and the
   nearest context member throws it. The job's own rules (`W`, `keepWhile`)
   are covered by neither: they pass through the section and cancel the job
   whatever the value. Oracles: `C9`, `C25`, `S7`, `S13`, `S15`.
10. Hooks are a channel, not a link in the chain. Each hook call (`onCreate`,
    `onStart`, `onFinish`, `onError`, `onUnanswered`, `onLog`, `onChange`,
    `onClose`, on the observer and on the instance) is isolated: a thrown error
    goes to the current zone through `handleUncaughtError`, and nothing else
    changes — neither the job's outcome, nor the queue, nor closing, nor the
    neighbouring hook. `publish` is not covered by this rule: it is the
    subclass's own delivery channel, and an error in it is the subclass's
    business. The rules of running jobs are asked even when `publish` threw:
    the change has already happened. If the rules check failed right after, for
    example a cancellation cascade down a tree deeper than the stack, its error
    is the second one and goes to the zone, like a second delivery error. A
    `Cancelled` thrown by a hook does not go to the zone, neither in the core
    nor in `solo`. In the core `_notify` passes it through the same filter as
    `_toZone`; in `solo` `callHook` asks `Job.visitErrors` and hands to the
    zone only an error that contains a failure. `onListenerError` and
    `onUnanswered` are isolated like the rest, with one addition: an error
    thrown by the hook does not carry away the error it was called about — both
    go to the zone, the one it was called about first. A `Cancelled` thrown by
    the hook itself does not go there either. For `onUnanswered` the core does
    this, in `_handleUnanswered`, and for `solo` too: its `onUnanswered` and
    `Solo.unansweredHandler` are called bypassing `callHook`, and the throw
    reaches the core. The original error goes to the job's creation zone, the
    hook's error to the current one; an error that the hook threw back the core
    does not hand over a second time. No oracle.

## Repository layout

A monorepo. The root holds only documents for the owner and agents
(`AGENTS.md`, `docs/`), `LICENSE` and a short `README.md`. The packages are in
`packages/`:

- `packages/async_job` — the job execution core, pure Dart: job, context,
  outcomes, children, observer. No state, no queue, no rules.
- `packages/solo` — state, queue and rules on top of `async_job`, with its own
  `example/`. It re-exports `async_job` entirely, so `package:solo/solo.dart`
  remains the only import.
- `packages/flutter_solo` — the Flutter integration.
- `packages/async_job_lints` — an analyzer plugin for code on the core: eight
  core rules and their quick fixes. It does not depend on the core and
  recognizes its types by name and library; it needs `async_job` and `solo`
  only in tests. It knows nothing of `solo` but the name of the package, whose
  context declares members of `JobContext` again. `lib/plugin_api.dart` holds
  the function `registerAsyncJobLints`, the class `PluginOnTop`, through which
  the core rules ask a plugin on top about its package, and recognizers of the
  language and the core.
- `packages/solo_lints` — an analyzer plugin for code on `solo`: five
  controller rules, three for the mistakes of `packages/solo/doc/mistakes.md`
  and two for the lanes of `packages/solo/doc/lanes.md`, plus the core rules
  that it registers under its own name through `registerAsyncJobLints`. The
  recognizers of `solo` are in `lib/src/context.dart`, and
  `lib/src/solo_answers.dart` answers the core rules with them. It depends on
  `async_job_lints`, and on the core and `solo` only in tests.

Each package is self-sufficient for pub.dev: its own `pubspec.yaml`, `LICENSE`,
`README.md`, `CHANGELOG.md`, `analysis_options.yaml`.

## Module map

`packages/async_job/lib/async_job.dart` exports everything public of the core
except the engine protocol: `JobBase`, `JobContextBase` and `JobStatus` lie in
`packages/async_job/lib/engine.dart`, which exports the rest as well. An
engine — `solo` or someone else's — imports `engine.dart`; the app does not see
it. `packages/async_job/lib/src/`:

- `job_base.dart` — a library with parts (`part`): `job.dart`, `outcome.dart`,
  `job_context.dart`, `job_stream.dart`, `job_then.dart`, `envelope.dart`,
  `run_all.dart`, `observer.dart`. It holds the base `JobBase<T>` and the core
  implementations `_Job`, `_AutoJob`, `_EachJob`, `_DeferredJob`. The parts are
  needed because `JobContextBase` calls protected members of the job without
  being its subclass.
- `job.dart` — `part`: the public job contract — `Job<T>` with a factory,
  `Job.deferred` and `Job.visitErrors`, `ChildJob<T>`, `DeferredJob<T>` and
  `JobStatus`. The engine `JobBase<T>` lives separately, in `job_base.dart`.
- `outcome.dart` — `part`: `Outcome`, `Done`, `Failed`, `Cancelled` with the
  public constructors `Cancelled([description])` and `Cancelled.by`, the open
  abstract `CancelReason`, the reasons `ManualCancelReason`,
  `ParentCancelReason`, `BodyCancelReason`, `ChainCancelReason`,
  `TimeoutCancelReason` and `SiblingCancelReason`. `TimeoutCancelReason` is set
  by a job's expired deadline; its `timeout` holds the deadline itself.
  `SiblingCancelReason` is set by a `ctx.runAll` group on the branches it
  stops: when another branch ended with an error or a cancellation, or when the
  group itself met an error, for example refused to accept a branch; `cause`
  holds that error or cancellation. Reasons carry their own data, `name` is
  needed only for the log; recognition is by type. For a parent reason and for
  a child's reason that came out through the body, `cause` keeps the original
  `Cancelled`.
- `job_context.dart` — `part`: the `JobContext` interface, the extensible base
  `JobContextBase` and the core context `_CoreContext`. `child` is a factory of
  an unstarted child for code that has only a context: in `JobContextBase` it
  is `Job.deferred`, and an engine with its own children or rules overrides it.
  It starts nothing and checks nothing: `run`, `start` and `runAll` are the
  ones that refuse. The `each` method creates the child through the protected
  factory `createEachJob`, which by default takes it from `child`. The
  protected `startChild` synchronously adopts and starts a `Job` without
  observing the outcome; a job cancelled before anyone ran it is neither
  adopted nor started, and its `adoptedBy` is not asked: an engine that refuses
  one does it in its own `startChild`. It is used by `run`, `each` and the
  `runAll` group for each branch. `run` additionally waits and checks the
  parent, while `each` returns the original handle at once.
- `run_all.dart` — `part`: the group coordinator `_RunAllGroup` behind
  `runAll`. It holds each branch on two barriers so that none reaches an
  outcome before the group decides, and hands out the values in one synchronous
  step. The barriers themselves are inside `_execute` in `job_base.dart`, and
  of the group a branch knows only `_GroupHold`.
- `envelope.dart` — `part`: unpacking of `ParallelWaitError`, so that a
  cancellation that arrived inside an envelope from `[...].wait` stays a
  cancellation. The traversal is iterative, by frames; the node map is
  `Map.identity()`, because the envelope is not a `final` class, and a subclass
  with an overridden `==` would pass a nested envelope off as a cycle. A pure
  envelope decides the outcome like the cancellation it carries; an envelope
  with a real failure stays `Failed` — a failure does not hide behind a
  cancellation. The same traversal is public: `Job.visitErrors` in `job.dart`
  calls the private `_visitErrors` from here, and the unpacking for the outcome
  goes through it as well. Both error hooks go through it too. `_announce`
  calls `onError` for each failure and each cancellation of the envelope
  separately; it skips the job's own cancellation inside the envelope, since
  the outcome names it. `_verdicts` walks the envelope's failures and decides
  for each whether an answer will be asked for it, and `_askForAnswers` asks
  `onUnanswered` or the zone about each of them separately; about a
  cancellation it asks no one. `notifyError` computes the decisions before
  `_announce`, and the `JobErrorAnswer` of `onError` is that same decision:
  `_announce` finds each failure's decision by `identical`, not by its number
  in the traversal, because a second traversal of a `ParallelWaitError`
  subclass may meet different failures. A failure without a decision gets the
  value the caller passed: `later` or `never`. The core notifies through the
  private `_notifyObserver`; the public `notifyObserver` is left to the engine
  and always notifies with `later`, even after `ignoreFailure`, and does not
  mark the error announced. The outcome keeps the error as it was thrown.
- `observer.dart` — `part`: `JobObserver`. A part rather than a library of its
  own: the default body of `onUnanswered` goes to the job's creation zone
  through the private `_toZone`.
- `job_stream.dart` — `part`: the private subscription algorithm for `each`; a
  buffer of early events, sequential delivery and waiting for the handler.
- `job_then.dart` — `part`: the continuation `_ThenJob`, waiting for the source
  before running the handler and, on cancellation, before start. Two-way
  cancellation signals go through a synchronous queue without recursion over
  the length of the chain. `ChainCancelReason.cause` keeps the cancellation of
  the neighbouring link.

`packages/solo/lib/solo.dart` re-exports `package:async_job/async_job.dart` and
exports everything public of solo. Next to it,
`packages/solo/lib/listeners.dart` is a separate library with `Listeners`, a
list of listeners: `flutter_solo` takes it for `SoloSelection`, while the app
subscribes through `SoloController.addListener` and does not see it.
`packages/solo/lib/src/`:

- `solo.dart` — the base `SoloController<S>`: the state, the pump loop that
  walks the queues in order, hooks, the protected `externalSetState` and
  `publish`, `close`, `cancelAll`, its own listeners (`addListener`,
  `removeListener`). `Solo<S>` — one queue and the protected `job`,
  `enqueueJob`, `enqueue`, `collect`, `accumulate`, plus the static `observer`,
  `unansweredHandler` and `debug`. `SoloLanes<S>` — the protected `lane`,
  `lanes`, `pool` and `pools` and the printing of the set of lanes and pools.
  Here also lives the adapter `_SoloJobObserver` to the core's `JobObserver`.
  This is one library with parts (`part`): `job.dart`, `job_context.dart`,
  `lane.dart`, `queue.dart`, `accumulator.dart`, `accumulation_timing.dart`.
  The parts are needed because the core subclasses (`_SoloJob`,
  `_SoloContext`), the queue and the lanes are tied to the engine both ways: it
  calls their private members, and they call its.
- `lane.dart` — `part`: `SoloLaneId`, the identity of a lane or a pool with its
  `name`, which only they create; the public `SoloQueueOwner<S>`, `SoloLane<S>`
  and `SoloPool<S>`, the shared implementation `_SoloQueueFace` and its
  subclasses `_SoloLane` and `_SoloPool`; `_SoloLaneCore` — what the controller
  holds for each root job queue: the queue, the current job and the job whose
  start rules are being asked; `_SoloPoolCore` — the pool core with the slots
  and the keys held by running jobs. `Solo` has one such core, `SoloLanes` one
  per lane and per pool; the state, the pump, the listeners, the timers and
  closing belong to the controller.
- `job.dart` — `part`: the public `SoloJob<T>` (that is `ChildJob<T>` plus
  `isQueued`, without `start()`) and the subclass
  `_SoloJob extends JobBase<T>`: the controller, the body, the rules, the queue
  branch in cancellation, adoption and the private wrappers through which the
  engine touches the job.
- `job_context.dart` — `part`: the public `SoloContext<S, W>` on top of the
  core's `JobContext` (`state`, `stateAs`, `emit`) and the subclass
  `_SoloContext extends JobContextBase`: the checkpoint with rules, the child
  start rules, the ownership check. For `each` the callback gets a
  `SoloContext<S, W>`; the factory asks the parent's rules if the parent has
  not yet accepted cancellation, and takes the child from `child`. `child`
  creates a job of the same controller with the creator's working type and
  `keepWhile`, checking nothing. The override of `startChild` checks ownership
  for `run`, `each` and `runAll` branches; the waiting of `run` is inherited
  from the core.
- `solo_cancel_reason.dart` — a separate library: the abstract base
  `SoloCancelReason`, the classes `RulesCancelReason`, `ClosedCancelReason` and
  `DuplicateCancelReason` — the last is what a job gets when `Policy.droppable`
  dropped it as a duplicate.
- `queue.dart` — `part`: `SoloQueue` and `_SoloQueue` — a linked list where a
  job holds its place, with an index by key. It extracts the first ready job,
  skipping groups that wait on timing. `_SoloPoolQueue` is the pool queue:
  candidates by place in a `SplayTreeMap`, and jobs of busy keys wait outside
  the candidates. The readiness check calls no user rules. Extraction closes
  the membership of a still open accumulation group.
- `accumulator.dart` — `part`: `SoloAccumulator<E, T>`, `AccumulationPolicy`,
  the private `_SoloAccumulator` and `_AccumulationGroup`. Group lookup,
  folding and reentrancy protection. The list snapshot is created once, when
  the membership closes; a completed group releases the reference to its input
  data. Replacement moves the same group job, with its handle and buffer, to
  the tail of the queue and cancels nothing.
- `accumulation_timing.dart` — `part`: the immutable `AccumulationTiming` with
  debounce and throttle factories. A negative duration is forbidden, and zero
  means no delay. Timers are one-shot; the controller keeps only active timers
  and cancels them on close. The throttle state belongs to the accumulator, the
  debounce state to the individual group.
- `solo_stream.dart` — a separate library, the mixin
  `SoloStream<S> on SoloController<S>`: `stream` on top of `publish`.
- `pending.dart` — a separate library: the `sealed` `SoloPending`, what the
  controller is holding, and its variants `SoloPendingJob`, `SoloPendingQueue`,
  `SoloPendingStream` and `SoloPendingLanes` — a snapshot of each `SoloLanes`
  lane that is holding.
- `policy.dart` — a separate library, `Policy`.
- `observer.dart` — a separate library, `SoloObserver`.

`packages/solo/example/` is a separate package with a fake camera and its own
tests.

`packages/flutter_solo/lib/src/`:

- `solo_listenable.dart` — `mixin SoloListenable<S extends Object> on
  SoloController<S> implements ValueListenable<S>`: the `ValueListenable` face
  over the engine's listeners.
- `solo_builder.dart` — `SoloBuilder`, a widget that rebuilds on every state
  change of any controller, `Solo` or `SoloLanes`. Its `solo` field, the same
  fields of `SoloSelector` and `SoloListener`, and the parameter of
  `SoloSelection.from` are `SoloController<S>`.
- `solo_selector.dart` — `SoloSelector`, a widget that selects one value and
  rebuilds only when that value has changed.
- `solo_selection.dart` — `SoloSelection`, the selected value as a
  `ValueListenable` of its own, and the extension `SoloSelect` with `select`.
- `subscription.dart` — `SoloSubscription`, `SoloSubscriptions` and the
  extension `SoloListen` with `listen` on `Listenable`.

`flutter_solo.dart` re-exports `solo` entirely and everything listed above,
except `SoloSelect` and `subscription.dart`: these are provided by a separate
library, `listenable.dart`, because two extensions with the same member name on
the same framework type make every call ambiguous. The package and its example
`example/` each have their own tests.

`Job.whenCancelled(callback)` is an external synchronous cancellation
registration that passes `Cancelled` to the callback and returns a removal
function. The core announces an accepted cancellation in one pass over the
registered callbacks, in registration order. A registration after the pass is
called at once. A registration in the window before the pass — while the
cancellation descends to the children or while the body that gave up waits for
them — joins the pass after those registered earlier, and a registration from
inside the pass is called at once, before those still waiting in it. On
successful or failed completion without cancellation the registrations are
released without a call; the subscription does not observe the outcome. The
internal `ctx.onCancel` callbacks remain a separate mechanism: they require a
live context and throw when cancellation has already been accepted. Errors of
both kinds of callbacks go through `notifyError`: `onError`, then
`onUnanswered`.

## Boundaries

- The core (`async_job`) knows nothing about state, queues or rules: all of
  that lives in solo's subclasses of `JobBase` and `JobContextBase`. And solo
  does not rewrite the job lifecycle — it inherits it.
- No dependencies on Flutter in the core. Everything that needs Flutter lives
  in `flutter_solo`. Outward only reading and subscription, `ValueListenable`,
  not `ValueNotifier`: a state setter would be a hole in the ownership
  guarantee.
- The core knows the job's own deadline: `timeout` of `Job(...)`,
  `Job.deferred(...)`, `ctx.child(...)` and of the `JobBase` constructor sets a
  timer at the start of the body and, when the deadline expires before the body
  and the children are done, cancels the job with the reason
  `TimeoutCancelReason`; the deadline does not bound cleanup. The core knows
  nothing of timeouts of individual steps, of debounce, or of composing several
  controllers. A step's deadline is a child with its own deadline,
  `ctx.run(ctx.child(step, timeout: limit))`, or a `Timer` of one's own,
  cancellation handed to the operation itself, and a `join` that waits for it;
  a bare `f().timeout(...)` bounds the waiting, not the work, and fits only
  where the call has nothing to stop. Debounce is a `Timer` before the method
  call, composition is a utility on top of streams, separate from the core.
- The core does not hold job trees of arbitrary depth. There are two ceilings,
  and both come down to the stack. Starting a child runs its body until the
  first `await`, so a body that spawns a child before its first suspension
  builds the whole chain on one stack — about a thousand levels, and the crash
  comes during construction. One `await` before `ctx.run` breaks it into
  microtasks and raises the limit to the second ceiling: the cancellation
  cascade descends the tree by recursion and reaches about three thousand. The
  numbers are those of a desktop VM and machine-dependent, they follow from the
  size of the body's frame, and the second one also varies between runs. On the
  VM, a cascade that ran out of stack says “stop” to every marked job except a
  handful at the very bottom, and the error goes to whoever called `cancel`;
  only the depth below the break was not reached. Measurements and analysis of
  the options: `2026-09-15[19]-cancel-cascade-depth-report.md`. On the VM, a
  tree whose stack ran out during construction still ends after the crash:
  where the stack ran out, the core only leaves marks and throws the error on,
  and the cut-off children and groups are ended by their owner when its body
  ends, on its own stack. Design and limits:
  `2026-10-12-start-overflow-fix-design.md`. Compiled to JavaScript, such a
  chain can hang in the runtime of dart2js instead, with or without the core
  (decision 195 of `docs/settled.md`). Compiled to Wasm, a stack that runs out
  in either walk is not a Dart error, with or without the core: no `catch` and
  no zone sees it, nothing resumes the walk it cut short, the jobs on the path
  down to where the cascade ran out are not told to stop, and `done` of the
  root may never complete (the same decision).
- There is no generator API (`async*`, `yield`) in the core. If one is needed,
  it is a wrapper on top — over the same primitive as `ctx.each`: `listen`,
  `onCancel` and waiting on one `Completer`, not `await for`.
