# Settled questions

Decisions that closed review questions: what is left as is, what we do not do,
and why a particular form was chosen. Each one looks like a defect, a gap or a
debatable point, and reviewers raised many of them again: the history of the
decisions is kept by the maintainer outside this repository, and a full review
does not read it.

The reviewer of a full review reads this file. A finding that argues with a
decision from here is raised only with an argument the decision does not
contain: a new fact, a probe, a case the reason is silent about. Such a finding
is marked “repeat of decision N” and names the new argument. Without a new
argument there is no finding.

When a decision is revisited, its item is edited, and the item keeps the latest
form. Numbers are not reused. A new “leave as is” or “won't do” decision is
entered here in the same commit as the outcome in the finding's verdict. In
parentheses after an item: the date, the record where the decision was made,
and the findings that have already contested it.

## `async_job`: the job model

**1. `Job` does not implement `Future`.** The result is taken through `value`
and `done`. Calling a method without `await` is legitimate and must not trigger
the `unawaited_futures` lint, and `Job.then(ctx, value)` cannot override
`Future.then`. (2026-09-05, confirmed 2026-10-06;
`2026-09-15[17]-async-job-project-review.md`,
`2026-10-02-async-job-readme-reread-report.md`.)

**2. The core has no cancellation or progress rules; `CancelReason` is open.**
Domain rules live in the layer on top, the context is the extension point.
(2026-09-05; `2026-09-05[5]-jobs-design-review.md`.)

**3. Outcomes are compared by identity, `Done` included.** This is intended and
stated in the dartdoc of `Outcome`; a test checks the value through
`expect(await job.value, 42)`. (2026-10-14;
`2026-10-12-async-job-project-review.md`.)

**4. Cancellation beats the body's outcome.** A late cancellation overrides the
body's `Failed`; the overridden error is not lost but goes to the answer —
`onError`, then `onUnanswered` or the zone. Cleanup rests on the priority of
cancellation. (2026-09-07, 2026-10-16; `2026-09-07[7]-jobs-project-review.md`,
`2026-10-15-failure-after-cancellation-design.md`.)

**5. A declinable cancellation inside `uncancellable` is held, not declined.**
It is applied when the outer section closes; while the section is open, the job
is not marked, and `onCancel` and the cascade stay silent. Otherwise `cancel()`
would learn of the refusal only from the outcome. A non-declinable engine
cancellation wins, and the held one is then lost. `ctx.heldCancellation` shows
the held cancellation at the moment of reading; the non-declinable one is shown
by `ctx.job.isCancelled`. This is a snapshot: a cancellation may arrive after
the read, before the section closes or later, so a step saves what it has done
inside the section unconditionally, not based on the getter. (2026-09-06,
2026-09-30, 2026-10-21, 2026-10-22; `2026-09-05[4]-jobs-design.md`,
`2026-09-30-async-job-owner-answers-report.md`,
`2026-10-21-held-cancellation-design.md`; M2 of the sixth core review, M2
`2026-10-22-async-job-project-review-2.md`.)

**6. A job with `cancellable: false` can be cancelled while it has not
started.** The flag protects a body that has begun. The core does not know
whether the job will be started, and a refusal before start would leave `done`
and `cancel()` hanging forever. The paragraph about this in the section “A job
that refuses cancellation” on `cancellation.md` was written at the owner's
request. (2026-09-07, 2026-10-02; `2026-09-07[7]-jobs-project-review.md`,
`2026-10-02-cancellation-reread-report.md`.)

**7. Cascade to children only on self-cancellation.** A body that threw
`Cancelled` or let a foreign cancellation out cancels the job the same way an
external cancellation does: cascade to the children, `ctx.onCancel`,
`whenCancelled` at the moment of the throw. A body that failed with an error
leaves the children to finish their work. (2026-09-07, 2026-10-01;
`2026-09-07[7]-jobs-project-review.md`,
`2026-10-01-self-give-up-callbacks-report.md`.)

**8. Cancellation in a `then` chain goes both ways.** A continuation cancels
its source, and a cancellation of the source reaches its continuations. A
continuation is not a child: it is a root job, not a `ChildJob`. A continuation
belongs to its caller: the engine observer and the `solo` hooks do not hear it.
A job has one continuation; branches — item 67. (2026-09-10, 2026-09-12,
2026-09-30, 2026-10-20; `2026-09-10[2]-job-then-report.md`,
`2026-09-12[7]-chain-vs-child-report.md`,
`2026-09-29-solo-then-observer-report.md`.)

**67. A job is continued once; branches go through `shared()`.** A second
`then` throws `StateError` before anything is created: a continuation asks its
source for cancellation, and the source does not know how many continuations
wait for it, so a branch that leaves would cancel the rest. A `shared()` handle
ends with the source's outcome and does not reach the source: its cancellation
stops at the handle, and cancelling all handles does not cancel the source.
When the source accepts a cancellation, the handle gets `Cancelled(chain)`
without waiting for the source's cleanup. A handle is not a child; `ctx.run`
does not take it. A failure of the source carried by several handles is
answered once. (2026-10-20; `2026-10-20-async-job-project-review.md`, M4,
`2026-10-20-api-0-3-0-design.md`.)

**9. `await job.cancel()` from the job's own body does not return.**
`await job.done` and `await job.value` from the job's own body give the same
deadlock; the core does not know where the call comes from, and a `StateError`
would also forbid the working call without `await`. This is stated in the
dartdoc and in the introduction of `cancellation.md`, next to how a body
cancels itself. (2026-10-20; `2026-10-20-async-job-project-review.md`, L5;
`2026-11-06-async-job-1-0-1-docs-review.md`, A4.)

**10. A job deadline is cooperative cancellation, not an error.** A `timeout`
parameter on the constructor, counted from the start of the body, reason
`TimeoutCancelReason`; there is no `TimeoutException`. A step has no deadline
of its own: a step with a deadline is a child with a deadline. Cancellation of
the job reaches this child by cascade, so a call that must be awaited in full,
but with a bound, is `ctx.join(() => call().timeout(d))`, section “A call that
may not come back” on `time.md`; its `TimeoutException` is a Dart error, not a
core deadline. (2026-10-06, 2026-11-18; `2026-10-06-job-timeout-design.md`,
`2026-11-18-core-bounds-probe-report.md`.)

**11. Tree depth is limited by the stack.** The cascade is wrapped in
`try`/`finally`; the build and cancellation ceilings are recorded on
`children.md`. There is no iterative traversal: the build ceiling is lower than
the cascade ceiling, and a traversal does not raise it. There is no depth limit
on `ctx.run`: it would be an arbitrary number and new public behaviour.
Overflow at the bottom of a foreign stack and the core's growing lists cannot
be reproduced under the VM. The window of the first `await` at the bottom of
the stack waits for Dart SDK issue #64584; the core is not touched. A `solo`
call's claim on the tree the call cancels is taken by the loop and released by
`release` in `finally`: a cascade overflow under `close` or `cancelAll` leaves
no jobs claimed by the call and does not prevent cancelling the other roots,
and the cascade itself overflows as before. (2026-09-15, 2026-10-12,
2026-10-14, 2026-12-02; `2026-09-15[19]-cancel-cascade-depth-report.md`,
`2026-10-12-start-overflow-fix-design.md`,
`2026-10-12-async-job-project-review.md`,
`2026-12-02-solo-debug-line-nested-claims-report.md`,
`2026-12-02-solo-call-claims-report.md`.)

**12. A job or a continuation that returned a `Job.deferred` nobody started
fails with `ArgumentError` only when its type is `void`.** `Job<Object?>`,
`dynamic` and other types keep the job as a value: a wider check would change
the behaviour of legitimate code. A job from `Job(...)` and an engine job start
on their own and pass. The `each` handler follows the same rule. (2026-10-14,
2026-10-20; `2026-10-12-async-job-project-review.md`,
`2026-10-20-async-job-project-review.md`, M2.)

## `async_job`: errors, observers, debugging

**13. The body is not forked into its own zone; background work is
`ctx.unattended`.** The error zone boundary works both ways: a future created
outside and failing inside would hang the body. The name `unattended` pairs
with `uncancellable`; `detach` promises a break that does not exist. A
synchronous throw of the action takes the same route as an asynchronous one.
(2026-09-08; `2026-09-08[4]-detached-design.md`.)

**14. The engine's error routes do not hand `Cancelled` to the zone.** The
filter sits in the core on the route without an observer, in the default
`onUnanswered` and in `reportToZone`: a cancellation is somebody's decision,
not a failure. `Cancelled` thrown by a hook of a job, of a controller or of
`SoloObserver` does not go to the zone. The exceptions to this are not engine
routes: a `Failed` built around a cancellation, an unawaited `ctx.abandonable`
future that Dart hands to the zone, and the debug channel, item 25.
(2026-09-08, 2026-10-12; `2026-09-08[10]-zone-cancelled-report.md`,
`2026-10-04-solo-errors-reread-report.md`.)

**15. An unobserved `Failed` goes to the answer, like errors the outcome does
not carry.** The answer comes from `onUnanswered` of an observer with
`JobAnswerer`; without one, and by default, the failure goes to the zone where
the job was created — this is what Dart does with an unhandled `Future` error.
The core decides on a microtask after the end and sets the mark before the
call: a continuation attached later carries the failure on, but it is not
answered a second time. A `Failed` made from a cancellation goes to the zone
past the answer: `onUnanswered` does not see cancellations, and the outcome
must reach someone. A `ParallelWaitError` is answered per failure. A failure is
silenced by `ignoreFailure()`, and in `solo` also by the `isExpectedError`
predicate, item 44. (2026-09-03, 2026-10-20, 2026-10-28;
`2026-09-02[1]-solo-design.md`, `2026-10-20-async-job-project-review.md`, L21,
`2026-10-20-solo-project-review.md`, M7, `2026-10-20-api-0-3-0-design.md`,
`2026-10-28-if-failed-answer-design.md`.)

**92. A failure is observed by reading `done` or `value`, not by a separate
call.** That way `await job.done` observes by itself, without a second line. A
read in the debugger's watches or in `print` observes too; the dartdoc of both
getters says so, and so does the table on `outcomes.md`. (2026-10-21;
`2026-10-21-async-job-project-review.md`, L2.)

**16. `onError` notifies, `onUnanswered` answers.** Without an answerer the
error goes to the creation zone: silence is the listener's choice. Only an
observer with the `JobAnswerer` mixin answers: at runtime one cannot tell
whether `onUnanswered` is overridden, and the type makes the answer visible. A
class with `onUnanswered` but without `JobAnswerer` silently does not answer —
this is an accepted cost. Several observers — `JobObserver.all`; a second
answering one — `ArgumentError`. (2026-09-25, 2026-10-01;
`2026-09-25-core-error-hook-split-report.md`,
`2026-10-01-multi-observer-design.md`.)

**17. There is no ready-made observer “for the app”.** One `onUnanswered`
closes the path to the zone, for an unobserved `Failed` too, item 15, but a
class is not needed: reporting each error exactly once takes the four lines of
the recipe “Reporting each error once” on `errors.md`, a class would not
shorten them, and the app needs `runZonedGuarded` for errors outside jobs.
(2026-10-20; `2026-10-20-async-job-project-review.md`, L21;
`2026-10-20-api-0-3-0-design.md`.)

**18. A shared observer hears one error on every job it passed through.**
`onError` means “the job failed”, and the parent's line in the log is truthful.
Filtering by `identical` is in the dartdoc of `onError` and on `errors.md`, in
“Where each error goes”. (2026-10-20; `2026-10-20-async-job-project-review.md`,
M6.) An `Expando` from the same advice does not accept an error that is a
string, a number, a boolean or a record, and throws on it; the advice says what
to do with those: count them on each call, they have no identity of their own.
This does not change the decision. (2026-10-21;
`2026-10-21-async-job-project-review-2.md`, L5.)

**19. A body failure of a job that ended `Cancelled` always goes to the
answer.** The noise is removed by the static filter `Job.isCancellationError`.
It is asked only about failures of a job that accepted a cancellation, and it
changes the route, not the outcome: otherwise it would silence real faults.
(2026-10-16; `2026-10-15-failure-after-cancellation-design.md`.)

**20. `Job.debug` and `Job.isCancellationError` are global static fields.**
Both are documented as global; several observers are combined by
`JobObserver.all`; resetting in `tearDown` is described on `testing.md`.
(2026-10-19; `2026-10-17-async-job-project-review.md`; raised as L6 2026-10-17,
L7 2026-10-20.)

**21. `Cancelled` stays `implements Exception`.** Removing it is a breaking
change, and `Exception` has had no separate justification since the design. The
owner chose documentation: the dartdoc of `Cancelled` says that `on Object`, an
untyped `catch` and `on Exception` catch a cancellation alike, and that a
branch that handles a failure opens with `ctx.check()`. (2026-10-19;
`2026-10-17-async-job-project-review.md`, M10.)

**22. The core walks `ParallelWaitError` itself.** `onError` and `onUnanswered`
are called per failure, and `Cancelled` does not reach the answer; the outcome,
`ifFailed` and `catch` get the error as it was thrown. Therefore
`Job.visitErrors` is public: it is a static member of `Job`, an unpacking
rather than an “is this a cancellation?” predicate, without `failuresOf` and
without early termination. (2026-10-01, 2026-10-07;
`2026-10-01-visit-errors-design.md`, `2026-10-07-unanswered-walk-report.md`.)

**23. The core remembers declared errors by identity.** A finished job holds a
value-like error — a string, a number, a `bool`, a record — until its own end.
The engine may pass the same failure to `finish` of a job that has already
ended, and a released entry would give a second `onError` and the zone a second
time: a rare leak would be traded for a rare double report. (2026-09-29,
2026-10-19; `2026-09-28-architecture-doc-report.md`,
`2026-10-17-async-job-project-review.md`.)

**24. `onLog` takes `Object?`; the core builds no strings.** (2026-09-09;
`2026-09-08[14]-jobs-readme-review.md`.)

**25. The `Job.debug` debug channel may hand a thrown `Cancelled` to the
zone.** The core was not touched; the promise was narrowed in the dartdoc of
`JobObserver` and on two pages: about the hook on `observing.md`, about the
cancellation that Dart hands to the zone on `errors.md`. The line “handed its
value over” is printed after the outcome. (2026-10-02, 2026-10-12;
`2026-10-02-observing-reread-report.md`,
`2026-10-12-async-job-project-review.md`.)

**26. Slow cancellation is diagnosed by a recipe, not by a core hook.** The
recipe “Why cancellation was slow” on `diagnostics.md` of `solo`: a breaking
change would have bought a convenience worth five lines of user code.
(2026-09-12; `2026-09-12[1]-cancel-delay-report.md`.)

**68. `Job.debug` names a value the job ended `Done` without.** The line is
printed when the cleanup stack still holds a `discard` entry with a value not
identical to the result. It says “unless it is inside the result”, not
“leaked”: a value inside the result (`return (db, rows)`) also produces the
line, and the core cannot tell it apart. Behaviour does not change; without
`Job.debug` there is no line. (2026-10-20;
`2026-10-20-async-job-project-review.md`, M5,
`2026-10-20-api-0-3-0-design.md`.)

**146. There is no separate method that only declares a job observed.** A job
is made observed by `done`, `value`, `ignoreFailure()`, `then` and the `shared`
handle, and each of them has a receiver of the failure: the outcome for the
reader, the failure further down the chain, or an explicitly stated “not
needed”. A method like `observe()` would remove the responsibility for the
failure and give it to nobody: if `done` is not read later, only `onError`
hears the failure, so it is `ignoreFailure()` under a name that promises the
opposite. The window between the constructor and a late read is closed by
`final outcome = job.done;` — the same mark together with the outcome. A
forgotten line is caught by the `outcome_after_await` rule from
`async_job_lints`, not by a method; there is no demand for the method (decision
131). The owner accepted the cost of an early read in a job body too: if the
body exits before it awaits the outcome — by an exception, `return` or a
cancellation at a checkpoint — nobody hears the failure, and in a body a
cancellation is an ordinary exit. The rule's README names this cost and
advises, in a body, `ctx.run`, whose failure the parent answers for, or reading
the outcome in `finally`. (2026-11-06; the owner's question about the paragraph
on an early `done` in `2026-11-05-one-zero-announcement-draft.md`; the cost in
a body — the owner's answer “ok” to question 3 of
`2026-11-09-done-lints-design.md`, 2026-11-09.)

## `async_job`: children, groups, cleanup

**27. `ctx.runAll` waits for all branches, and a group whose branches share a
lock through `dispose` hangs.** The core does not change: the hang and the two
ways out — the lock in a child of the branch, or `[...].wait` — are named in
the dartdoc of `runAll`, on `groups.md`, section “Branches that wait for each
other”, and in a paragraph on `cleanup.md`. Only holding the branch closes,
through `discard`, the value of a branch that ended `Done` before a sibling
failed. A branch may not wait for a sibling: that is always a cycle. The core
fix went through six review rounds and did not converge. (2026-09-14,
2026-09-27, confirmed 2026-10-19; `2026-09-26-async-job-project-review.md`,
`2026-10-17-async-job-project-review.md`; raised as H1 2026-09-26, M11
2026-10-17, L9 2026-10-20.)

**28. `runAll`: the name, the input, no group `cleanUp`.** The name pairs with
`ctx.run`. The input is `Iterable<ChildJob<T>>`, as for `Future.wait`. Branches
have different types, and a group cleaner would start by unpacking an envelope;
each branch closes its own resources itself and hands ownership to nobody.
There is no tuple form and no concurrency limit. `[...].wait` waits for all
branches and does not stop the siblings. (2026-09-14;
`2026-09-14[10]-eager-parallel-run-design.md`,
`2026-09-14[4]-parallel-wait-cancellation-design.md`.)

**29. A `runAll` branch whose value the group has already handed over declines
any cancellation, including the parent's cascade and the rules.** A rejected
`Job.deferred` stays unstarted; `onCancel` from an `onCancel` callback throws
`Cancelled` — both are covered by the contract in the dartdoc. (2026-10-17;
`2026-10-17-async-job-code-fixes-report.md`,
`2026-10-17-async-job-doc-fixes-report.md`.)

**30. `ctx.run` and `ctx.runAll` take `ChildJob<T>`, not `DeferredJob<T>`.**
`DeferredJob` in the signature did not fit `solo`: a controller job
deliberately has no public `start()`. `JobContextBase.startChild` takes any
`Job`; the runtime refusals stayed there. `ctx.run` returns `Future<T>` and
checks for cancellation inside. (2026-09-10, 2026-10-19;
`2026-09-10[15]-context-run-report.md`,
`2026-10-17-async-job-project-review.md`.)

**31. A resource passed on is registered by the receiver.** There is no
transfer of ownership together with the value: it would invert the rule “a
registration is decided by the outcome of whoever made it”. Instead there is
`ctx.run(child, dispose:, discard:)` and a recipe with diagnostics.
(2026-09-15; `2026-09-15[8]-cleanup-registers-on-arrival-report.md`,
`2026-09-15[13]-run-registers-on-arrival-report.md`.)

**32. Cleanup: no timeout, no outcome parameter, no `JobStatus` of its own.** A
cleaner is short and unconditional, and there is nothing to stop it with; it
learns the outcome through `ctx.job.isCancelled`. The cleanup phase is named by
the protected `isDisposing`, not by a value of the public `JobStatus`. `join`
has no `disown` parameter: removal is done by a separate `ctx.disown`, one top
entry per call. (2026-09-07; `2026-09-07[1]-dispose-design.md`,
`2026-09-07[2]-dispose-design-review.md`.)

**33. Context reads in cleanup throw `StateError`; after the body ends, the
rules do not cancel the job.** The rules, `state`, `stateAs` and `emit` are
members of `solo`. `check`, `state` and `stateAs` throw in cleanup, as `emit`
does: reading state in the cleaner of a successful job flipped the outcome to
`Cancelled(rules)`. `check()` in the cleanup of a job that was cancelled gives
`Cancelled`, and in the cleanup of a job nobody cancelled it still gives
`StateError`. (2026-09-07, 2026-10-17;
`2026-09-07[3]-dispose-addendum-review.md`,
`2026-10-17-async-job-project-review.md`; raised as L6 2026-10-20.)

**34. `finish` on a running job does not unwind the cleanup stack.** This is
the engine contract. (2026-09-30; `docs/handoff.md` of that day,
`2026-10-17-async-job-project-review.md`, L11.)

**35. Handing a resource over in `solo` is the synchronous triple `check()` →
`disown` → `emit`, not an `uncancellable` section.** The section does not hold
the cancellation on which `emit` throws after the write. (2026-09-07;
`2026-09-07[3]-dispose-addendum-review.md`.)

**36. `each` keeps its own buffer of early events; `onData` is `FutureOr`.**
`asyncMap` and `StreamIterator` silently lose events when they subscribe from
inside their own `listen`. `each` waits for the handler: the order of events is
preserved. A source that cancelled the job from its `onCancel` gives the body
`Cancelled`. (2026-09-07, 2026-09-08; `2026-09-07[8]-jobs-fixes-review.md`,
`2026-09-07[11]-jobs-each-review.md`.)

**37. `each` does not wait for the subscription's `cancel()`, while `await for`
does.** The code did not change: the difference is stated in a sentence on
`streams.md`, where `await for` waits for the `cancel()` future, and its
failure is thrown by the loop itself. (2026-10-17;
`2026-10-17-async-job-project-review.md`, L7.)

**38. An accumulator window started from `ctx.unattended` work holds the job
until its timer fires.** Unfinished work holds the job, as the dartdoc of
`unattended` promises; this is not a leak. (2026-10-13;
`2026-10-13-unattended-done-retention-report.md`.)

**69. A child the body does not await is started by `ctx.start`.** It has no
future, and there is no unawaited `Cancelled` in the zone. The parent waits for
the child and cancels it by cascade, as with `ctx.run`. A failure whose outcome
nobody observed follows the general rule, item 15; a cancellation goes nowhere.
A domain rule that threw ends the child `Failed` and throws from `start`: the
error is with the caller. `start` of the `solo` context is the same method; it
has no code of its own. (2026-10-20; `2026-10-20-async-job-project-review.md`,
L4, `2026-10-20-api-0-3-0-design.md`.)

**100. A refusal of `ctx.runAll` leaves the handles untouched, the valid ones
too.** A refusal with `ArgumentError` or `StateError` before start is a
programmer error, and the body has already received it. A handle stays with the
code that created it, as with `ctx.run` and `Solo.enqueueJob`: it can be
started or cancelled, and a retry without a duplicate works. The handles after
the one the engine refused stay the same way. Probes showed that cancelling the
valid handles on a refusal is expensive: a retry after a refusal gets
`StateError`, `runAll` diverges from `run`, an honest cancellation needs a new
reason in the API, the cancellation hits a handle that waits to be started
elsewhere, and it still does not close the handle of a generator that threw
midway. What the handles can expect is stated in the dartdoc of `runAll` and in
“When `ctx.run` refuses a child” of `children.md`. (2026-10-21;
`2026-10-21-async-job-project-review-3.md`, L2.)

**166. A manual `finish` does not stop an unwinding already in progress.**
`finish` itself unwinds nothing, but a job whose cleanup stack is already
unwinding when the engine calls `finish` from cleanup or while the cleanup is
awaited completes the pass it started: the remaining registrations run after
`onFinish` and decide on `discard` by the body's outcome. A `runAll` branch
finished by hand at the barrier between passes makes no further pass and throws
the rest away: the barrier waits for the siblings, and a finished branch has
nothing to wait for. Stopping the pass would leave open what the body opened,
and the engine cannot reach the stack; a prototype of stopping broke four tests
that pinned the current order. The `solo` engine does not reach this case: by
hand it finishes only jobs whose body has not begun. The rule is described in
“Finishing a job by hand” of `extending.md`. (2026-11-26;
`2026-11-26-core-exhaustive-explorer-report.md`, section “Manual finish in the
middle of unwinding”.)

**167. The holder of a call the body abandoned gets the value already released
on a finished job.** This holds for `abandonable` and `join`, after a normal
end of the job and after a manual `finish`; the body and `unattended` work that
await the call get `StateError`. A job that accepted a cancellation is not this
case: an `abandonable` call whose action was still running ended with the
cancellation, under a manual `finish` too, and the value goes only to release
(2026-12-08, `2026-12-08-abandonable-hand-finish-report.md`). Giving the holder
the same `StateError` would mean sending an error to the zone for an abandoned
`join` or `pause` nobody listens to: the prototype broke three tests that
pinned silence there, and it is a change of documented behaviour. The
documentation already says not to abandon a call that hands out a resource. The
rule is described under the table “A value that comes late” of
`cleanup-rules.md`. (2026-11-27; `2026-11-26-core-explorer-domain-report.md`,
section “Third order: the probe”.)

## `async_job`: surface and names

**39. The protected surface grows only when a need is shown.** There are no
`owner` and `parent` getters for subclasses; `isDisposing` is not moved into
the public `Job`; `addCleanup`, `addCancelCallback`,
`enter`/`leaveUncancellable` and `throwIfUnattended` stay protected: the engine
builds the context members from them. Adding a protected member later is a
non-breaking change. (2026-09-07, 2026-09-08, 2026-09-30;
`2026-09-07[7]-jobs-project-review.md`, `2026-09-07[11]-jobs-each-review.md`,
`2026-09-30-async-job-owner-answers-report.md`.)

**40. The public contract of a job lives in `lib/src/job.dart`; the reasoning
stays in the code next to the lines it explains.** It is not moved to
`docs/architecture.md`, and the large `job_base.dart` follows from this.
(2026-10-19; `2026-10-17-async-job-project-review.md`, L8.)

**41. The words “core” and “engine” and the file `engine.dart`.** “Core” is the
core, “engine” is the layer on top of it; the library stays `engine.dart`. The
package is called `async_job`. (2026-09-19, 2026-09-28;
`2026-09-28-async-job-vocabulary-report.md`.)

**42. `ctx.wait` is renamed to `ctx.abandonable`, the alias is removed in
1.0.0; `join` stays.** `Future.wait` waits until the end, while `ctx.wait`
abandons the wait on cancellation. `waitUnlessCancelled` is too long. The alias
lived from 0.3.0 because `ctx.wait` stood in almost every body, and it outlived
the promised term of one release; the owner removed it in the nearest breaking
release, 1.0.0. The `solo_lints` rules remember `wait`: the plugin also serves
users of core 0.x, and on 1.0 the name matches nothing. `Job.ignore()` became
`Job.ignoreFailure()` at once, without an alias: it was confused with
`Future.ignore()`. (2026-10-05, 2026-10-07, 2026-10-30;
`2026-10-05-ctx-abandonable-design.md`,
`2026-10-07-ignore-failure-rename-report.md`, `2026-10-30-one-zero-report.md`.)

**43. A pause in a body is `ctx.pause`, a member of `JobContext`.**
`ctx.abandonable(() => Future.delayed(...))` is hard to think of. `Job.each` is
a root job from a stream. (2026-10-03; `2026-10-03-ctx-pause-design.md`,
`2026-10-03-job-each-design.md`.)

**112. `ctx.child` has no `cancellable:`.** A deadline requires a cancellable
child, and the request needs exactly that. A step with a deadline that the
parent's cancellation does not interrupt is `ctx.uncancellable` around
`ctx.run(ctx.child(step, timeout: d))`: the section holds the parent's
cancellation but does not decline the cancellation of the child itself, so it
is not a replacement for `cancellable: false`. Under `solo` rules this recipe
does not hold: a cancellation by the rules cannot be declined (decisions 5 and
50), the section does not hold it, and the cascade reaches the child. A step
that must survive it and still have a bound is
`ctx.join(() => call().timeout(d))`. The parameter can be added as separate
work when a case appears. (2026-10-27, 2026-11-18;
`2026-10-27-ctx-child-design.md`, “What will not be”;
`2026-11-18-core-bounds-probe-report.md`.)

**113. `ctx.child` takes no engine parameters and checks nothing at creation.**
This is the common denominator of all engines: `keepWhile:`, `canStart:` and
the rest the engine gives to its own `job(...)`. `each` checks, because it
returns an already started child, while `child` starts nothing: refusals stay
with `run`, `start` and `runAll`. (2026-10-27;
`2026-10-27-ctx-child-design.md`, “What will not be”.)

**114. A child of `ctx.child` can be passed to another job of the same
engine.** The rules are chosen by the context that made the child, and the
parent becomes the job that started it; in `solo` the creator's rules are built
into the body's type through `W`. A ban would be a new `ChildJob` rule that no
case of the request requires. (2026-10-27; `2026-10-27-ctx-child-design.md`, О2
and К2.)

**115. `createEachJob` stays next to `ctx.child`.** By default it takes the
child from `child`, but `solo` checks the parent's rules in it after the core's
refusals (`unattended`, end of the body) and before the child starts, and the
core's `_checkCanRun` is private; the `child` factory does not give this spot.
(2026-10-27; `2026-10-27-ctx-child-design.md`, “API”, and the answer to open
question 2.)

**128. The engine protocol is outside the semver promise.** Since 1.0.0
`JobBase`, `JobContextBase`, `JobStatus` and their protected members from
`package:async_job/engine.dart` may change in a minor release of the core, with
an “Engine protocol” section in the changelog. The protocol broke in 0.3.0,
0.4.0 and 0.5.0, and there are two engines on it, both our own: `solo` and
scopo. Under the full promise each change to it would cost a major of the core,
`solo` and `flutter_solo`. The price of the decision: an engine holds the core
within one minor and is released with each minor of the core. (2026-10-30;
`2026-10-30-one-zero-report.md`, `2026-10-30-prospects-review.md`, Opus F3.)

**130. We do not put `base` on `Job`, `JobContext` and `SoloContext`.** The
modifier would forbid `implements` outside the core library, and with it mocks:
a mock of the form `class MockJob extends Mock implements Job`, as it is
written with mocktail, and `MockedEngineJob implements JobBase` in the core
test `packages/async_job/test/unanswered_test.dart`. A fake would remain
possible only through `extends JobBase` and would carry the real engine state,
and `JobBase` and each of its subclasses outside the core — the `solo` and
scopo engines, users' fakes — would have to become `base`, `final` or `sealed`.
The README caveat breaks only a hand-written fake and only on a new member;
`base` breaks all mocks at once. Whether a new member comes out in a minor is
settled by decision 134. (2026-10-31; `2026-10-30-prospects-review.md`, Fable
F6, “What I propose to the owner”, item 6; `2026-10-31-dont-do-report.md`, M1.)

**134. A new member of a class that is extended, and of an interface that is
implemented for a mock, comes out in a minor, not a major.** These are `Solo`,
the observers, `SoloListenable`, `Job`, `JobContext` and `SoloContext`;
`JobBase` is the engine protocol and is outside the promise, decision 128.
Strictly by semver such a member breaks a subclass member of the same name and
a hand-written fake, but otherwise almost any addition to `Solo` or a context
would become a major. A mock through `noSuchMethod`, as with mocktail, does not
break from a new member, and a minor names the new members in `CHANGELOG.md`:
this is what the caveat of the README “Versions” section and the versioning
rule in `docs/conventions.md` promise. The owner's decision of 2026-10-31:
“minor”. (2026-10-31; `2026-10-30-one-zero-report.md`, “Where it diverged from
the proposal”.)

**135. `Cancelled.by` keeps the `started` parameter.** The engine needs it on
the `JobBase.finish` path, while on the `cancelWith` path the core sets it
itself, and the dartdoc of `Cancelled.by` says so. A separate constructor for
the engine is a breaking change to the core and `solo` for the sake of a
parameter that does the user no harm. (2026-10-31;
`2026-10-31-async-job-project-review.md`, B2.)

**136. `Job.each` and `ctx.each` have no `timeout`.** An optional parameter
comes out in a minor, and by decision 131 it waits for demand. (2026-10-31;
`2026-10-31-async-job-project-review.md`, B3.)

**137. A negative pause counts as zero and does not throw.** `ctx.pause` hands
the duration to `Timer`, which counts it the same way; the dartdoc of `pause`
has said so since 0.x, and `time.md` since 1.0. An `ArgumentError`, as with
`timeout`, would change documented behavior without a user complaint.
(2026-10-31; `2026-10-31-async-job-project-review.md`, C1, D2.)

**138. The README does not recommend `unawaited_futures`.** `job.cancel()`
without `await` is legitimate: a caller that does not need the end of cleanup
does not await it, just like a call to a method that returned a `Job`, by
decision 1. (2026-10-31; `2026-10-31-async-job-project-review.md`, A2.)

**164. `onCancel` on `ctx.join` came with a minor of the core;
`Job.isCancellationError` stayed.** A request that can be aborted was assembled
from three parts: `ctx.join`, `ctx.onCancel(req.abort)` and
`Job.isCancellationError`, which names the error after the abort a
cancellation. The parameter is a new member of the `JobContext` interface, a
minor of `async_job`, followed by a release of scopo and `flutter_solo`, and no
minor was made for it alone. In `async_job` 1.1.0, which was needed for
`JobContextBase.childRefusal`, `join(..., onCancel: req.abort)` assembles
`join` and `onCancel` into one call, and the callback lives only while `action`
runs. `Job.isCancellationError` stays even with the parameter: `join` throws
the error of the aborted call as is, and it is `Job.isCancellationError` that
names it a cancellation. (2026-11-19; the owner's word after going through the
deferred decisions; `2026-11-12-solo-project-review.md`, P1 Fable; decision 131
too. Revised 2026-12-06 by the owner's word “take onCancel into ctx.join”,
`2026-12-06-join-on-cancel-design.md`.)

## `solo`

**44. `ifFailed` does not count as observing the outcome, and an expected
failure is told apart from a bug by the application's answerer or by the job
itself, by naming the type.** `ifFailed` turns a failure into state and does
not tell a bug from an expected error, so it does not count as observation, and
there is no “state is a sufficient answer” flag. An unobserved `Failed` goes
through `onUnanswered`, in `solo` through `unansweredHandler`, and the default
answer hands it to the zone where the job was created, item 15. The application
decides in one place, by the error type, what is a crash and what is not. The
job decides itself when it has named its expected errors with the
`isExpectedError` predicate: a named error is heard by `onError` with `never`,
and no answer is asked for it; a bug next to it goes to the answerer, as
before. A `Failed` around `Cancelled` reaches the zone bypassing the answer.
The change is breaking and is named so in the CHANGELOG. The owner revised the
decision on 2026-10-20 over M7 and on 2026-10-28 over the backlog entry “Make
`ifFailed` answering”. (2026-10-12, 2026-10-20, 2026-10-28;
`2026-10-12-solo-project-review.md`, M3, `2026-10-20-solo-project-review.md`,
M7, `2026-10-28-if-failed-answer-design.md`; raised as M3 on 2026-10-12, M7 on
2026-10-20.)

**45. The Save button in the `flutter_solo` README and `player.setVolume(0.4);`
in the `solo` README discard the `Job` on purpose.** `save` has no `ifFailed`,
the zone is a legitimate place for its failure, and `ignoreFailure()` would
make the failure silent. (2026-10-19; `2026-10-17-solo-project-review.md`;
raised as M1 on 2026-10-12, M4 on 2026-10-17.)

**46. `job`, `enqueueJob`, `enqueue`, `collect` and `accumulate` are
protected.** Operations are the controller's own methods. A domain method
declares `Job<T>`, and `SoloJob<T>` is only for whoever reads `isQueued`, and
for a method that makes a child for `ctx.run`: `ctx.run` takes `ChildJob<T>`,
and `Job<T>` is not one. `hasListeners` is protected, as in `ChangeNotifier`.
`@protected` is also on `SoloStream.publish` and on the seven hooks the engine
calls: `onStart`, `onFinish`, `onError`, `onUnanswered`, `onLog`, `onChange`,
`onClose`; a hook is a subclass extension point, not caller API. Document
snippets that override a hook do not repeat `@protected`: on an override in an
application it catches nobody's mistake, and the examples would get noisier. In
`SoloLanes`, `lane` and `lanes` are protected, while the members of the lane
object `SoloLane` are public: the `@protected` protection is replaced by the
private field in which the controller holds the lane, and whoever got the lane
object puts jobs into it. (2026-09-19, 2026-10-03, 2026-10-07, 2026-10-21,
2026-11-11; `2026-10-21-solo-project-review.md`, M1;
`2026-09-19-solo-project-review.md`, `2026-10-03-solo-state-reread-report.md`,
`2026-10-03-solo-jobs-reread-report.md`, `2026-10-20-solo-project-review.md`,
L1; `2026-11-10-solo-lanes-design.md`.)

**47. `Solo` is an abstract class, not `base`, without a stream.** The stream
is the `SoloStream` mixin, an asynchronous `broadcast()`: a synchronous one
would throw `Bad state` on `add` from a listener. There is no `StreamSolo`
alias: `SoloStream` and `StreamSolo` would differ only in word order. `base`
would force everyone to declare a subclass `base` or `final`. The README opens
with `addListener`. (2026-09-02, 2026-09-15, 2026-09-16;
`2026-09-02[1]-solo-design.md`, `2026-09-15[14]-solo-stream-mixin-design.md`.)

**48. The state getter is `currentState`, not `state`.** Otherwise `state`
instead of `ctx.state` in a body would compile silently. (2026-09-12;
`2026-09-12[3]-current-state-rename-report.md`.)

**49. `externalSetState` is only for an external source and throws `StateError`
after the end of closing.** There will be no second method next to it. State
does not move after closing; the sign is `isFinished`. (2026-09-10, 2026-09-13,
2026-10-01; `2026-09-10[23]-discard-state-proposal-report.md`,
`2026-09-13[10]-closed-state-freeze-design.md`.)

**50. A policy governs only the queue of root jobs.** In `SoloLanes`, only the
queue of its own lane or pool: `droppable`, `keepLatest` and `restart` look for
the key in the lane or pool that queues the job, and `restart` cancels the
running job of that key in its own lane or pool, not in another one. Of the
declinable cancellations, `cancellable: false` in `solo` is bypassed only by
`close()` and by `force: true` on `remove`, `removeWhere`, `clear` and
`cancelAll`, and only for a job that has not started. The `W` and `keepWhile`
rules cannot be declined and cancel such a job even while it runs. A job that
`job` made and `enqueueJob` did not queue is not held by the flag. (2026-09-09,
2026-09-19, 2026-10-21, 2026-11-11; `2026-09-09[6]-vs-bloc-review.md`,
`2026-09-19-solo-project-review.md`; the `force` list aligned with the code —
`2026-10-21-core-readability-wave-plan.md`, M7; lanes —
`2026-11-10-solo-lanes-design.md`; pools — `2026-11-27-solo-pool-design.md`.)

**51. A duplicate dropped by `Policy.droppable` ends with
`DuplicateCancelReason`.** There is no separate “was my job dropped” API: the
recipe `job` + `enqueueJob` + `identical` is on `jobs.md`. (2026-10-01;
`2026-10-01-duplicate-reason-report.md`.)

**52. `SoloQueue` keeps `length`, `isEmpty` and `isNotEmpty`; only `lastWhere`
is removed.** (2026-09-19; `2026-09-19-solo-project-review.md`.)

**53. Accumulator: plain debounce and throttle.** There is no `maxWait`; a
waiting group lets a ready one pass in `Solo` and in lanes. In a pool it holds
the ready jobs of its key behind it: the order of a key is strict, otherwise
removing a like would go out before the delayed group with the like (the
owner's word of 2026-11-27). The `startAtOnce` default is `true`, as with
`throttle` in stream_transform and rxdart; `throttle(startAtOnce: false)` and
`AccumulationPolicy.replace` stay; `replace` is `join` plus moving the group to
the tail, without cancellation. (2026-09-10, 2026-09-14, 2026-09-19,
2026-10-09; `2026-09-10[12]-accumulation-timing-design.md`,
`2026-09-19-solo-project-review.md`,
`2026-09-14[20]-accumulation-rules-design.md`,
`2026-10-04-solo-accumulation-reread-report.md`; pools —
`2026-11-27-solo-pool-design.md`.)

**54. `await` of the controller's own method from a body is a permanent
deadlock; the page and a `Solo.debug` line speak of it.** Catching it in
`enqueueJob` was not done. In `SoloLanes` the deadlock is within one lane or
pool: a job of another lane or pool is driven by that one's pump. In its own
pool a job of its own key waits forever at once, and one of another key or
without a key does so when all slots are taken by such waits, so
`await_own_queue` reports a wait on its own pool for any key. `await_own_queue`
names a wait on its own lane where the lane is visible: in a call on a lane
field or in the body of a method that queues the job; and it stays silent where
the lane is not visible. The lane of a child, of a handler of `each` and of a
`job(...)` started in the job of a body is the lane of that body, and the lane
of a handler of an accumulator is the one the accumulator is made of.
(2026-10-15, 2026-11-11, 2026-11-27, 2026-12-17;
`2026-10-12-solo-project-review.md`; lanes — `2026-11-10-solo-lanes-design.md`;
pools — `2026-11-27-solo-pool-design.md`.)

**55. One error can give an error-reporting service up to three reports.** Two
come through `onError`, from the child job and from the parent one, the third
through `onUnanswered`, when nobody observes the parent's outcome. On
`errors.md` of `solo` this is said in a sentence; there is no filter.
(2026-10-14, 2026-10-21; `2026-10-12-solo-project-review.md`,
`2026-10-20-docs-0-3-0-plan.md`.)

**56. Retry with backoff: the interval timer outlives `close()`.** This is said
in a sentence on `errors.md`; the code was not changed. A wait that the
controller itself takes down is the “A delayed start” recipe of `jobs.md`, not
a new API like `enqueue(body, startAfter: …)` from the HisBible request.
(2026-10-16, extended 2026-10-27; `2026-10-16-solo-stateas-retry-report.md`,
`2026-10-27-delayed-start-report.md`.)

**57. A job that itself writes state outside its `W` is cancelled by the rules
at the next cancellation point.** `W` is a condition of the job's whole life,
not only of its start. There is no `assert` in `emit`: it would throw even
where a job ends itself with its own state on purpose. Instead there is a
`Solo.debug` line at `emit`; the behavior is worked through on `camera.md`, and
since 2026-11-02 the `solo` README speaks of it. There is no lint rule for such
an `emit`: on 2026-11-02 the owner chose a README sentence without it, and on
2026-11-12 kept that choice when a reviewer who had read the README still wrote
this form first. (2026-10-20; `2026-10-20-solo-project-review.md`, M8; disputed
by Fable F1 `2026-10-30-pub-dev-landscape-review.md` and Fable C2
`2026-11-12-solo-project-review.md`.)

**58. `SoloObserver.onCreate` is called before the body of the subclass
constructor.** The order of Dart constructors cannot be changed; the dartdoc of
`onCreate` says what is visible in the fields at that point. (2026-10-14;
`2026-10-12-solo-project-review.md`, L7.)

**59. `await cancel()` of a queued job with `cancellable: false` waits for its
whole run.** This is said in the dartdoc of `job` at `cancellable`, and a test
holds it. (2026-10-20; `2026-10-20-solo-project-review.md`, L5.)

**91. A job that is handed to several callers is continued only through
`shared()`.** A plain `then` on a `Policy.droppable` job and on an accumulator
group job throws `StateError` from the first call, not at the second caller:
otherwise the order of calls would decide who throws. `solo` marks it with the
protected `JobBase.requireShared`: a job at `enqueueJob` with `droppable`, a
job of another policy when a `droppable` call returns it, and a group job at
creation. A `then` that a caller of a job of another policy took before that
stays, and for the `droppable` caller even `shared()` throws: `done` and
`value` are left to it. This is said on `jobs.md` with the advice to give
`droppable` its own key; `droppable` does not bypass such a job and does not
queue its own — deduplication is unchanged, the owner's decision of 2026-10-20
on M1 of the review. There is no handle of its own for each caller: `enqueue`
and `enqueueJob` hand out a `SoloJob`, they never hand out a core handle, and
its cancellation would not reach the work. Cancelling a shared job by any
caller cancels it for everyone. (2026-10-20; `2026-10-20-docs-0-3-0-plan.md`,
H1, `2026-10-20-droppable-then-report.md`, M1.)

**95. A state handler that returns the state it received publishes nothing,
while an `emit` of an equal state notifies.** The answer of `ifFailed` and
`ifCancelled` is the answer to the question “what is the state now”, and the
same object means “the previous one”; `emit` is an explicit write, and the
engine does not compare it. The comparison is `identical`, not `==`, and
against the state the handler received: a write it made itself and that the
rules accepted stays. A `const` value that already lies in the state is the
same object, and returning it also publishes nothing. (2026-10-21;
`2026-10-21-solo-project-review.md`, M2, the owner's decision.)

**102. `Solo.enqueueJob` and `Solo._pump` are not split into steps before
release 0.3.0.** The length of methods is a maintenance cost, not a defect, and
reshaping the most loaded methods of the engine before a release is risk
without gain for the user. Split them after the release, together with the next
policy change. (2026-10-21; `2026-10-21-solo-project-review-3.md`, L4.)

**104. During drain, the accumulator's `add` does not merge an event into the
waiting group.** The group leaves as it was at `close`, and the new event ends
with `Cancelled(closed)`, although a `Policy.droppable` duplicate during drain
gets the waiting job. A duplicate adds no new work, while an event is new data,
and drain carries out only what was asked for before `close`. Under debounce
each accepted event restarts the window (`_accepted` in `accumulator.dart`),
and events merged during drain would delay the group again and again: under a
steady stream `close(drain)` might never end. This is said on `accumulation.md`
and in the dartdoc of `add`. (2026-10-22; `2026-10-22-solo-project-review.md`,
L2, the owner's decision.)

**109. `Solo.onError` and `SoloObserver.onError` receive `JobErrorAnswer`, like
the core's `JobObserver.onError`.** This breaks every override of both hooks,
and that is an accepted price: the controller needs the value for the same
thing the observer needs it for. One caveat: an error named by
`isExpectedError` reaches the hooks with `never`, not with `answered` or
`later` as in the core. (2026-10-25, 2026-10-27, 2026-10-28;
`2026-10-24-observer-answer-design.md`,
`2026-10-27-solo-error-answer-report.md`,
`2026-10-28-if-failed-answer-design.md`, the owner's decisions.)

**111. `solo` has no channel for one-off effects: no `ctx.signal`, no
`onEffect` on the observer, no listener widget.** The result of work that the
screen which started it shows is `job.done`. News that outlives the screen is
the state of its own controller with addressed acceptance: the “A notice the
screen accepts” section of `state.md`. (2026-10-27; a request from the tez
session, `2026-10-27-notice-recipe-design.md`, finding 5 of the design review,
the owner's decision.)

**139. The hooks `onError`, `onUnanswered`, `onLog` and `onFinish` and
`SoloUnansweredHandler` keep positional parameters.** A new parameter in them
is a changed signature, that is, a major, and the README “Versions” already
says so. A report object in their place is a new API form without demand,
decision 131, and the core's `JobObserver.onError` is built the same way as
`Solo.onError`. (2026-10-31; `2026-10-31-solo-project-review.md`, B5.)

**140. The `solo` reference does not list `Listeners`.** The “Other types” of
`reference.md` are the exports of `package:solo/solo.dart`, and
`reference_page_test.dart` keeps them that way. Who
`package:solo/listeners.dart` is for is said by the “Versions” section of the
README. (2026-10-31; `2026-10-31-solo-project-review.md`, B3, D12.)

**155. `job` and `enqueueJob` on `Solo` are overridable, while `SoloLanes` has
no such point.** Through them a `Solo` subclass sees the children of
`ctx.child` and the accumulator groups; `@nonVirtual` would take this away from
`Solo` subclasses, while a lane is not a subclass, and there is nothing in it
to override. The difference is stated in the dartdoc of both members and on the
lanes page; every job of both controllers reaches `onStart`, `onFinish` and
`SoloObserver`. (2026-11-12; `2026-11-12-solo-project-review.md`, B4 Fable.)

**156. `Solo.observer`, `Solo.unansweredHandler` and `Solo.debug` stay statics
of `Solo` and serve any `SoloController`.** `Solo.` here is the name of the
package, not the kind of controller: an application on `SoloLanes` alone
configures them the same way. Moving them to `SoloController` would change
about fifty files for the sake of a name; the dartdoc of the `Solo` class and
of the two fields says that they serve `SoloLanes` too. The owner's decision of
2026-11-12: “we keep Solo as the package name”. (2026-11-12;
`2026-11-12-solo-project-review.md`, B1 Fable.)

**157. There is no recipe for a freshness facade on top of `Solo`.** The facade
`load(id, refresh:, freshFor:)` with `invalidate(id)` would teach keeping a
cache with a lifetime in the controller, while the README in “Where another
package fits better” sends the server cache to a query cache and riverpod. The
`riverpod.md` section about a price, where riverpod read and the controller
saved, was removed on 2026-12-07: riverpod alone rereads the price the same
way, with `invalidate` after the `await` of the save, and the order of two
saves of one product is held by a `Lock`;
`2026-12-07-riverpod-page-bridge-design.md`. The implementer's decision on the
owner's word “let's do everything we can”; the owner confirmed it on
2026-11-19. (2026-11-12; `2026-11-12-solo-project-review.md`, P2 Astra;
`2026-11-12-solo-review-candidates-report.md`.)

## `flutter_solo`

**60. `SoloSelector.changed:` compares against the last accepted value, not
against the displayed one.** Comparing “against the displayed one” made the
`builder` value depend on frames. Only a change of `solo`, by identity,
resubscribes. A new `selector` and `changed`, including a closure from `build`,
do not touch the subscription, but the selection is made and compared again.
(2026-10-11, 2026-10-12; `2026-10-12-solo-project-review.md`; raised as L3 on
2026-10-22.)

**61. `SoloSelection.value` may lag behind a mutable source.** A cache for the
duration of a notification would make every rebuild more expensive.
(2026-10-14; `2026-10-12-solo-project-review.md`.)

**62. `listen` registers the subscription method, not the callback itself;
`removeListener(listener)` after `listen` does not remove it.** The cost is the
same as with a wrapper closure, and the frame in the trace is named.
(2026-10-14; `2026-10-12-solo-project-review.md`.)

**63. `SoloListenable.onListenerError` overrides the hook of the base that sits
below the mixin, until the move to the `listen` package.** The workaround is on
`mixins.md`. The move is postponed until a stable Flutter that re-exports the
types from `listen`; where a listener error goes is decided at the move. A
protected reporting method in `Solo` is a breaking change, a candidate for
0.3.0. (2026-10-07, 2026-10-14; `2026-10-12-solo-project-review.md`; raised as
L2 on 2026-10-12, L8 on 2026-10-20.)

**64. Package layout.** `SoloListenable` is a mixin without a stream: the
widget rebuilds from `value`. The listenable extensions are a separate import,
`listenable.dart`. There is one selection widget, `SoloSelector`; a foreign
`ValueListenable` goes through `SoloSelection` and `ValueListenableBuilder`.
There is no controller class for pure Dart; your own delivery is a recipe on
`state.md`. `SoloBuilder` has no cache. The package does not deal with passing
dependencies: scopo and other packages exist for that. There is no
`SoloProvider` for a second reason as well, closing: a provider would close the
controller from a synchronous `dispose`, like `State` and `ScopeModel`, and
would add nothing to them, while only an asynchronous lifecycle,
`AsyncDataScope` from scopo, can wait for an asynchronous `close()`. Both
reasons are told to the user in the `flutter_solo` README and in the
`BlocProvider` row of the mapping table in `vs-bloc.md`. (2026-09-12,
2026-09-13, 2026-09-19, 2026-10-10, 2026-11-07, 2026-11-09;
`2026-09-12[2]-listenable-export-report.md`,
`2026-09-12[5]-own-delivery-recipe-report.md`,
`2026-10-04-flutter-solo-readme-reread-report.md`,
`2026-11-07-bloc-vs-solo-debate-report.md`,
`2026-11-09-vs-bloc-fairness-report.md`.)

**153. `SoloListener` is an asynchronous reaction, and `solo` gives a
subscription with a pair.** The reaction is a root job of the core on a
microtask, not a synchronous callback: a write to the controller from `build`,
`initState` and `dispose` of another widget then does not break the listener,
and the screen going away cancels the reaction. The modes are their own enum
`SoloListenerMode`, not `Policy`: the queue and the reactions have different
meanings, and the five modes are closed until 2.0. Reaction errors go to
`FlutterError.reportError` through an internal observer. Each change arrives as
a pair “before → after” from `Solo.addChangeListener`, not through
`SoloTransition`: the job of the change is not visible from outside (decision
46), and the value is not lost on a nested write. The ban of decision 131 was
lifted from both things by the owner's word. (2026-11-09;
`2026-11-09-solo-listener-async-design.md`,
`2026-11-09-solo-listener-design.md`.)

**158. The page `device-app.md` is held by a test, not by a generator.** The
page's answers are the app's own code, and it is simpler to keep the page
inside the app than to assemble the app again from markdown. The page test
`camera_example/test/device_app_page_test.dart` holds the `dart` blocks, the
traces and the prose phrases; `tool/check_traces.py` and a generator are not
needed. In the same way `packages/solo/doc/camera.md` is held by
`packages/solo/example/test/camera_rakes_test.dart`. (2026-11-13;
`2026-11-13-device-app-design.md`, `2026-11-13-device-app-plan.md`, “Plan
decisions”.)

**159. The app `camera_example/` is outside the `flutter_solo` archive.**
`.pubignore` excludes it, and the `floor` job, which goes over the archive,
does not see the app: it is a project with its own `pubspec.yaml`, not what the
user takes. That is why the page test lives in the app and not in
`packages/flutter_solo/test/`. (2026-11-13; `2026-11-13-device-app-design.md`,
`2026-11-13-device-app-plan.md`.)

**160. The floor of the `camera` plugin is checked by a step of the `floor`
job, separately from the archive staging.** The staging does not contain the
app, so the step “The camera app on the floor” runs the app's
`flutter pub downgrade` and `flutter test` in the tree and checks that
`pubspec.lock` has `camera` 0.12.2, `camera_android_camerax` 0.7.6+1 and `bloc`
9.2.1. The app has its own floor, Flutter 3.44.0: on `camera_android_camerax`
0.7.2 a stop right after the start gave a 0-byte video, and 0.7.6+1 requires
Flutter 3.44; the job installs this SDK after the package staging. If
`downgrade` does not resolve on the floor, there is no step, and the refusal is
recorded here. (2026-11-13; `2026-11-13-device-app-plan.md`, “Plan decisions”.
Revised on 2026-11-17 by the owner's word “raise the floor to camera 0.12.2”:
before that the floor was `camera` 0.12.0+2 on Flutter 3.38.1;
`2026-11-13-device-app-phones-report.md`, run 56. `bloc` 9.2.1 joined on
2026-12-14: on 9.0.0, which `flutter_bloc` admits, `isClosed` stays false while
`close()` waits for the handlers, and the guards of `CameraBloc` let an `add`
through to the closed bloc.)

**161. Phones are outside CI.** The app's `integration_test` runs only on a
device, and CI has no phone; the conclusions about the plugin on the page are
checked by hand on two devices before the work is merged, and a conclusion that
did not hold on a phone does not go on the page. (2026-11-13;
`2026-11-13-device-app-design.md`, “Checking on phones”.)

## `async_job_lints` and `solo_lints`

Decisions 116–127 about the core rules belong to `async_job_lints`: since
2026-11-03 the rules and their helpers live there, and `solo_lints` registers
them under its own name, decision 145.

**116. `release_on_the_call` does not catch a release through a cascade,
`ctx..onDispose(db.close)`.** The form is rare, and the rule looks for the call
as the next statement; a cascade is a separate analysis for a case the
documents do not have. (2026-10-28; `2026-10-28-solo-lints-report.md`, review,
finding 8.)

**117. A top-level function and a method whose first parameter is a
`JobContext` count as a job body.** Revised 2026-12-15: a method body is the
same code as a top-level one, and the case that requires it is real: a body
written as `Future<void> _suggest(JobContext ctx, String text)` and run as
`Job<void>((ctx) => _suggest(ctx, text))` waited bare with no diagnostic.
`bare_await` and `catch_without_check` take any such method, as they take a
top-level function. The rules of solo_lints that ask which queue runs a body,
`await_own_queue` and `stale_emit`, take a method only when every reference to
it gives it by name to a call that queues it there; a method called with a
context it is handed, or torn off another object, is not followed. (2026-10-28;
`2026-10-28-solo-lints-report.md`, review, finding 8; revised 2026-12-15,
`2026-12-12-project-review.md`, lints N3; task 7.)

**118. `functionOf` and `_returnsSoloJob` walk the whole file for each case.**
The walk happens only on a cleanup passed by name and on awaiting a method
without a declared `SoloJob`; it is noticeable only on large files, and there
is no measurement that would show it. (2026-10-28;
`2026-10-28-solo-lints-report.md`, review, finding 10.)

**119. `bare_await` is a lint, and it does not skip test files.** In tests a
bare `await` in a body stands there on purpose, to cancel the job midway, so
the rule is enabled explicitly, and the CI gate raises it to `warning` itself.
Skipping `test/` would also hide a real error in a body from a test; tests that
wait on purpose put `// ignore_for_file: solo_lints/bare_await`, and for a user
of the core, `// ignore_for_file: async_job_lints/bare_await`. (2026-10-29;
`2026-10-29-bare-await-report.md`, review, finding 14.)

**120. `bare_await` does not look into a `join` action: a loop of bare awaits
inside one `ctx.join(() async { … })` is not caught.** The action's
cancellation is decided by the wrapper, not by its `await`; a rule that looked
inside would catch every legitimate action. The gap is named in the README.
(2026-10-29; `2026-10-29-bare-await-report.md`, review, finding 12.)

**121. `bare_await` skips a `finally` in a body entirely, a network call too.**
`finally` runs on cancellation too, it is body-level cleanup, and the rule
cannot split it by form into cleanup and non-cleanup. (2026-10-29;
`2026-10-29-bare-await-report.md`, review, finding 3.)

**122. `bare_await` names a child in a `var`, a parameter or a non-final field
and `...` in a `Future.wait` list, although they wait through the context.** A
reference without reassignment and the parsing of `...` are a separate analysis
for forms the pages do not have; both are named in the README. (2026-10-29;
`2026-10-29-bare-await-report.md`, review, finding 11; third review, findings
Codex 1 and Opus 2.)

**123. After `ctx.disown(v)`, `bare_await` skips any method of `v` in the next
statement without checking it against `dispose:`.** The release does not have
to repeat what was passed to the cleanup, and the distance is already narrowed
to one statement. (2026-10-29; `2026-10-29-bare-await-report.md`, review,
finding 6.)

**124. `bare_await` skips a body with `cancellable: false`, although the `solo`
state rule cancels it anyway.** A body that gave up cancellation by request
writes a bare `await` on purpose, like the payment in `vs-bloc.md` (item 80);
such an `await` does not hear cancellation by the rules, and this is an
accepted gap. (2026-10-29; `2026-10-29-bare-await-report.md`, review, finding
8.)

**125. `bare_await` looks for the declaration of a local variable by walking
the whole file.** The walk happens only on awaiting a variable, and it is
noticeable only on large files, as in item 118. (2026-10-29;
`2026-10-29-bare-await-report.md`, review, finding 1.)

**126. `bare_await` names rare forms of waiting through the context: a call of
a local function that itself waits through `ctx`, a context future with
`timeout` or `then`, `Future.any`, `jobs.map(ctx.run)` and a pattern
variable.** The pages do not have these forms, and recognizing them means
analyzing a function's return values and chains of future methods; all of them
are named in the README. (2026-10-29; `2026-10-29-bare-await-report.md`,
follow-up review, findings 3 and 9.)

**127. `bare_await` skips a broad `catch` that ends with `rethrow;` entirely,
not only the release.** Such a `catch` catches cancellation too, and its waits
are the path of the cancellation outward. The rule cannot split them by form
into the release and everything else, just like `finally` in item 121. A broad
`catch` that waits along the way without asking the job is named by
`catch_without_check`. A narrow `catch` with `rethrow;` is checked as a body,
and so is a broad one if `return`, `break` or `continue` leave it before
`rethrow;`: a wait on that path is a delay before a retry. (2026-10-29;
`2026-10-29-bare-await-report.md`, follow-up review, finding 4; third review,
finding Opus 1.) Raised again 2026-12-14 with a new argument: in a narrow
`catch` that releases and rethrows,
`on FormatException { await db.close(); rethrow; }`, the advice to wait through
`ctx.join(db.close)` is wrong for a release, since on a job already cancelled
`join` throws before the close starts. The decision stands: the form
`await …; rethrow;` fits a release and ordinary work alike, and a release that
has to run on every path belongs in `dispose:` of the call that brings the
resource or in a plain `await` in `finally`. (`2026-12-12-project-review.md`,
the feed of the lints review, item 3; task 7.)

**145. The lints are two packages: `async_job_lints` with the core rules and
`solo_lints` on top of it.** The owner on 2026-11-03: “we have already taken
the name solo_lints. it's bad to give it up now. let's do two packages”, so not
a rename but a new package for the core. `solo_lints` registers the core rules
under its own name through `registerAsyncJobLints` and holds all of them
together with its own, five by 0.4.0. The user names one plugin:
`async_job_lints` for code on `async_job`, `solo_lints` for code on `solo` and
`flutter_solo`. They do not name both: the analysis server resolves the
versions of all plugins together, and a disagreement brings all of them down.
With two named, `// ignore:` applies to the plugin named first, and the core
rules run not only in their home plugin: on Dart 3.13 in both, and their
diagnostics with the same code are merged, on Dart 3.10 in the one named last.
That is why `bare_await` on an await of the own queue there depends on the SDK
and the order. In `async_job_lints`, `bare_await` reports this await too; in
`solo_lints` it is named by `await_own_queue`, and `bare_await` and
`discarded_outcome` keep quiet there, on the own lane and pool of a `SoloLanes`
too, by the answers of decision 194. The probe `tool/plugin_probe.py` on Dart
3.13 and 3.10 gave one quick fix per diagnostic, with two named plugins too.
(2026-11-03; `2026-11-03-lints-split-design.md`,
`2026-11-03-lints-split-plan.md`; the core rules became seven with
`discarded_outcome` and `outcome_after_await`,
`2026-11-09-done-lints-design.md`.)

**154. `await_own_queue` is silent on `await close()` and `await cancelAll()`
in a body whose lane the rule did not recognize.** A lane from a getter, from
another file, or a field that the controller not only declares as `lane(...)`
in the constructor but also takes from outside may be someone else's, and
`await close()` from the body of someone else's controller holds nothing. Not
requiring a recognized lane for these two calls would mean reporting on someone
else's lane too. The `solo_lints` README names this case directly, and the
await itself is named by `bare_await` if it is enabled. The same class as the
candidate “`Solo` with an injected lane and `await close()`” for the next minor
of `async_job_lints`. (2026-11-12;
`2026-11-12-solo-lanes-branch-review-report.md`, finding Fable 5.)

**194. The recognizers of `solo` live in `solo_lints`, and the core rules ask
for them through `PluginOnTop`.** Until 0.3.0 `context.dart` of the core plugin
knew the controller of `solo`, its lanes, pools, fields and constructors, and
`plugin_api.dart` exported that. Now a plugin on top answers three questions of
the core rules: whether a wait is to be left alone, whether a member of a
context is a checkpoint, whether a job runs only once something starts it. The
move drops exports of a 0.x package, so it waited for a minor that breaks the
API. `solo_lints` reports what it reported. `async_job_lints` named alone on
code of `solo` answers otherwise in four rules, and the owner chose that over
leaving the checkpoints and `SoloJob` in the core. The name of the package
`solo` stays in `isFromJobPackages`: `SoloContext` declares `each`, `child` and
other members of `JobContext` again, and without the name the core rules would
not see them under `solo_lints` either. The owner's decisions. (2026-12-14,
2026-12-15; `2026-12-12-project-review.md`, architecture N2; tasks 8 and 21.)

**196. `await_own_queue` reports a wait under a check of `isClosed` too.** A
closed queue refuses a new job at once, so
`if (isClosed) await enqueue(...).done;` ends, and the report of a deadlock
there is false. But `isClosed` says only that the closing has begun: while the
queue drains, a job taken before, `close()`, `cancelAll()` and an `enqueue`
that `Policy.droppable` answers with the running job still wait for the job
that asks, and a job made by `job(...)` is never started. A rule that kept
quiet under the check missed all of these. The false report is put out by
`// ignore: solo_lints/await_own_queue` on its line. The owner's decision.
(2026-12-15; review of the lints, round 2, finding 4, and round 3, findings
1–4, 8 and 9; task 7.)

**197. A job body given through `super` is not followed.**
`enqueue(super.step)` runs `step` of the base class with the same `this`, so a
wait of the own queue in it may be a deadlock that `await_own_queue` does not
see. The methods that body calls may be overridden in the class that gives it,
and the rule, which reads the ones of the base class, reported a deadlock on a
job that an override queues on another controller. A miss is cheaper than a
false report of a rule that is on by default. The owner's decision.
(2026-12-15; review of the lints, round 2, finding 2, and round 3, finding 6;
task 7.) The same holds for an inherited method given by its plain name,
`enqueue(step)` or `ctx.child(step)` in a subclass of the file: it runs with
`this` of that subclass too. (2026-12-18; task 47, round 5, finding 2; task
50.)

**198. A wait counts for the own queue only where the file proves it.** A body
runs on the controller where it is written right there as the argument of
`enqueue`, `job` or another member of solo there or on a lane, or of `child` or
`each` of a body queued here; a method, where every place its name is given,
`step` or `step<int>`, is such a call. A held job or future counts only when it
is made in the text of the waiting body or of a body that runs the waiting one
right there as a child. On top of that, a graph of the file follows closed
local names, a local function or a local variable written only with function
literals and other closed names, to every place they are given: a body queued
here, a child whose start by the context is seen, the action or cleanup of a
waiting call that is waited for, a cleanup, a call with the context. A function
runs in the queue when every place of it does, a cycle of functions when every
way into it from outside does, and a cycle with no way in runs nowhere known. A
method given by its name to a place of a body written in such a function runs
where a body written in its place would, when every place of its name is one
the reading above takes; the bodies written in that method are not followed. A
job counts by the place that makes it, a function every way to the waiting one
goes through, and not by where the group, the condition or the name that holds
it is written. A wait in a function the file shows nobody waits for, the action
of a dropped waiting call, what a call of dart:async runs for a dropped future,
a callback of a timer or a local function whose name is used only in such ways,
is no wait of the job. The graph only adds: a report of the forms above stays,
and `bare_await` and `discarded_outcome` keep quiet on a wait it adds only
where `await_own_queue` reports it. A body given to a method of the user's own,
a name with a write the file does not show, a child handed to a helper, a
waiting call nobody waits for and a `late` variable not declared next to the
one place of the body or read outside it keep `await_own_queue` quiet; the
price is known: a deadlock in these forms goes unnamed. A false report on code
that `control_flow_in_finally` already flags, a `return` in `finally` over the
one in `try`, is not a defect: the graph does not tell which `return` runs, as
the reading of literals does not. A generator given as an action whose stream
the body reads without waiting for it, `unawaited(s.first)` or `s.listen(...)`,
keeps its report, as before task 37: only a stream nobody reads is one nobody
waits for, since the list of the ways to hear a stream out grew in every round
of the review of that task. A child written right there, `ctx.child(...)`, and
a job `job(...)` makes run in the queue only where the file shows them started:
given right there or held in a final local variable every read of which is a
start or reads the job, by a member of it other than `start` or in a comparison
of identity, through a condition, a `switch` expression, `??` and a cascade
that only reads the job as well, to `run` or `start` of the context of the job
that makes them or of a body run in place in that job, to `runAll` as an
element of a list given right there, under `if` and `for` and in a list spread
into it too, or to `enqueueJob` here or of a lane field. A job made in the text
of the parent counts for a child started in the job of the parent; a child only
queued by `enqueueJob` is a job of its own, and it does not count there. A
`job(...)` a function returns, right there or by the name of a final local
variable, stays in the queue, as a method of the controller has it. The other
way round, a wait for a child or a job the body makes and queues here itself by
`enqueueJob` is a wait for the own queue, unless the job may end without its
turn: the body cancels it, gives it on or compares it, by its name or by that
of what `enqueueJob` gives back, or queues it by `Policy.droppable` under the
key of the job around or reads its `isFinished` after that. This has its price
too: a deadlock goes unnamed in a child only queued that waits for a job the
queue lets in after it, as with `first: true`, a `late` job first read in the
child, a group `droppable` hands back or a job of the same key in a pool, and
in a child or a job held in a field or a variable that is not final, handed to
a helper or never started. Following names without such a proof, through
recursion, bodies giving each other and direct calls, took four rounds of
review in task 23 and still reported deadlocks on jobs that end, lost them and
looped. A finding that asks to follow a name past this border is a repeat of
this decision unless it brings a design of its own reviewed before code. The
owner's decision. (2026-12-16; review of task 23, rounds 2, 3, 4 and 5; the
graph by the design of task 27, reviewed in three rounds: the owner chose that
it only adds and leaves tasks 28 and 31 out, and that a false report under
`control_flow_in_finally` is not a defect, questions 1, 2 and 3 of that task,
2026-12-16; one question of where a job is made in place of a rule for each way
to hold it, question 8, 2026-12-17; the price of a stream read without a wait,
question 3 of task 37, 2026-12-17; a child and a job counted where the file
shows them started by the design of task 28, reviewed in two rounds,
2026-12-17.)

## Dependencies and SDK

**65. SDK floor `^3.10.0` in all packages, Flutter 3.38.1 for `flutter_solo`;
runtime dependencies follow the pins of Flutter 3.38.1, dev dependencies are
fresh.** What Flutter 3.38.1 pins is taken with that pin as the floor, so “old”
lower bounds like `meta: ^1.17.0` are not a defect. The Flutter floor is
3.38.1, not 3.38.0: 3.38.0 carries a beta build of Dart 3.10.0, and `^3.10.0`
does not resolve on it. The dev dependencies `meta` of `flutter_solo` and
`test_api: ^0.7.12` of `solo` are needed by the tests. The examples depend on
their package by path. scopo in the `dev_dependencies` of `flutter_solo` ties
its releases to the releases of scopo, and this is accepted: the README
examples with scopo are worth it, and the release order is in the maintainer's
release rules. (2026-09-02, 2026-09-11, 2026-10-12, 2026-10-23; the floor was
raised from `^3.6.0` and Flutter 3.27.0 by the owner's decision on 2026-10-28,
`2026-10-28-sdk-floor-3-10-report.md`; `2026-09-02[2]-solo-plan.md`,
`2026-09-11[5]-flutter-solo-example-path-report.md`,
`2026-10-23-scopo-examples-report.md`, finding 3.)

**66. One set of analysis rules with the Flutter rules for three packages, a
copy in each.** In pure Dart these rules are silent. (Review verdict,
2026-10-20; `2026-10-20-async-job-project-review.md`, L11; raised as L7 on
2026-10-12.)

## On release

**70. The lower bounds `solo: ^0.2.0` and `async_job: ^0.2.0` are raised at
release.** While the overrides live, nobody proves the constraints between the
packages; `AGENTS.md` says so. At the same time “local solo 0.2.0 source” on
`vs-bloc.md` goes away, and a rename table goes into “Breaking” of the `solo`
CHANGELOG. (`2026-10-20-solo-project-review.md`, L11, L13, L19; raised as L11
on 2026-10-12, L15 on 2026-10-17.) Done on 2026-10-21 in the preparation of
`0.3.0`: bounds `^0.3.0`, the bench line and the table,
`2026-10-21-release-prep-report.md`.

## Project

**131. We start no new features and no new packages.** The bet is the core
(what follows from it for the pages and the site is decision 144), and the
demand for it will be checked by people who are not there yet: as of 2026-10-30
no requests, no questions, one star on GitHub. A new feature before them is a
guess about demand, and each one widens the surface that 1.0 promises to hold.
Fixes and documentation are done; what was rejected earlier in this file stays
rejected. The owner's word lifts the ban from a specific thing, and an external
request — a request, a question or a PR — is an argument for such a word. The
ban was lifted from the `async_job_lints` package by the owner's word on
2026-11-03 “let's do two packages”, decision 145; from `SoloListener` in
`flutter_solo` and `Solo.addChangeListener` in `solo`, by the word on
2026-11-09 “yes, it lifts it from both, I approve the design”, decision 153;
from lanes in `solo` (`SoloLanes`), by the word on 2026-11-11 “we're doing
lanes”, `2026-11-11-solo-lanes-design-review-report.md`; from the lint
`async_on_cancel` of `async_job_lints`, an `async` callback of `onCancel`, by
the word on 2026-12-13 “only async in onCancel”, while a lint for a `listen` in
a body stays banned (`2026-12-12-project-review.md`, lints N8; task 10).
(2026-10-31; `2026-10-30-prospects-review.md`, “Comparison of the two
reviewers”, “Where they agreed”, item 7, “What I propose to the owner”, item 6;
`2026-10-31-dont-do-report.md`, M3.)

**144. The core is promoted first, and each package has its own pages.** The
bet of decision 131 is the core, and on 2026-11-03 the owner said so directly:
“we have now decided to promote async_job more. so it needs its own page in the
documentation, and solo its own”. Consequences: the core page is complete
without `solo`, and the entry to the core is its own page, not a `solo` page;
the core links to `solo` pages only where the answer needs a queue, `solo`
links to the core freely; one question for both packages is written as two
pages, one for each, like “With riverpod and bloc” for the core and “solo under
riverpod” for `solo`; on the site the core and `solo` each have their own
sidebar topic, the core first, `async_job_lints` in the core topic,
`flutter_solo` and `solo_lints` in the `solo` topic, decisions 129 and 145. The
rule for agents is in `AGENTS.md`, “What is here”. (2026-11-03;
`2026-10-30-prospects-review.md`, “Where they agreed”, items 3 and 7;
`2026-11-03-core-first-report.md`.)

**132. We start no new proofreading rounds until the first external users.** By
a measurement on 2026-10-30, since 2026-09-09 there were about 1.4 thousand
`docs` commits for 80 `feat`, while the documents had no external reader yet,
and the next round looks for what only an external reader will notice. Agents
do not propose on their own a full review, rereading of pages or follow-up
reviews. This does not cancel an independent review of one's own work — the
design, the plan and what was done — and any review is scheduled by the owner
alone. The first external user lifts the ban: a request, a question or a PR.
(2026-10-31; `2026-10-30-prospects-review.md`, Opus F4, “What I propose to the
owner”, item 6; `2026-10-31-dont-do-report.md`, L1–L3.)

**141. The pre-1.0 review advice about the agent documents waits.** An index of
`docs/settled.md`, compressing `AGENTS.md`, lines in `docs/conventions.md`
saying that a change to a public member pulls in the reference, the page test
and the translation, and a change to `vs-bloc.md` pulls in the `QUOTED` and
`SAID` lists. This is proofreading of documents for the maintainer, and we do
not start it until the first external users, decision 132; in the review the
maintainer found everything they need. (2026-10-31;
`2026-10-31-async-job-project-review.md`, A3, A4;
`2026-10-31-solo-project-review.md`, section 8.)

**162. We do not start a `solo_test` package.** It was asked for in the bloc vs
solo debate: `soloTest` with state seeding, a sequence of states and outcomes,
virtual time and closing after a failed check. In a simple controller test it
saves three lines: the listener, `addTearDown` and `await`. Under `fakeAsync`
with a log, about twenty, but `flushMicrotasks` between two calls and a timeout
that does not stop the call stay with the test: only the test knows where to
stop. In the device app the package does not help at all: the test there looks
at the platform log, not at a sequence of states; one case runs on solo and on
bloc through a shared driver; time is `testWidgets` and `tester.pump`, where
`fake_async` from a package without Flutter does not fit; releasing the camera
before closing is the controller's task, and it is written by hand anyway. The
mechanical rules of `testing.md` hold the recipes, and a separate package would
also say that testing without it is hard. (2026-11-14; the owner's word “We're
not doing the package” after comparing tests with the package and without it;
the request is in `2026-11-07-bloc-vs-solo-debate-report.md`, “What would
change Sol's choice”.)

**163. We do not start a `solo_bloc` package.** It was asked for in the bloc vs
solo debate: `follow` and `settle` from `packages/solo/doc/bloc.md`, ownership
of closing, linking a bloc event to a solo job. The two functions are about ten
lines, they are written once per app, and the page gives them whole. The cost
paid by each bloc — a `_Started` event with registration and `add`, an override
of `close()`, a class with `SoloStream`, about ten lines — the package could
remove only with a mixin or a base class. A mixin does not add an event to
someone else's sealed family and would publish states through `emit` bypassing
the handler, and that is a bloc member meant for bloc itself and for tests: the
package would rest on someone else's internals, and `BlocObserver` would stop
seeing transitions where the page shows them. The page itself advises an app
with one such problem to stay on one bloc; the bloc variant in the camera app
does not ask for a bridge. Revisited on a request from a bloc user or for a
bridge that has grown beyond two functions. (2026-11-16; the owner's word
“We're not doing the package”; the request is in
`2026-11-07-bloc-vs-solo-debate-report.md`, “What would change Sol's choice”;
decision 131.)

**165. There is no agent skill in the packages.** yx_state and usecase_forge
ship one (`dart run skills@ get`). `solo` has a short entry for an agent
without it: `doc/mistakes.md` gathers the common mistakes, and the README
section “Install” advises keeping this page in the agent's context. A skill
would be one more text to keep in agreement with the API, and nobody asked for
it. Revisited on a user's request. (2026-11-19; the owner's word after going
through the deferred decisions; `2026-11-12-solo-project-review.md`, P3 Fable
and A1.)

**195. The gate builds the examples for the web and runs no test there.** The
core and `solo` are plain Dart and promise to build for the web; the
`Web build` step of the `dart` job compiles their examples with dart2js and
dart2wasm. Their suites run on the VM only: on node and in Chrome the tests
that read files through `dart:io`, measure the collector, time or stack frames
fail by design, compiled to JavaScript or Wasm the return of an `async`
function can be heard a microtask earlier or later than on the VM and moves
windows the tests pin beyond the promise, on JavaScript a chain of `async`
calls that runs out of stack while it starts can hang, the core or not, and
compiled to Wasm a stack that runs out is not a Dart error: no `catch` sees it,
nothing resumes the walk it cut short, and `done` of the root may never
complete (Dart 3.14, node 26). `flutter_solo` is built for the web by Flutter
and has no such step. The READMEs say the tests run on the VM and that the
order can differ on the web; `children.md` puts its depths on the VM and says
what a stack that runs out does on JavaScript and on Wasm; `cancellation.md` of
`solo` names the minified type. The owner's decision. (2026-12-14;
`2026-12-12-project-review.md`, architecture N1; task 8.)

## Documentation

**71. Sections open with the first attempt — the version that habit or the
API's vocabulary leads to.** Below it comes the proof, then the solution. A
section where there is nothing to get wrong opens with the answer. A recipe for
the hurried reader goes as an entry at the start of the page, not at the start
of a section. `tool/check_doc_shape.py` holds that a section begins with code
and that the attempt's first line names it; the order attempt, proof, solution
is held by the author. The words “not a strawman” do not appear in the
documents. (2026-09-12, 2026-09-14;
`2026-09-12[8]-vs-bloc-first-attempt-report.md`; raised M20 2026-10-12, M13 and
M6 2026-10-17, M8 and M9 2026-10-20.)

**72. The first line of an attempt block names the attempt and what breaks in
it.** Attempts have no separate `// Wrong:` marker; it stands only on the
`solo` `mistakes.md`, where the wrong code goes under the line “Don't do this:”
before the correct one. (2026-10-14; `2026-10-12-solo-project-review.md`.)

**73. The README explains the API to a new reader.** There are no links to
former behavior, and under the answer what the first attempt showed is not
repeated. No badges and no table of contents: the API reference link is on
pub.dev. (2026-09-03, 2026-09-10; `2026-09-03[2]-readme-review.md`,
`2026-09-10[17]-accumulation-timing-report.md`.)

**74. An English page links to another package with an absolute GitHub address,
`blob/main`.** pub.dev shows a package without its neighbors, and the site
turns such a link into its own page and keeps the locale. A Russian page links
to a Russian page with a relative link. A `doc/` page does not link to package
documents above itself, but may name the package. A section of another page is
named by its heading and linked by anchor; there are no section numbers.
(2026-09-19, 2026-09-25; `docs/conventions.md`; raised L16 2026-10-20.)

**75. CHANGELOG: an entry under `## Unreleased` is one sentence about what
changed.** A second one only when without it the change cannot be seen or
survived. No “Migrating” and no justifications: the rest follows from the code,
and the justification lives on the `doc/` pages. The rename table “`0.2.0` |
`0.3.0`” at the start of “Breaking changes” is not “Migrating”: it gives the
new name of an old member, and since 0.3.0 both packages have it. (2026-10-12;
`2026-10-12-changelogs-check-report.md`; raised L7 of the core 2026-10-22, the
table was accepted.)

**76. The `flutter_solo` README is one page.** The section on subscriptions is
not moved out; “Testing” is moved out to `doc/testing.md`. (2026-10-12,
2026-10-20; `2026-10-12-solo-project-review.md`; raised L4 2026-10-12, M6
2026-10-17, L6 2026-10-22.)

**77. The `async_job` README is a short entry; “Why” and “A fuller example” are
on `doc/why.md`, the context table and “Four words” on `doc/reference.md`.**
The core's entry is its README, and for the reader who came for cancellation it
holds the job, `ctx.join`, `ctx.abandonable`, `dispose`, `cancel()` and the
outcome. (2026-10-19; `2026-10-17-async-job-project-review.md`; raised M9
2026-10-12, M12 2026-10-17; revised 2026-11-05,
`2026-11-04-core-readme-entry-design.md`.)

**78. The `jobs.md` sentence “the error has been answered for by then” stays.**
It is stricter than the code by one microtask, but the advice to observe the
outcome before the job ends is correct. Before the answer for an unobserved
`Failed`, it said “the error is already in the zone”. (2026-10-16;
`2026-10-12-solo-project-review.md`; rewritten 2026-10-20,
`2026-10-20-docs-0-3-0-plan.md`.)

**79. The `solo` testing page shows both kinds of tests, including waiting for
real time.** The time convention is for the package's own tests. (2026-09-23;
`2026-10-04-solo-testing-reread-report.md`.)

**80. Small decisions on the `solo` pages.** “The second attempt” in
`accumulation.md` stays without a cancellation entry: the attempt must fail.
“leaks” in `resources.md` stays. The camera removes the device listener in the
first line of `dispose()`. The test on the `flutter_solo` `testing.md` closes
the controller in the last line of the body, not with
`addTearDown(controller.close)`: tear-down runs after the fake clock stops, and
`close()` with a running job does not return there. In `vs-bloc.md` the payment
under `cancellable: false` is a bare `await`, without `ctx.join`. (2026-09-13,
2026-09-15, 2026-09-19, 2026-10-08, 2026-10-12; `docs/handoff.md`,
`2026-10-04-solo-camera-reread-report.md`,
`2026-10-04-flutter-solo-readme-reread-report.md`.)

**85. The “The dozen calls” tour stands in the `solo` README right after “Quick
start”.** It is the package's showcase: everything one reaches for every day,
in one controller, and it is worth showing before the list of pages. The
reading map is in “Guides” below the tour. (2026-10-11, 2026-10-20;
`2026-10-02-solo-readme-reread-report.md`, `2026-10-20-solo-project-review.md`,
M9; raised M9 2026-10-20.)

**86. `vs-bloc.md` is not shortened: second attempts stay in the sections.**
The entry to the page is the scenario map at its start. After the scenario the
map has three columns: what the first attempt tries, what the answer on bloc
takes and what solo takes. The first-attempt column names what the attempt
tries, not its outcome: the outcome is the section's puzzle, and the map does
not give it away. The bloc column was added 2026-11-09 so that the map would
not show one side: `2026-11-09-vs-bloc-fairness-report.md`. The second attempt
shows an error the first does not distinguish, and the form rule of decision 71
keeps it in place; “the page is long” alone is not enough to collapse it or
move it out. (2026-10-20; `2026-10-20-solo-project-review.md`, M9; raised L5
2026-10-22.)

**87. Where an error goes is a page of its own, separate from observation.** In
the core, “Observing” talks about the observer, the job's name, the time of
cancellation and the log, and “Errors” about where the error goes and who is
responsible for it. In `solo`, “Diagnostics” is the log, `SoloObserver`,
`pending` and slow cancellation, and “Errors” is the error routes. In the menu
and in “Guides” the observer page comes first in both packages: the errors page
builds on it. The `solo` page is called “Diagnostics”, not “Observing”:
“Observing state” on `state.md` means something else. Split in 0.3.0 together
with the routes under decision 44, so as not to rewrite twice; the core's
`cancellation.md` was split the same way: “Letting time pass” and “A deadline”
moved to `time.md`. (2026-10-20; `2026-10-20-async-job-project-review.md`, M8,
`2026-10-20-solo-project-review.md`, M9, `2026-10-20-docs-0-3-0-plan.md`.)

**96. “So” at the start of a sentence stays when the sentence is a consequence
of the previous one.** That is how “So a plain `then`…” and “So can one…” stand
on `jobs.md`, and three sentences on `accumulation.md`: the readability wave
split them apart, and the link carries the reason without which the two
sentences read as two unrelated facts. It is removed where “So” attaches to the
wrong sentence or there is no consequence. (2026-10-21;
`2026-10-21-readability-wave-report.md`, N2 of slice A, L4 of slice B.)

**97. The rules in the entry of the `solo` `testing.md` are not held by
`_says`.** Each one retells its own section, and the fact is held by the
section's tests; the shape test holds the heading, anchor, order and kind of
each rule. The section “What one test leaves for the next” stands among the
rules for tests under `fakeAsync`, although it does not run the clock: it is
about resetting the observer, from which these tests read the order.
(2026-10-21; `2026-10-21-readability-wave-report.md`, M3 and N3 of slice B.)

**98. In the core's `outcomes.md`, the fact that a job does not wait for the
future of an `async` listener stands in the list about listener errors.** The
sentence is joined with the neighboring one saying that `whenCancelled` is
meant for a synchronous callback, and together they introduce the `async`
callback whose errors the whole item is about; separating them would mean
repeating the introduction in two lists. (2026-10-21;
`2026-10-21-core-readability-wave-report.md`, N3 of slice r1.)

**99. The table of the two stops in the core's `extending.md` repeats in the
rule column what the paragraph above said.** The `cancellable: false` and
`ctx.uncancellable` rows in the rule column match the last sentence of “A
cancellation of the engine's own”: the table compares the two stops side by
side, and without these cells the `_stop` row loses its pair. The paragraph
stays because it explains why the rule behaves that way. (2026-10-21;
`2026-10-21-fifth-review-work-report.md`, finding 4.)

**101. The Example tab on pub.dev shows the core's full `example/example.dart`,
not `quick_start.dart`.** The first tab is the README, and it opens with the
same quick start with a trace; Example is the next step, and the full example
fits there. Swapping the files' roles would change README links, benches and
translations for the sake of a tab that readers go to only after the README.
(2026-10-21; `2026-10-21-async-job-project-review-3.md`, L5.)

**103. A member's dartdoc is a hint, and the case analysis lives on the page.**
The first paragraph is one sentence, the second is the contract: what the
member does, what it throws, one main trap. At most one code block, and only
the one the member already had: a block moved from the page would not be held
by `page_code.dart`. Analysis that the page already gives leaves the dartdoc;
the last paragraph links to a section of its own package's page with an
absolute `blob/main` address with an anchor, because a relative link on a
pub.dev API page leads to a 404. Links are held by the `///` pass in
`tool/check_links.py`: file and anchor in the tree, no `#…` and no relative
links, and from the core none to `solo` pages. The form is held by
`tool/check_dartdoc.py`: the first paragraph is one sentence, a prose paragraph
is no longer than ten lines, a block no longer than thirty. (2026-10-22;
`2026-10-21-form-wave-plan.md`, `2026-10-21-form-wave-report.md`; M3
`2026-10-21-async-job-project-review-3.md`, L5
`2026-10-21-solo-project-review-3.md`; guard —
`2026-10-22-eighth-review-wave-report.md`.)

**105. A long page is split by a second page, not by a “Reference” section at
the end, and the first attempts are not collapsed in the process.** A section
at the end does not shorten the page and gives no place where the reader can
stop: `accumulation.md` had such a section and it did not help. A page of its
own in the menu and in the “Guides” table shows the boundary by itself. First
attempts are held by decision 71, the page's length with them by decision 86.
Published links to sections that moved away open the old page at the top, and
there are no invisible anchors for them: a release on pub.dev always links to
`blob/main`, and the anchors would have to be kept forever; the introduction of
the first page names the second right away. (2026-10-24;
`2026-10-23-split-long-pages-plan.md`; question 2
`2026-10-22-async-job-project-review.md`, L7
`2026-10-22-solo-project-review.md`.)

**106. There are no subheadings inside a long section for the sake of
navigation.** A subheading is a section too, and by decision 71 it opens with
code or a table, and `check_doc_shape.py` holds this. Code under each
subheading only to break up the prose would be a stretch. A long section is
broken up with paragraphs, a list of cases or a table. (2026-10-24;
`2026-10-24-split-pages-reread-review.md`, question 2.)

**107. Page introductions have no section maps with anchors.** The introduction
names the page's topics in prose; the side table of contents is given by the
site, and on GitHub by GitHub itself. A second list of the same sections would
lag behind every new one. For the README the same was decided by decision 73.
(2026-10-24; `2026-10-24-split-pages-reread-review.md`, question 6.)

**129. The documentation site is called “async_job and solo”, with a topic each
for the core and `solo`.** The core's entry is given by the home page — the
slogan, the first button, the “Two ways in” paragraph — and by the first topic
of the sidebar; the `async_job` topic has its own sidebar, together with
`async_job_lints`, and the `solo` topic its own, together with `flutter_solo`
and `solo_lints`. The repository and the address do not change: the address is
its own domain without a package name. The question of where `solo_lints`
belongs, whose rules also looked at code on the core alone, put to the owner
2026-11-03, is closed by the split of the lints: the core rules moved to
`async_job_lints`, which stands in the core's topic, and `solo_lints` is a
plugin for `solo` and stands in its topic (decision 145). (2026-10-31;
`2026-10-31-site-core-entry-report.md`, L1. Revised 2026-11-03 by decision 144;
`2026-11-03-core-first-report.md`. Extended 2026-11-03 by decision 145.)

**133. `solo` is not presented as a replacement for bloc and riverpod.** The
“state management” shelf is held by bloc and riverpod — as of 2026-10-30, 2.4
and 4.3 million downloads in 30 days — and `solo` has nothing to compete with
them for it. The “state management” label in the `flutter_solo` description and
in the `solo` and `flutter_solo` topics is a pub.dev search category, not a
pitch as a replacement. The texts say what `solo` is for: screens, sessions and
devices where work shares state; it is compared with bloc side by side,
scenario by scenario, in `vs-bloc.md`, without a call to switch. The core goes
to bloc and riverpod users — under their state layer, the page “With riverpod
and bloc”. `solo` goes to riverpod users too: the page “solo under riverpod”,
`doc/riverpod.md`, — for the reader who has already taken `solo` into a
riverpod app: the controller bridge under a provider and its cost, without
comparisons with riverpod alone. Under a provider, no scenario of `vs-bloc.md`
produced a section where the controller would remove a workaround of riverpod
alone: where order is needed, riverpod alone answers with a lock, one or two
fields and a couple of checks, in roughly the lines the bridge costs, and in
the other scenarios it keeps its own answer — writing `SignedOut`,
`try`/`finally`, `ProviderObserver`. The core goes to bloc users with the
section “A handler that restarts” of the page “With riverpod and bloc”: the
`watch` bridge, a job where the handler takes several steps over resources, and
a plain statement that for one call a stream with `onCancel` is enough. There
is no separate core page about bloc: bloc alone can stop work on
`restartable()` and `close()` with such a stream, and where the job is
stronger — steps over resources — bloc has nothing to do with it. `solo` goes
with the page “solo under bloc”, the `solo` `doc/bloc.md`, — the controller
under bloc in the scenarios where it removes workarounds of bloc alone, with
the cost of the layer, and each scenario links to its own version without bloc
in `vs-bloc.md`. The path is shown, and there is no call to switch.
(2026-10-31; `2026-10-30-prospects-review.md`, “Comparison of the two
reviewers”, “Where they agreed”, item 4, “What I propose to the owner”, item 6;
`2026-10-31-dont-do-report.md`, M4, L5. Extended 2026-11-02 on the owner's
word; `2026-11-02-riverpod-page-design.md`. Extended 2026-11-04 on the owner's
word of 2026-11-03 “how async_job and solo can help in working with bloc and
riverpod… without replacing bloc with solo”; `2026-11-03-bloc-pages-design.md`.
Revised 2026-11-04 on the owner's word “we don't need to try to impose
ourselves on bloc?” and “yes, we remove it”: the core page about bloc was
removed, and the `solo` page was narrowed;
`2026-11-04-core-bloc-page-rework-design.md`. Revised 2026-12-07 on the owner's
word “take option 1: keep the bridge and the cost”: the sections about the
camera, the form and the cost were removed from the page “solo under riverpod”,
and this word overrides decision 142 on the deferred restructuring of pages;
`2026-12-07-riverpod-page-narrowing-design.md`,
`2026-12-07-riverpod-page-bridge-design.md`.)

**142. Restructuring of pages waits for the 1.0 release and outside readers.**
The cancellation rules gathered on a separate page, split `jobs.md`,
`state.md`, `errors.md` and `accumulation-rules.md`, the `flutter_solo` README
sections on a separate page, and the rest from the page tables of both reviews
are the same proofreading as in decision 132: it looks for what only an outside
reader will notice. Accuracy is fixed before a release, density on complaint.
(2026-10-31; `2026-10-31-async-job-project-review.md`, D3, sections 6 and 7;
`2026-10-31-solo-project-review.md`, sections 6 and 7; raised D11 and D12
2026-11-06, `2026-11-06-async-job-1-0-1-docs-review.md`.)

**143. The agent's habitual mistakes from the pre-1.0 review are stated in the
README and in the prose of pages, not in new sections of `mistakes.md`.** A
section of that page quotes the first attempt and the answer from another page,
and `mistakes_page_test.dart` holds that they stand there in full. `await` on a
job and the rules' refusal at start are in the README, `emit` from `catch` is
in the prose of the section on `catch`. (2026-10-31;
`2026-10-31-solo-project-review.md`, A1, A2, A4.)

**147. The short entry of the core README stays in its form.** “Why a job” is
named both by the third paragraph of the README and by the first line of
“Guides”: the first screen leads the reader who does not scroll further, the
table the one looking for a page, and both describe one page in the same words.
“Walking away from a call” opens with code: the problem is stated by its first
comment, and Quick start has already posed it in prose. The blank line in the
“What the cells leave out” list of `reference.md` does not break the list — by
CommonMark it is one loose list — and separates the members that wait and start
from the registration callbacks. (2026-11-06;
`2026-11-06-async-job-1-0-1-docs-review.md`, D4, D6, D10;
`2026-11-04-core-readme-entry-design.md`.)

**148. The hand-written `Lock` in “Finishing an in-flight write before
restarting” of `vs-bloc.md` stays rather than being replaced by a ready-made
package.** It shows how the barrier is built inside. (The owner, 2026-11-07;
`2026-11-07-bloc-vs-solo-debate-report.md`,
`2026-11-09-vs-bloc-fairness-report.md`.)

## Not fixed on a review verdict

Review verdicts without a separate word from the owner. The argument is the
same as for the decisions above: a new fact, not a repeat.

**81. An unnamed job prints as `Job()`.** `Job()` appears in the traces of the
pages. Since 0.3.0 the caller names the continuation, the `shared` handle and
the `ctx.each` child through `key` and `describe`, and without `describe` they
print as `Job(then)`, `Job(shared)` and `Job(each)`. (2026-10-20;
`2026-10-20-async-job-project-review.md`, L10;
`2026-10-22-async-job-project-review.md`, L1.)

**82. Core tests wait real milliseconds.** There was no flakiness; moving to
`fakeAsync` where order matters happens as these tests are edited. (2026-10-20;
`2026-10-20-async-job-project-review.md`, L14.)

**83. `ctx.run` throws synchronously when the child's rule throws.** The same
holds in the core: a launch refusal arrives as a throw at the call site. Stated
on `children.md`. (2026-10-20; `2026-10-20-solo-project-review.md`, L7.)

**84. Linear operations on short lists in `solo`.** The controller's listeners
are short, and there is no measurement where this shows. The queue no longer
falls under the decision: the review of 2026-11-12 measured `clear` of 40 000
jobs at 3–7 s, and the queue became a linked list where a job holds its own
place — enqueue, removal and launch in O(1), guarded in `queue_test.dart`. In
the pool's queue, choosing the next job costs `O(log R)` in the number of
candidates, and jobs of busy keys cost nothing. Searching the queue also left
the decision: a `droppable`, `keepLatest` or `restart` policy asks for the jobs
of its key, the accumulator for its groups, through an index kept by the queue
(20 000 enqueues with `droppable` — 26.5 s before it, 0.19 s with it). What
remains a scan is `lastJobWhere` and `removeWhere` with a user predicate. In
`SoloLanes` each pump pass walks all declared lanes and pools, the empty ones
too, — `O(L)` in their number. Lanes and pools are declared in the constructor,
there are no more simultaneously running roots than the sum of the declared
slots of lanes and pools, and each root has as many children as it would have
in `Solo`, so the premise holds; a lane per key on the fly would change it. The
jobs a controller runs left the decision too: one root may run thousands of
children at once, whatever the lanes and pools, and each one that ended was
removed from the list `_running`, which searched it and moved the rest down —
64 000 children took 7 s to end where the core took 0.3 s. `_running` is an
identity `LinkedHashSet` since then, in the order the jobs started, and each
walk of a write takes a snapshot of its own. The walks stay linear in the jobs
started since the set last grew: it does not shrink when jobs end, so after a
burst each write walks the slots of the burst — after 64 000 children about 0.1
ms a write, for as long as the controller lives; a rebuild waits for a
measurement that asks for it (the owner's word on 2026-12-13 “only the set, in
2.2.2”). Cancellation callbacks and listeners of a core job do not fall under
this decision: one job can have thousands of simultaneous `abandonable` calls,
and removing them is done in O(1). The job's cleanup stack `_cleanups` stays a
list: things are removed from it rarely — by the `onDispose` remover and at the
end of a value's release — and `disown` searches it in order anyway.
(2026-10-20, 2026-10-21, 2026-11-11, 2026-12-13;
`2026-10-20-solo-project-review.md`, L10,
`2026-10-21-async-job-project-review.md`, L1; L1 was raised again 2026-10-21;
lanes — `2026-11-10-solo-lanes-design.md`; queue —
`2026-11-12-solo-project-review.md`, C1 Fable and S1 Astra; search —
`2026-11-12-queue-key-index-report.md`; running jobs —
`2026-12-12-project-review.md`, N3 of the `solo` code.)

**88. A handle made after the answer is insured twice.** It sets `_observed` on
itself, and `_reportUnobserved` will return at the mark anyway. The
continuation is built the same way, and the answer is not the only reader of
`_observed`. (2026-10-20; `2026-10-20-api-0-3-0-code-report.md`, N2.)

**89. The refusal of `shared()` on a job with `then` advises `shared()` on each
branch.** The advice is about how to branch from the start, and with `then`
first too; the page and the tests hold the text. (2026-10-20;
`2026-10-20-api-0-3-0-code-report.md`, N3.)

**90. A failure of a `runAll` branch that the group threw into the parent's
body is answered twice if the branch has a `shared()` handle.** These are two
jobs: the parent let the failure out of its body and answers for its own
failure, the handle carries the branch's failure. One error — one answer on
every job that carries it and that nobody observed, like `onError` in item 18.
With `then` on a branch it was so before 0.3.0 too. (2026-10-20;
`2026-10-20-api-0-3-0-code-report.md`, L4.)

**93. `--` instead of a dash in internal code comments stays.** It is ordinary
writing in plain `//` and in `///` of private members; dartdoc does not show
them. Public dartdoc uses the dash. (2026-10-21;
`2026-10-21-solo-project-review.md`, L6.)

**94. The `AccumulationTiming` constructors are not `const`.** They check the
duration and throw `ArgumentError` in release too; moving the check into
`assert` would remove it where it is needed most. (2026-10-21;
`2026-10-21-solo-project-review.md`, L2.)

**108. The sentence that `ctx.disown` looks up the value by identity stands on
`cleanup.md` and on `cleanup-rules.md`.** The first page introduces `disown`,
and without the rule the call on it would be wrong; the second speaks of the
same call in the registration contract. (2026-10-24;
`2026-10-24-split-pages-reread-review-2.md`, D8.)

**110. The “The page” guard in `state_rakes_test.dart` looks for pieces of all
“### The first attempt” sections of the `state.md` page in both first-attempt
files.** The pieces are multiline, and an accidental match is no threat;
separating the sections by `##` means editing the shared `page_code.dart` in
four copies for the sake of one guard. (2026-10-27;
`2026-10-27-notice-recipe-design.md`, review of the work, finding 14.)

**149. `discarded_outcome` does not stay silent where `outcome_after_await`
reports the same line.** On `await job.done;` after a wait with a discarded
outcome both diagnostics stand, and the README of rule 2 says that the answer
is an early read with the outcome put to use. Silence from the first would hide
a discarded outcome from someone who turned the second rule off. (2026-11-09;
`2026-11-09-done-lints-report.md`, review of the work, finding 4.)

**150. `outcome_after_await` takes `(job).done` as the job leaving and stays
silent.** Nobody writes parentheses around a local variable before its member,
and stripping parentheses is one more branch in the reference search for a form
that does not occur in code. A context in parentheses, `(ctx).run(...)`, is
another matter: every rule takes it, since one line in their common helper does
it, and without it `bare_await` gave a false report (task 45, 2026-12-17).
(2026-11-09; `2026-11-09-done-lints-report.md`, review of the work, finding 8.)

**151. `discarded_outcome` does not look for the expected type of a function
that is returned from another function or put into a collection.** There the
type is set by the return type of the outer function or by the element type,
and each form is its own search branch, while a callback is rarely passed that
way; the README names both forms among what the rule does not see. The rule
does go through parentheses, `?:`, `??` and assignment. (2026-11-09;
`2026-11-09-done-lints-report.md`, narrow review ffc6b5b6, finding 2.)

**152. `discarded_outcome` on analyzer 12 does not see `.new(...)` of a generic
class.** There the constructor parameter stays without the type argument
substituted, and `Future<T>` does not look like `Future<void>`; on analyzer 14
the rule catches it. This is only a miss on the floor, and substituting by hand
is one more branch for a form that already works on the current SDK.
(2026-11-09; `2026-11-09-done-lints-report.md`, second narrow review e9050ba1,
finding 3.)

**168. A key whose `==` or `hashCode` throws in the pool's `_release` leaves
the key busy.** The exception leaves `_onJobFinished` in the `finally` of the
`_SoloJob.finished` method; the core catches it, but the rest of the `finally`
does not run. Such a key has already passed `_insert` and `_takeNext` and threw
later: this is the user's broken `==`, and the lane has the same class of
failure in `_takeFirst` and `_byKey._unlink`. The fix, if such a key turns up,
is `try`/`finally` around `_release`. (2026-11-27;
`2026-11-27-solo-pool-report.md`, branch review, M3.) The same goes for a key
whose `hashCode` itself calls the queue API: `queue.remove(b)` from a
`hashCode` that the pool asks while removing `b` removes it twice and fails
with `Null check operator used on a null value`. A key with a side effect in
`hashCode` is a broken key too; there is no protection on the queue's path. The
owner's decision. (2026-12-02;
`2026-12-02-solo-debug-line-nested-claims-report.md`, finding 8 of review
`07e8f8f`.)

**169. `// ignore: use_to_and_as_if_applicable` on `makeQueue()` in
`lane.dart`.** The method makes a queue for the core rather than turning the
core into one — the comment above it says so; the name `toQueue` or `asQueue`
would be untrue for the sake of a lint. (2026-11-27;
`2026-11-27-solo-pool-report.md`, branch review, З1.)

**170. Pool tests whose missing check is held by a neighbouring test.**
“restart leaves the running jobs of other keys alone” looks only at
`isCancelled`: the start after the end is held by “restart cancels the running
job of the key and starts after its end”. The lane's debug line guard takes an
idle pool: a busy one is held by the microtask guard. `laneTurns` leaves
`close` hanging on a gate that never opens: it is real async without timers,
and the hanging future bothers neither it nor its neighbours. (2026-11-27;
`2026-11-27-solo-pool-report.md`, branch review, З2–З4.)

**171. A field to which one constructor writes `pool(...)` and another
`lane(...)` is treated by the lints as a pool.** They report waiting for one's
own queue in both cases, only the message text changes, and such code is rare;
telling the constructors apart would be one more table in `context.dart`.
(2026-11-27; `2026-11-27-solo-pool-report.md`, branch review, З5.)

**172. `async_job_lints` 0.2.4 is a patch, although it changes what the
published `solo_lints` 0.3.1 reports.** 0.3.1 takes it through `^0.2.3`:
waiting for one's own pool moves from `bare_await` and `discarded_outcome` to
`await_own_queue` with the lane message, `key_per_request` and
`ignore_failure_hides_bugs` see the pool, the false `outcome_after_await` about
a pool's `job` goes away. For a 0.3.1 user this is a fix, and a new warning on
code that used to pass happens only for pool code written against `solo` 2.1.0
before 0.2.4 came out. A minor 0.3.0 would leave the users of the `solo` README
(`solo_lints: ^0.3.0`) on 0.2.3 with a false warning until the next `solo`
release. The 0.2.4 section of `CHANGELOG.md` says what 0.3.1 sees with it.
(2026-11-27; `2026-11-27-pool-releases-prep-review-report.md`, В1.)

**173. The pool texts of the lints stay in `main` until their release.** The
pool parts of the `async_job_lints` and `solo_lints` READMEs and the
“Unreleased” sections of their changelogs came into `main` with the pool and
reach the site with the push of the `solo` 2.1.0 bundle, before the lints
themselves; the `pool-lints-release` branch keeps only the versions and the
section headings outside `main`. Taking the texts away would mean rewriting
what was merged for the sake of a window that the lint bundles close; the
window is kept short. (2026-11-27;
`2026-11-27-pool-releases-prep-review-report.md`, В2.)

**174. The strict `trace mutations` does not check the catching step.** A line
of `model/solo/trace/mutations.txt` holds the outcome — `caught` or `missed` —
and that is what the run checks; the log and the step in the reason are for
reference, and the table's header says so. (2026-12-01;
`2026-12-01-solo-model-trace-check-report.md`, final branch review.)

**175. A targeted log counts if the mutant rejected it at any step.**
`trace push` prints the step, and the shape of the scenario — the place it was
written for — is held by `model/solo/trace/test/targeted_test.dart`.
(2026-12-01; `2026-12-01-solo-model-trace-check-report.md`, final branch
review.)

**176. The ceilings of the `trace` job — 10 minutes for the job and 8 for the
check step — stay.** The first run on GitHub reached the check step in half a
minute, and the job finished in 2 min 36 s, so the step will hit its ceiling
before the job does. They are raised if setup is left with less than two
minutes: the ceiling of the whole job also cancels the `trace-logs` upload on
`failure()`, while the step's ceiling does not. (2026-12-01;
`2026-12-01-solo-model-trace-check-report.md`, final branch review and step 8
of the plan.)

**177. Writing the state after a cancellation from the `emit` line stays.**
`throwIfCancelled()` in `emit` stands before the debug line, and a `Solo.debug`
callback that cancels the job from that line does not stop it from writing the
state once; the next checkpoint throws. This happens only with a debug callback
that calls the API, and costs one write. (2026-12-02;
`2026-12-01-solo-model-call-windows-design.md`, design review, finding 11.)

**178. A pump that a callback lets run by flushing microtasks does not wait for
the call's job.** A `Solo.debug` callback under `fake_async` that flushes
microtasks (`flushMicrotasks`, `elapse`) starts, in the middle of the call, a
pump scheduled before the line. That pump takes a marked job that the call is
about to remove: `_takeFirst` does not look at the mark. On the `close` line
the root thus manages to finish with `Done`. Without flushing inside the
callback, microtasks do not run until the end of the synchronous call, and
neither job end handlers nor ordinary code reach this point: only a test lets
time pass in the middle of a call. The owner's decision. (2026-12-02;
`2026-12-02-solo-debug-line-claims-report.md`, finding 10.)

**179. `onClose` from flushing microtasks in a callback arrives before the end
of a job whose outcome is decided.** On the `remove`, `duplicate of` and
`enqueue …: closed` lines the job is already unlinked from the queue but not
yet finished. `close()` from such a line waits for nothing and finishes on a
microtask; a callback under `fake_async` that flushes microtasks gets `onClose`
with `isFinished == false`. Without flushing, the job finishes before this
microtask. The reason is the same as for decision 178. The owner's decision.
(2026-12-02; `2026-12-02-solo-debug-line-claims-report.md`, finding 11.)

**180. A genuine cascade cause passed by hand passes for the cascade itself.**
The core's cascade goes through the children one at a time; the `onCancel` of
the child it reached first can itself cancel a sibling with
`ParentCancelReason(cause: <the parent's cancellation>)`. The call's claim
takes a cancellation with such a `cause` for the cascade: the sibling finishes
at once, with the same reason the cascade would give, only a moment earlier.
They can be told apart only by a closed cascade mark in the core — that is new
`async_job` API for an outcome that does not change. A cancellation with a
different `cause` waits for the cascade. The owner's decision. (2026-12-02;
`2026-12-02-solo-debug-line-nested-claims-report.md`, finding 3 of review
`07e8f8f`.)

**181. A descendant that `takeTree` did not catch, under a root that entered a
section after being taken, is free.** A root of the `cancel` kind enters an
`uncancellable` section only after the call has taken it; a child launched
after that does not belong to the call: the root's cancellation, which the
section will hold, will not reach it at once. A cancellation from a handler
finishes it with its own reason. Descendants that `takeTree` caught wait for
the call, as before. A boundary of the design the owner approved. (2026-12-02;
`2026-12-02-solo-call-claims-reach-design.md`, B2.)

**182. The reason of a child refused under a descendant is a different instance
from the cancellation the descendant later finishes with.** A child under a
root that the call is about to cancel is refused with the very cancellation the
call will ask of the root. Below the root the core's cascade builds each
descendant's cancellation at the moment of the cascade, and the refusal builds
it in advance, along the same links: the `ParentCancelReason` chain is the
same, the instance is different. The second child of the same descendant gets
the same instance as the first. A match would require the core to take the
descendant's cascade cancellation from the domain. A boundary of the design the
owner approved. (2026-12-02; `2026-12-02-solo-call-claims-reach-design.md`,
“Owner's choice”.) A descendant's body that lets the refusal out before the
cascade arrives finishes the descendant with this very instance: by decision
187 the root finishes that way too. The cascade then finds the descendant
already cancelled. Added 2026-12-08 on finding 7 of the repeat reach review in
`2026-12-02-solo-call-claims-report.md`.

**183. Under a root that `restart` holds for `close`, a child starts.** `close`
from the `restart` line waits for the root in the `restart` queue; a child
launched there while the root is with `restart` starts: `restart` has no
cancellation of its own with a reason. The same launch after `restart` has let
go of the root and handed it to `close` is refused. A boundary of the design
the owner approved. (2026-12-02; `2026-12-02-solo-call-claims-reach-design.md`,
D.)

**184. A `cancelAll` that failed on a broken key has already refused a child
with a cancellation that will not come.** Clearing the queue, which threw on
the key's `==` or `hashCode` (decision 168), leaves running roots uncancelled.
A child refused under such a root during the clearing finished with
`Cancelled(parent)` with the `cancelAll` reason, and the root goes on. A key
that throws is the user's error, and the call exits from it with an error. A
boundary of the design the owner approved. (2026-12-02;
`2026-12-02-solo-call-claims-reach-design.md`, D.)

**185. Under a job the call is about to cancel, only children are refused.**
The core's `childRefusal` concerns launching children: `run`, `start`, `each`,
`runAll`. `join`, `abandonable`, `pause`, `uncancellable`, `check` and reading
`state` under such a job go on during the call, and after the call throw its
cancellation. Refusing them in advance would mean adding a second member in the
core for each of these doors. A boundary of the design the owner approved.
(2026-12-02; `2026-12-02-solo-call-claims-reach-plan.md`, finding 11 of the
plan review.)

**186. A child launched in the middle of the core's cascade starts, as it would
without a call.** The core's cascade walks the children one at a time. A child
that the cascade's code launches under a branch the cascade has not reached yet
starts, and the root waits for it: the same happens after a plain
`root.cancel()`, without a call. By the start of the cascade the call has
handed the root to the core, and a fix here would change the core's cascade,
not the claim. The call does not take the descendants of a root that holds a
deadline not its own in a section (C2): they are free, as in decision 181. The
owner's decision. (2026-12-02; `2026-12-02-solo-call-claims-report.md`, finding
1 of the reach review.)

**187. A body that throws its own cancellation after a child's refusal finishes
the root with it.** A child under a root that the call is about to cancel is
refused with the call's cancellation; the root's body catches the refusal and
throws its own. The root finishes with the body's cancellation, and the child
with `Cancelled(parent)` with the call's reason, which the root will not finish
with. Of the same kind as decision 184: the child is refused with a
cancellation that will not come, and the user's body is to blame. A body that
lets the refusal itself out finishes the root with it. The owner's decision.
(2026-12-02; `2026-12-02-solo-call-claims-report.md`, finding 5 of the reach
review, second scenario.)

**188. Liveness of the `solo` queue model is not checked with the `cancelAll`
frame.** A pump step is possible only between external calls, and under weak
fairness an endless series of external `cancelAll` calls, each with its own
frame, starves the pump: a loop without end on a closed queue with work that
refuses cancellation. There is no such loop in code: between two external calls
Dart runs microtasks and the timers that are due. Strong fairness of these
steps removes the loop, but the `full`-tier mutations ran with it for 3 h 16
min instead of 4 minutes, and the `livefix` liveness did not finish in four
hours. So the liveness configurations do not carry the `all` frame; safety with
it is checked by `queue`, `two`, `both` and `frames`. The owner's decision.
(2026-12-06; `2026-12-05-solo-model-call-windows-review-report.md`, I1.)

**189. `ClaimHolds` of the `solo` queue model does not distinguish who finished
the job.** The invariant sees how the job held by the call finished, not who
finished it: a nested `cancel()` from the `cancelAll` window gives the same
“manual” reason as the call itself, and breaking into a taken job is caught
only in the `keep` frame. For a finished job `View` carries only “finished by
close”, not the reason itself, and two such jobs with different reasons merge;
`ClaimHolds` is checked in the very step that finishes the job, so the merge
after it hides no violation. A “finished by whom” ghost and the reason in
`View` would add state in all configurations, and the model is already at the
CI ceilings. The owner's decision. (2026-12-06;
`2026-12-05-solo-model-call-windows-review-report.md`, M2 and M4.)

**190. `doc/lanes.md` does not qualify the lines produced by a `Solo.debug`
callback that calls the API.** The document says that a read at the moment of a
write does not get the overwrite line. A `state:` line callback that wakes a
job of another lane gives that line to such an `emit` too, and rightly so: the
write of that lane is lost. A note about a callback that calls the API would
confuse the reader of an explanatory document for the sake of a case that
ordinary code does not have; the behaviour is held by the tests of the
`state from the state line` group in
`packages/solo/test/debug_reentry_test.dart`. The state corrections `ifFailed`
and `ifCancelled` do not warn about overwriting and never did: the warning is
about `emit`. (2026-12-10;
`2026-12-10-solo-debug-line-close-and-overwrite-report.md`, review, finding 3.)

**199. What a debug callback does by calling the API is outside the version
promise, and it leaves the engine consistent.** The `Solo.debug` and
`Job.debug` lines are written synchronously in the middle of the call that
writes them: `enqueueJob`, `close`, `cancelAll`, a write of the state, a step
of the pump, the start, cancellation and end of a job. Each line is said once
the call has written what a nested call reads, so whatever a callback calls
there leaves the engine consistent: `debug_reentry_test.dart` of `solo` and the
tests of the channel in `debug_test.dart` of the core hold it. The order and
the outcome of that call and of its own are not promised: the “Versions”
sections of both READMEs, the dartdoc of both callbacks, `doc/diagnostics.md`
of `solo` and `doc/error-rules.md` of the core say so. Decisions 177, 178, 179
and 190 rest on the same ground. The owner's decision. (2026-12-14;
`2026-12-12-project-review.md`, architecture N3; tasks 8 and 19.)

**191. A branch of `runAll` cancelled before anyone ran it does not move an
engine's refusal of a later branch to the call.** In
`runAll([cancelled, foreign])` the cancelled branch counts as started, so the
`ArgumentError` for the foreign one comes through the future and stops the
group, while `runAll([foreign])` throws it from the call. The dartdoc of
`runAll` says a refusal only the adoption can give may come after some branches
have started, and a branch an engine's `canStart` turned away behaved the same
way before. So does a job `solo` queued and cancelled there: `solo` refuses it
in its own `startChild` as the branch is taken in, so in `runAll([sound, it])`
the `StateError` comes through the future after the sound branch has started,
as it does for a job still waiting in the queue. A check before the first start
would need a hook the engine protocol does not have. (2026-12-13; review of the
fix for a child cancelled before its run, finding 2 and round 4.)

**192. The core keeps a child cancelled before its run as long as the parent's
outcome.** `ctx.start` of such a child links its cancellation to the child in
the parent's `_outcomeChild`, which keeps the handle as long as both the parent
and that `Cancelled` are reachable. Every child that ends `Cancelled` after its
start is kept the same way: one entry, gone with the parent, and the outcome of
the parent's body needs it. (2026-12-13; review of the fix for a child
cancelled before its run, finding 3.)

**193. A parent of another engine takes a cancelled job of `solo` as
cancelled.** The core asks no `adoptedBy` of a job cancelled before anyone ran
it: an engine released before that path, `solo` 2.2.1 among them, takes the job
there and writes its lane and its parent on a job that is over, and a patch of
the core reaches it. So the refusals of such a job live in the engine's own
`startChild`, which only a parent of that engine runs: under a parent of the
core or of scopo, a cancelled job of `solo` hands back its cancellation where
an uncancelled one is refused with `ArgumentError`. Nothing starts and nothing
is written. Asking the engine on that path is a change of the engine protocol
and waits for a minor of the core. The owner's decision. (2026-12-13; review of
the fix for a child cancelled before its run, round 3.)
