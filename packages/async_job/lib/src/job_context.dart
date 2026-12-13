part of 'job_base.dart';

/// What a job body sees in the core: cancellation, waiting and children.
///
/// Once the job has accepted a cancellation, the members that wait or start
/// something throw that [Cancelled]: [check], [abandonable], [join], [pause],
/// [uncancellable], [onCancel], [run], [runAll] and `each`. The members that
/// only register do not — [onDispose], [onDiscard], [disown] and [unattended]
/// go on working, so a body that has just been cancelled can still put what it
/// holds on the cleanup stack, and still hand out a stop nobody waits for — and
/// neither do [child], [log], [job] and [heldCancellation]: [child] only makes
/// a child, and the members that start one are the ones that refuse. What a
/// cancellation arriving *during* a call does to that call is the call's own
/// business: see [abandonable], [join], [pause] and [uncancellable].
///
/// A context that outlived its job — captured by a closure nobody awaited
/// — neither waits nor starts nor registers anything: every member throws
/// a [StateError] once the job has finished, except [check], [child], [log],
/// [job] and [heldCancellation]. While the core unwinds the cleanup stack the
/// same holds for the members that wait or start something, and for [check]
/// on a job that is not cancelled — but [child], [onDispose], [onDiscard],
/// [disown] and [unattended] go on working, because a value arriving that late
/// is put on the stack the core is unwinding, and a disposer may hand out work
/// nobody waits for.
abstract interface class JobContext {
  /// Gives up if the job was cancelled, or if a rule its engine adds stopped
  /// holding.
  ///
  /// `solo`, for example, gives up here once the rules of the job stopped
  /// holding.
  ///
  /// [join] is the same thing around a call. Reach for `check` where there
  /// is no call to wrap: a loop over work of your own, a `switch` after
  /// one.
  ///
  /// Legal after the job has finished, where it throws the [Cancelled] the
  /// job ended with, if any. While the core cleans up after the body it
  /// throws the cancellation of a cancelled job as well, so an action the
  /// body walked away from that polls `check` to stop sees the cancellation
  /// it waits for. On a job that is not cancelled it throws a [StateError]
  /// there instead: the body is gone, and no rule is asked for it any more.
  void check();

  /// Runs [action] and waits for it, but no longer than this job lives.
  ///
  /// Throws [Cancelled] up front if the job is already cancelled or its rules
  /// no longer hold. If a cancellation arrives while [action] is in flight, the
  /// wait ends there with that [Cancelled], and [action] runs on: its result is
  /// dropped, and an error of its own goes to `onError` and on to the job's
  /// answer. **It ends the waiting, not the work:** for anything that must
  /// actually stop — a device, a download, a write — wait for it with [join]
  /// and hand the cancellation to it through the `onCancel` of that call.
  ///
  /// ```dart
  /// final db = await ctx.abandonable(
  ///   Database.open,
  ///   discard: (db) => db.close(),
  /// );
  /// ```
  ///
  /// [dispose] runs whatever the outcome, [discard] unless the job ends
  /// [Done], and passing both is an [ArgumentError]. A value that did not reach
  /// the body is released without a condition, at once.
  ///
  /// See [Stopping the operation](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#stopping-the-operation)
  /// on the cancellation page and
  /// [A value that comes late](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cleanup-rules.md#a-value-that-comes-late)
  /// on the cleanup rules page.
  Future<T> abandonable<T>(
    FutureOr<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
  });

  /// Runs [action], waits for all of it, and gives up only afterwards.
  ///
  /// For a call that must not be left in flight: a device command, a write
  /// already on the wire. A cancellation arriving while [action] runs is
  /// accepted at once, but the waiting is not cut short: when [action] comes
  /// back, this throws that [Cancelled], and if none arrived, it returns
  /// [action]'s value. Throws [Cancelled] up front if the job is already
  /// cancelled or its rules no longer hold. An error from [action] is thrown
  /// as it is, cancelled or not — **so await this call:** a body that walked
  /// on lets that error reach a future nobody awaits, and Dart hands it to the
  /// zone, past the job's observer.
  ///
  /// [onCancel] hands that cancellation to the call's own stop until [action]
  /// hands this call its value or error, as [JobContext.onCancel] does; a
  /// `Job.isCancellationError` filter can name what the stopped call throws.
  ///
  /// ```dart
  /// await ctx.join(() => device.write(chunk, stop), onCancel: stop.cancel);
  /// ```
  ///
  /// The value is dropped when the job gives up, unless [dispose] or [discard]
  /// takes it; passing both is an [ArgumentError]. One that did not reach the
  /// body, whatever the checkpoint after [action] threw, is released before
  /// that is thrown, so the next job starts with the resource gone; one that
  /// did goes on the cleanup stack, as in [abandonable]. An error from the
  /// disposer goes to `onError` and on to the job's answer, and what the
  /// checkpoint threw is thrown all the same.
  ///
  /// See [A token through `onCancel`](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#a-token-through-oncancel)
  /// on the cancellation page.
  Future<T> join<T>(
    FutureOr<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    void Function()? onCancel,
  });

  /// Runs [action] with the cancellation held back, and waits for it.
  ///
  /// For a step that cannot be taken back: a payment on its way to the server,
  /// a write already on the wire. While [action] runs the job accepts no
  /// cancellation it may refuse, so neither an [onCancel] callback nor a child
  /// hears one, and the core waits for the body. Throws [Cancelled] up front
  /// if the job is already cancelled. **Held, not refused:** the job accepts
  /// the cancellation as the section closes and still ends cancelled, so what
  /// has to happen after the step anyway belongs inside the section.
  ///
  /// ```dart
  /// final receipt = await ctx.uncancellable(() => api.pay(order));
  /// ```
  ///
  /// Sections nest, and only the outermost lets a held cancellation through,
  /// even if [action] throws. A cancellation the job cannot refuse, such as a
  /// rule an engine adds, is not held: the job ends with its reason, and the
  /// held one never lands. Always await this call: the section belongs to the
  /// job, not to the future.
  ///
  /// See [Holding the cancellation back](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#holding-the-cancellation-back)
  /// on the cancellation page, and
  /// [Unregistering inside the action](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cleanup-rules.md#unregistering-inside-the-action)
  /// on the cleanup rules page for a hand-over and its [disown] in one section.
  Future<T> uncancellable<T>(FutureOr<T> Function() action);

  /// Waits for [duration], or until the job is cancelled.
  ///
  /// A checkpoint that takes time: it throws [Cancelled] up front if the job
  /// is already cancelled or its rules no longer hold, and a cancellation
  /// that arrives during the pause ends it there, with that [Cancelled].
  /// Without a [duration] it comes back on the next turn of the event loop,
  /// as a timer of zero length does; a negative one counts as zero. Use it
  /// wherever a body would write `Future.delayed`, which is no checkpoint and
  /// cannot be cancelled.
  ///
  /// ```dart
  /// while (true) {
  ///   await ctx.join(sync);
  ///   await ctx.pause(const Duration(minutes: 5));
  /// }
  /// ```
  ///
  /// Inside [uncancellable] a cancellation is held until the section ends,
  /// and the pause runs its whole length. During cleanup this throws a
  /// [StateError], as [abandonable] does: a disposer that has to let time pass
  /// awaits a plain `Future.delayed`. Only a cancellation ends a pause early:
  /// one the body walked away from runs to its end, timer and all, when the
  /// job ends some other way.
  ///
  /// See [A pause of the job](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/time.md#a-pause-of-the-job)
  /// on the time page.
  Future<void> pause([Duration duration = Duration.zero]);

  /// Registers [callback] to run the moment the job accepts a cancellation,
  /// before the body itself learns about it.
  ///
  /// Returns a function that unregisters it; callbacks run in the order they
  /// were registered, each once. This is how a cancellation reaches something
  /// that can really stop: a device's own cancel token, an HTTP client's
  /// abort, a subscription. Throws [Cancelled] if the job is already
  /// cancelled, and so does a registration made from a callback, which runs in
  /// a job cancelled by then. An error thrown by [callback] goes to `onError`
  /// and on to the job's answer; the cancellation itself is not affected and
  /// the other callbacks still run.
  ///
  /// A stop for one call goes to the `onCancel` of its [join], which lets go
  /// of it as the call ends; this one is for a stop that outlives a call.
  ///
  /// ```dart
  /// await ctx.join(() => device.write(chunk, stop), onCancel: stop.cancel);
  /// ```
  ///
  /// [callback] is synchronous, and only what it throws synchronously is
  /// caught: the future an `async` one returns is awaited by nobody, and its
  /// failure goes to the zone it happens to run in, past any observer. For
  /// something that stops asynchronously, hand the work to the core:
  /// `ctx.onCancel(() => ctx.unattended(device.stop))`.
  ///
  /// See [A token through `onCancel`](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#a-token-through-oncancel)
  /// and [A stop that takes time](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#a-stop-that-takes-time)
  /// on the cancellation page.
  void Function() onCancel(void Function() callback);

  /// Registers [disposer] to run when the job ends, whatever the outcome.
  ///
  /// The core unwinds the stack after the children and before the outcome, last
  /// registration first, and it waits for every disposer. Returns a function
  /// that unregisters this one; calling it twice, or after the disposer has
  /// run, is safe.
  ///
  /// A disposer runs outside the body: nothing cancels it and nothing
  /// interrupts it, so keep it short and unconditional. It must not wait
  /// for its own job — `job.done`, `job.value` and `job.cancel()` all
  /// complete after the cleanup that would be waiting for them.
  void Function() onDispose(FutureOr<void> Function() disposer);

  /// Registers [disposer] to run unless the job ends [Done]: when it is
  /// cancelled, or fails.
  ///
  /// For what the body returns or hands outside; everything else — a
  /// lock, a temporary file, a subscription — takes [onDispose], or it
  /// leaks on the successful path where no test on cancellation will see
  /// it. The outcome decides, not the value: a body that ends [Done]
  /// without returning what it registered here disposes of it itself.
  /// Returns a function that unregisters it.
  ///
  /// The registration goes nowhere with the value: it is settled by the
  /// outcome of the job that made it, so a job that took the value — a
  /// parent awaiting [run], a caller holding [Job.value] — registers its
  /// release itself, on the call, `ctx.run(child, discard: ...)`. A job that
  /// returns nothing hands that nothing over all the same: it ends [Done],
  /// and a registration made here never runs. In a branch of [runAll] the
  /// hand-over is the group's to declare: once the group has handed the
  /// values to the caller this does not run, whatever the branch ends with.
  ///
  /// See [Choosing the callback](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cleanup.md#choosing-the-callback)
  /// on the cleanup page and
  /// [What a group hands back](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/groups.md#what-a-group-hands-back)
  /// on the groups page.
  void Function() onDiscard(FutureOr<void> Function() disposer);

  /// Drops the cleanup registered for [value] by [abandonable], [join] or
  /// [run].
  ///
  /// Returns whether anything was dropped. The lookup is by identity, so pass
  /// the very object the body was handed. What an equal one finds depends on
  /// the value and the platform: `identical` answers by value for numbers of
  /// one type and for `bool`s, and on some platforms for strings and records,
  /// so an equal value of that kind may drop a registration somebody else
  /// made. A resource such a value stands for is registered with [onDispose]
  /// or [onDiscard] instead. Registrations made by those two carry no value
  /// and are invisible here — they are dropped by the function those members
  /// return; an unknown value is not an error. With two registrations for one
  /// value the top one goes, one per call.
  ///
  /// Stands next to the hand-over: before it, when the hand-over is synchronous
  /// and may throw after its own work (`emit` of `solo`, for example), and
  /// inside the same uncancellable section, when it is asynchronous.
  bool disown(Object value);

  /// Makes an unstarted child that the engine of this job accepts, for [run],
  /// [start] and [runAll].
  ///
  /// The way to make a child for code that holds a context and does not know
  /// the engine behind it: a [Job.deferred] would do for the core, and an
  /// engine that owns its children, `solo` for one, turns it away.
  ///
  /// ```dart
  /// final rows = await ctx.run(ctx.child(load, key: 'rows', timeout: limit));
  /// ```
  ///
  /// Starts nothing and checks nothing, so it never throws for the state of
  /// this job: [run], [start] and [runAll] do the refusing, as they do for any
  /// child. [timeout] is that of [Job.deferred]: counted from the start of the
  /// child's body, and zero or negative throws [ArgumentError] from here.
  ///
  /// The context that makes the child chooses its rules; the job that starts
  /// it, most often the same one, becomes its parent, which waits for it,
  /// passes it its cancellation and its observer. Until it starts, the child
  /// belongs to whoever holds it: no job waits for it or cancels it, its
  /// deadline does not run, its `done` does not complete, and it holds [body]
  /// and all it captured, so cancel one that will not start.
  ///
  /// In [JobContextBase] it is a [Job.deferred], a child of the core, whose
  /// context knows nothing of an engine's rules. An engine with a context or
  /// rules in [check] of its own, or children it owns, overrides it; `each`
  /// takes its child from there as well.
  ///
  /// See [Running a child](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/children.md#running-a-child)
  /// on the children page.
  @useResult
  ChildJob<T> child<T>(
    Future<T> Function(JobContext ctx) body, {
    Object? key,
    String Function()? describe,
    Duration? timeout,
  });

  /// Starts [child] right now, as a child of this job, ahead of whatever an
  /// engine would have put it through.
  ///
  /// Starts synchronously, then returns a future with the child's value after
  /// the child, its children and its cleanup finish; a child's error or
  /// cancellation reaches the future with its original stack trace. When the
  /// child succeeds while the parent's body is still active, the future checks
  /// the parent, for a cancellation and for the rules of its domain, and a
  /// check that throws takes the value with it. So a value the child hands
  /// over is registered on the call, with [dispose] or [discard], and not on
  /// the line after it: that line is never reached.
  ///
  /// ```dart
  /// final db = await ctx.run(connect, discard: (db) => db.close());
  /// ```
  ///
  /// [dispose] and [discard] work as in [abandonable], and passing both is an
  /// [ArgumentError] thrown before the child starts. Admission errors are
  /// synchronous: an [ArgumentError] for a handle that is not a job of this
  /// core or one an engine does not own; a [StateError] for any other job
  /// already started or finished, and for a call made after this job's body
  /// has ended or from [unattended] work; and the parent's own [Cancelled] if
  /// the parent is already cancelled. A job cancelled before anyone ran it is
  /// not refused as over: nothing starts; the future throws its cancellation.
  ///
  /// See [Running a child](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/children.md#running-a-child)
  /// and [When `ctx.run` refuses a child](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/children.md#when-ctxrun-refuses-a-child)
  /// on the children page, and
  /// [Registering on arrival](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cleanup-rules.md#registering-on-arrival)
  /// on the cleanup rules page.
  Future<T> run<T>(
    ChildJob<T> child, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
  });

  /// Starts [child] right now, as a child of this job, and leaves its outcome
  /// to whoever holds it.
  ///
  /// Starts synchronously and returns nothing: keep [child] itself to read its
  /// outcome. Nothing here observes it, so a failure of the child goes the way
  /// a failure nobody observed goes: to [JobAnswerer.onUnanswered] of its
  /// observer, otherwise to the zone, unless [Job.ignoreFailure] was called on
  /// [child]. A cancellation of the child goes nowhere. Neither changes the
  /// outcome of this job.
  ///
  /// The child is a child like one of [run]: the parent finishes only after
  /// it, the parent's cancellation cascades onto it, and a child created with
  /// `cancellable: false` refuses that cascade. A child with no observer of its
  /// own takes the parent's. A loop holds a parent whose body failed as well:
  /// a body that can fail keeps [child] and cancels it in `catch` before it
  /// rethrows.
  ///
  /// Admission errors are those of [run], and as synchronous. A job cancelled
  /// before anyone ran it is left as it is. A rule of the engine's domain that
  /// throws ends [child] [Failed], with [Job.ignoreFailure] called on it, and
  /// its error is thrown from here.
  ///
  /// `ctx.run(child).ignore()` is not the same: [run] observes the value of
  /// the child, and `ignore()` drops the error, so nobody answers for a
  /// failure and only [JobObserver.onError] hears it.
  ///
  /// ```dart
  /// ctx.start(Job.deferred<void>((ctx) => sendReport(rows)));
  /// ```
  void start(ChildJob<Object?> child);

  /// Runs [children] side by side and stops the rest as soon as one of them
  /// goes wrong.
  ///
  /// Starts every child synchronously, in the order of the list, and returns
  /// their values in that same order. As soon as the body of a branch ends in
  /// anything but a value, the other branches are asked to stop with
  /// [SiblingCancelReason], and the group throws a real failure if there is
  /// one, otherwise the first cancellation that arrived.
  ///
  /// Admission errors are those of [run], and the same handle twice is an
  /// [ArgumentError]. A refusal found before the first start starts none of
  /// the handles, the sound ones included; one only the adoption can give may
  /// come after some have started, and stops them. A handle refused or never
  /// started stays with the code that made it, its `done` waiting until that
  /// code starts or cancels it.
  ///
  /// **A branch must not wait for another branch of the same group** — for its
  /// [Job.value] or [Job.done], or for a lock or a slot of a pool it releases
  /// in its cleanup. No branch unwinds before the group has decided, so the
  /// group hangs, with no timer and no error. Take such a lock in a child of
  /// the branch, which releases it when the child ends, still inside the body,
  /// or use `[a, b].wait`, under which every branch unwinds on its own.
  ///
  /// How this differs from `.wait` and [Future.wait] is in [When one failure makes the rest pointless](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/groups.md#when-one-failure-makes-the-rest-pointless)
  /// on the groups page, the hang in [Branches that wait for each other](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/groups.md#branches-that-wait-for-each-other),
  /// and the refusals in
  /// [When `ctx.run` refuses a child](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/children.md#when-ctxrun-refuses-a-child)
  /// on the children page.
  Future<List<T>> runAll<T>(Iterable<ChildJob<T>> children);

  /// Starts a child job that processes [stream] one event at a time.
  ///
  /// Returns the child at once without observing its outcome; the parent waits
  /// for it even when the body does not, so an open stream keeps the parent
  /// alive until the stream ends or the child is cancelled. [onData] gets the
  /// child's context, and an asynchronous callback is awaited before the next
  /// event. Throws synchronously if a child cannot be started, as [run] does.
  /// [key] and [describe] name the child as they name any job, see
  /// [A job's name](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/observing.md#a-jobs-name);
  /// without [describe] its description is `each`. The child's cleanup stack
  /// unwinds when the child ends, not after an event: what the callback
  /// registers piles up for as long as the stream lasts.
  ///
  /// A body that fails waits for this child too: with the stream open the
  /// parent has no outcome, and nobody awaiting it hears the error. A body
  /// that can fail cancels the child in its `catch` before it rethrows, see
  /// [A child that owns the subscription](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/streams.md#a-child-that-owns-the-subscription).
  ///
  /// ```dart
  /// final listening = ctx.each<int>(events, (child, event) {
  ///   child.log(event);
  /// });
  /// await listening.cancel();
  /// ```
  ///
  /// See [Processing a stream](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/streams.md#processing-a-stream)
  /// on the streams page.
  Job<void> each<T>(
    Stream<T> stream,
    FutureOr<void> Function(JobContext ctx, T event) onData, {
    Object? key,
    String Function()? describe,
  });

  /// Hands [message] to [JobObserver.onLog] as it is.
  ///
  /// Nothing happens to it on the way: a listener that wants a line makes one,
  /// a listener that wants the object keeps it. A no-op when the job has no
  /// observer, so a body logs unconditionally.
  ///
  /// Only a message passed unbuilt costs nothing until somebody listens: the
  /// object itself, or a closure the observer calls. A string with
  /// interpolation is built before this call, observer or not.
  ///
  /// ```dart
  /// ctx.log(() => 'migration failed: $error');
  /// ```
  void log(Object? message);

  /// Runs [action] as work this job does not wait for.
  ///
  /// Comes back at once and hands the work to the core: the job neither waits
  /// for it nor cancels it, and whatever [action] leaves uncaught — now, or
  /// long after the job is over — goes to the job's observer and its answer,
  /// never to the body. Legal on a job that has accepted a cancellation and
  /// while the core unwinds the cleanup stack; once the job has finished it
  /// throws a [StateError]. [run], [runAll], `each` and [uncancellable] throw
  /// a [StateError] in here at any time: this work is not the job. **Start
  /// the work in here and take nothing out of it:** the work runs in an error
  /// zone of its own, and the `void` return does not stop a closure carrying
  /// a future out.
  ///
  /// ```dart
  /// ctx.unattended(() => analytics.report(event));
  /// ```
  ///
  /// **Unfinished work holds the job**, its outcome, everything the work
  /// captured — and whatever an engine hangs on the job: in `solo`, for
  /// example, the controller itself, after `close()` too. The body of a
  /// finished job is let go of; what the work captured from it is not. A
  /// periodic timer left running in here leaks all of that. Work that must end
  /// with the job puts its own stop on the cleanup stack,
  /// `ctx.onDispose(timer.cancel)`, or takes the cancellation through
  /// [onCancel]; polling [check] is no stop.
  ///
  /// See [Work the job does not wait for](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/errors.md#work-the-job-does-not-wait-for)
  /// on the errors page.
  void unattended(FutureOr<void> Function() action);

  /// The job this context belongs to.
  Job<Object?> get job;

  /// The cancellation an open [uncancellable] section of this job is holding
  /// back, or `null`.
  ///
  /// A snapshot: a cancellation asked after the read is held all the same,
  /// and one read here may still never land — a section the body did not
  /// await outlives a job that ends first. So a step that made something
  /// worth keeping, a receipt of a payment that went through, keeps it
  /// inside the section whatever this says.
  ///
  /// A cancellation the job cannot refuse is not held: it marks the job at
  /// once, and the one held until then is dropped, so this goes back to
  /// `null` while [job]'s `isCancelled` turns `true`. A job created with
  /// `cancellable: false` refuses a cancellation rather than holding it,
  /// and this stays `null`. One value for the whole job, not for one
  /// section: code of the job outside a section, a branch next to it or
  /// [unattended] work, sees what another section holds. `null` once the
  /// job is over. Never throws.
  ///
  /// See [Holding the cancellation back](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/cancellation.md#holding-the-cancellation-back)
  /// on the cancellation page.
  Cancelled? get heldCancellation;
}

/// The base of a job context: everything a body does without a state.
///
/// Subclass it to add a domain of your own — `solo`, for example, adds the
/// state and its rules. [check] is the checkpoint, and it is virtual on
/// purpose: a domain checks more than the cancellation. An override calls
/// `super.check()`, and calls it first. That is where the cancellation of the
/// job is asked: without it [join] hands a value to a job already cancelled
/// and [uncancellable] begins its step on one. And while the core cleans up
/// after the body it throws the cancellation of a cancelled job and a
/// [StateError] otherwise: the body is gone, and no rule is asked for it any
/// more.
///
/// A rule that no longer holds throws a [Cancelled] with a reason of the
/// engine's own. The body lets it out and cancels itself, and a job whose body
/// cancels itself is cancelled the way [Job.cancel] cancels it: its children
/// stop and its [onCancel] callbacks run. The job accepts that cancellation as
/// the throw leaves the body, not before: a body that catches it and goes on is
/// not cancelled. To stop the job whatever the body does, cancel it through
/// [cancelOwnJob].
///
/// See [A rule of your own](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/engine.md#a-rule-of-your-own)
/// on the engine page for where [check] is asked.
abstract class JobContextBase implements JobContext {
  final JobBase<Object?> _owner;

  /// Creates the context [owner] hands to its body.
  ///
  /// A subclass passes the job on: `MyContext(super.owner)`.
  JobContextBase(JobBase<Object?> owner) : _owner = owner;

  @override
  Job<Object?> get job => _owner;

  @override
  Cancelled? get heldCancellation => _owner.heldCancel;

  /// Creates the unstarted child used by [each], named by [key] and
  /// [describe].
  ///
  /// Takes it from [child], so an engine that overrides [child] has the
  /// children of [each] made the same way. Override this one only when a
  /// child of [each] needs more than [child] gives, or a check before it:
  /// it is called after the core has refused unattended work and a body that
  /// has ended, and before the child starts. [key] and [describe] come as the
  /// caller of [each] gave them, except that [describe] already holds the
  /// core's default, `each`, when the caller gave none. The result must be
  /// accepted by [startChild]. This factory must not start the child.
  @visibleForOverriding
  Job<void> createEachJob(
    Future<void> Function(JobContext ctx) body, {
    Object? key,
    String Function()? describe,
  }) => child<void>(body, key: key, describe: describe);

  @override
  @useResult
  ChildJob<T> child<T>(
    Future<T> Function(JobContext ctx) body, {
    Object? key,
    String Function()? describe,
    Duration? timeout,
  }) => Job.deferred<T>(body, key: key, describe: describe, timeout: timeout);

  @override
  Job<void> each<T>(
    Stream<T> stream,
    FutureOr<void> Function(JobContext ctx, T event) onData, {
    Object? key,
    String Function()? describe,
  }) {
    // Asked here, with its own verb, before `startChild` asks again with
    // one about children: the caller followed a stream, and the message
    // names what they did.
    _checkCanRun('follow a stream');
    final child = createEachJob(
      (child) => child._followStream(stream, (event) => onData(child, event)),
      key: key,
      describe: describe ?? () => 'each',
    );
    _startOwn(child);
    return child;
  }

  @override
  @mustCallSuper
  void check() {
    throwIfCancelled();
    throwIfDisposing('check');
  }

  /// The cancellation the job has accepted, or `null`.
  @protected
  Cancelled? get pendingCancel => _owner._pendingCancel;

  /// The cancellation a child started now is turned away with: the one the
  /// job has accepted, or one its domain knows the job is about to accept.
  ///
  /// The core asks it in [startChild] and before and inside a group of
  /// children, and turns the child away with
  /// `ParentCancelReason(cause: refusal)`; `run` and `start` throw the
  /// refusal itself. An override answers `super.childRefusal` or a
  /// cancellation of its own. While the answer stays the same it is the same
  /// instance. An answer of its own means the job is about to accept that
  /// very instance, or to be cancelled by a cascade that starts above it;
  /// for the second, the answer is not the cancellation the job ends with,
  /// nor the cause of it: the core makes that one when the cascade comes.
  ///
  /// The core asks it once a child is adopted and again once the rule of the
  /// domain has let it in, and a group asks it once for all its branches. The
  /// core does not ask it again once a branch is refused, nor when the body
  /// ends: a body that throws out a refusal it was given ends the job with
  /// that very instance, whatever the answer is by then, unless the job has
  /// accepted another cancellation in the meantime, which stands. An override
  /// that throws ends the child it was asked for: the error comes out of the
  /// call. So does one that ends the body, as [beforeChildStart] says.
  ///
  /// In a domain that also overrides [pendingCancel], a group whose rule
  /// refused a branch with the cancellation [pendingCancel] confirms starts
  /// the rest as such a domain did, and asks this member for each.
  ///
  /// The default is the cancellation the job has accepted, read off the job
  /// and not off [pendingCancel]: a domain written before this member that
  /// overrides [pendingCancel] starts its children, and its groups go on
  /// past such a cancellation, as they did.
  @visibleForOverriding
  Cancelled? get childRefusal => _owner.pendingCancel;

  /// The child a group is turning away, and the refusal the group decided
  /// on: [startChild] turns that child away with it, and does not ask
  /// [childRefusal] again. The code a child turned away runs may change the
  /// answer, and a group that said its branches are refused must not start
  /// one of them.
  Job<Object?>? _turningAway;
  Cancelled? _turningAwayWith;

  /// The handle a group is about to start through this context, and the
  /// refusal this context gave that start.
  ///
  /// [startChild] takes the attempt at its door: the start the group made is
  /// the one that finds its handle here, and any other start -- of the same
  /// handle too, from the code that start runs -- is one of its own. A start
  /// through [run], [start] or [each] hides the attempt for its length: the
  /// code of a domain that runs before the group's start reaches the door may
  /// start the same handle, and that start is not the group's. A group
  /// tells by the refusal that the error out of its start is its own: not one
  /// of another context the start went through, nor one given to another
  /// start. Saved and put back around each start, as [_turningAway] is, so
  /// a group started by the code a branch runs leaves the attempt of the
  /// outer one as it was.
  Job<Object?>? _attemptChild;
  Cancelled? _attemptRefusal;

  /// Starts [child] through [startChild] as a start of its own, with the
  /// attempt of any group hidden and put back after.
  void _startOwn(Job<Object?> child) {
    final (attempt, attemptRefusal) = (_attemptChild, _attemptRefusal);
    _attemptChild = null;
    _attemptRefusal = null;
    try {
      startChild(child);
    } finally {
      _attemptChild = attempt;
      _attemptRefusal = attemptRefusal;
    }
  }

  /// Starts [child] as [startChild] does, and turns it away with [refusal]
  /// in place of asking [childRefusal].
  ///
  /// A start of a group: the group gives the refusal it throws out itself.
  void _turnAway(Job<Object?> child, Cancelled refusal) {
    final (turning, turningWith) = (_turningAway, _turningAwayWith);
    final (attempt, attemptRefusal) = (_attemptChild, _attemptRefusal);
    _turningAway = child;
    _turningAwayWith = refusal;
    _attemptChild = child;
    try {
      startChild(child);
    } finally {
      _turningAway = turning;
      _turningAwayWith = turningWith;
      _attemptChild = attempt;
      _attemptRefusal = attemptRefusal;
    }
  }

  /// Throws the cancellation the job has accepted, or the one it ended with: a
  /// job an engine finished by hand has no [pendingCancel], and its
  /// cancellation lives in the outcome alone.
  @protected
  void throwIfCancelled() {
    final cancelled = _owner._pendingCancel;
    if (cancelled != null) {
      throw cancelled;
    }
    final outcome = _owner._outcome;
    if (outcome is Cancelled) {
      throw outcome;
    }
  }

  /// Throws [StateError] if the job has finished: a context that outlived
  /// its job neither writes nor starts anything.
  ///
  /// Also throws while the core unwinds the cleanup stack — see
  /// [throwIfDisposing].
  @protected
  void throwIfFinished(String action) {
    if (_owner.isFinished) {
      throw _ClosedDoor(_owner, '$_owner has already finished, cannot $action');
    }
    throwIfDisposing(action);
  }

  /// Throws [StateError] while the core unwinds the cleanup stack.
  ///
  /// The body is gone and the outcome is decided, so nothing of the body
  /// runs any more: a disposer takes what it needs from its closure and
  /// asks `job.isCancelled` about the outcome. Reads go through this one
  /// alone — after the job has finished they stay legal, as they were.
  @protected
  void throwIfDisposing(String action) {
    if (_owner.isDisposing) {
      throw _ClosedDoor(
        _owner,
        '$_owner is cleaning up after its body, cannot $action',
      );
    }
  }

  /// Throws [StateError] when called from inside this job's own
  /// [JobContext.unattended] work.
  ///
  /// Four members act on the whole job, [JobContext.run], [JobContext.runAll],
  /// [JobContext.each] and [JobContext.uncancellable], and unattended work is
  /// not the job: a child started there would hang on the fork's boundary with
  /// the parent waiting for it forever, and a section opened there would hold a
  /// cancellation of a body that stands in no section at all. Another job's
  /// fork is not this job's business, and the key is the job's own: forks nest,
  /// and a shared key would let the inner one pass for the outer.
  @protected
  void throwIfUnattended(String action) {
    if (_inOwnFork) {
      throw StateError('$_owner cannot $action inside unattended work');
    }
  }

  /// Whether the code running now is work this job handed over with
  /// [JobContext.unattended].
  bool get _inOwnFork => identical(Zone.current[_owner._forkKey], _owner);

  /// Announces [error] and asks for an answer to it: the observer's
  /// `onError`, then `onUnanswered` of an observer that is a [JobAnswerer],
  /// or the zone.
  @protected
  void notifyError(Object error, StackTrace stackTrace) =>
      _owner.notifyError(error, stackTrace);

  /// Registers [callback] past the public [onCancel]: the race inside
  /// [abandonable] needs a raw one, unguarded and removable.
  ///
  /// Returns a remover. Unguarded means [callback] must not throw. It runs
  /// inside the call that cancels the job, and an error escapes from that
  /// call — [Job.cancel], the cascade from a parent — and stops the pass: the
  /// callbacks registered after it never run, and [Job.whenCancelled]
  /// listeners hear the cancellation only when the job finishes, not when it
  /// is accepted. Register through [onCancel] for code that may throw.
  @protected
  void Function() addCancelCallback(void Function() callback) =>
      _owner._onCancel.add(callback);

  /// Cancels the owner with a cancellation it cannot refuse: the rules of
  /// a domain come here, and they cancel a job whatever `cancellable`
  /// says.
  ///
  /// [cancelled] belongs to the owner alone, as [JobBase.finish] explains.
  @protected
  void cancelOwnJob(Cancelled cancelled) =>
      _owner.cancelWith(cancelled, rejectable: false);

  /// Whether the job accepts a cancellation it may refuse, as it was
  /// created; an uncancellable section does not change it.
  @protected
  bool get cancellable => _owner._cancellable;

  /// Opens an uncancellable section on the owner: a rejectable
  /// cancellation arriving now is held until the section closes.
  ///
  /// Sections nest, and every one of them is closed by [leaveUncancellable].
  @protected
  void enterUncancellable() => _owner.enterUncancellable();

  /// Closes a section opened by [enterUncancellable]; the outermost one
  /// lets a held cancellation through.
  @protected
  void leaveUncancellable() => _owner.leaveUncancellable();

  /// The parent's last word before a child starts.
  ///
  /// A non-null result finishes the child with it, and belongs to that child
  /// alone, as [JobBase.finish] explains: it is built at every call. `solo`,
  /// for example, checks its start rules here.
  ///
  /// A rule that ends the body of this job, or the job, while it answers
  /// turns the child away all the same: with the refusal, if the job has one
  /// by then, and otherwise with the [StateError] a start at that point
  /// gets, which the child ends with. The call throws it; a group that has
  /// already let a branch in gives it through its future.
  @visibleForOverriding
  Cancelled? beforeChildStart(JobBase<Object?> child) => null;

  @override
  Future<T> join<T>(
    FutureOr<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    void Function()? onCancel,
  }) async {
    throwIfFinished('join');
    _oneCleanupOnly(dispose, discard);
    check();
    // After the checkpoint, so a cancellation it takes finds no call to stop;
    // before the action, so one the action makes at its start is heard.
    var remove = onCancel == null
        ? null
        : addCancelCallback(_guardedCancelCallback(onCancel));
    final T result;
    try {
      final pending = action();
      // A value the action returned at once ends it here: the await below
      // still yields, and a cancellation in that turn must not stop a call
      // that is over. A future ends it once it hands join the value. Either
      // way the remover is called once, dropped before the call so that one
      // that throws is not called again in `finally`: one an engine wraps
      // may not take a second call.
      if (pending is! Future<T>) {
        final early = remove;
        remove = null;
        early?.call();
      }
      result = await pending;
    } finally {
      remove?.call();
    }
    if (_owner.bodyEnded && _inOwnFork) {
      // Called from work handed over with `unattended`, and that work is
      // waiting for the value: it is the receiver, on the body's terms. A job
      // marked cancelled -- from outside, or by a body that cancelled itself --
      // releases the value and throws the cancellation, the rules of a domain
      // aside: they speak to the body, which is gone. Otherwise the value is
      // the work's on the terms the call asked for, and on a job that is over
      // it is released and the call throws, as for a job an engine finished by
      // hand.
      try {
        throwIfCancelled();
      } on Cancelled {
        final disposer = dispose ?? discard;
        if (disposer != null) {
          await _dispose(disposer, result);
        }
        rethrow;
      }
      _keepOnStack(dispose, discard, result);
      return result;
    }
    if (_owner.bodyEnded) {
      // The body ended while the call was in flight: the value did not
      // reach it, and nothing is waiting for this call any more. It hands
      // the value to its cleanup and ends quietly — neither `check` nor
      // the job's cancellation goes in, because either would land in a
      // future nobody awaits and Dart would hand it to the zone.
      await _keepLate(dispose, discard, result);
      return result;
    }
    try {
      check();
    } on Object {
      // Whatever the checkpoint threw, the value stops here: it reaches no
      // body, and the stack below is never reached, so this is its only
      // way out. `on Object`, not `on Cancelled`: a domain checks its own
      // rules in here, and a rule that threw instead of answering must not
      // cost the caller the resource it already holds.
      final disposer = dispose ?? discard;
      if (disposer != null) {
        await _dispose(disposer, result);
      }
      rethrow;
    }
    _keepOnStack(dispose, discard, result);
    return result;
  }

  void _oneCleanupOnly(Object? dispose, Object? discard) {
    if (dispose != null && discard != null) {
      throw ArgumentError('pass either dispose or discard, not both');
    }
  }

  /// Puts the cleanup of [value] on the stack, as `dispose` or `discard`,
  /// whichever was given.
  ///
  /// Synchronous on purpose: `abandonable` registers between taking the value
  /// and handing it to the body, and an `await` in that gap would let a
  /// cancellation in — the body would then hold a value whose cleanup is
  /// registered nowhere.
  void _keepOnStack<T>(
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    T value,
  ) {
    final disposer = dispose ?? discard;
    if (disposer == null) {
      return;
    }
    if (_owner.isFinished) {
      // The job ended while the call was in flight, and an engine finishing by
      // hand is the only way in. There is no stack left to register on:
      // `addCleanup` would throw a complaint about registering on a finished
      // job, the caller would see that instead of its value, and the value
      // itself would be left to nobody. Released on the spot, the way one that
      // came back too late is, and the caller hears the plain truth about the
      // job instead. With no disposer there is nothing to lose, so nothing
      // changes there.
      unawaited(_dispose(disposer, value));
      throwIfFinished('take the value of a call it made');
    }
    addCleanup(() => disposer(value), always: dispose != null, value: value);
  }

  /// Cleans up [value] that came out after the body had ended.
  ///
  /// It did not reach the body, so the outcome does not matter: on a job that
  /// has finished the disposer runs on the spot and nobody waits for it, and
  /// while the job is still alive the registration is unconditional and waits
  /// for the unwinding. Not sooner: the call still hands the value to whoever
  /// holds its future, and a body that walked away may have handed that future
  /// to a child, which the job waits for before the unwinding.
  Future<void> _keepLate<T>(
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    T value,
  ) async {
    final disposer = dispose ?? discard;
    if (disposer == null) {
      return;
    }
    if (_owner.isFinished) {
      await _dispose(disposer, value);
      return;
    }
    addCleanup(() => disposer(value), always: true, value: value);
  }

  /// Cleans up [value] that came to a call the cancellation had already
  /// finished.
  ///
  /// Whoever holds the future of the call got the cancellation instead, so
  /// the value reaches nobody at all, and nothing the job registered can
  /// depend on it. Before the unwinding the disposer runs on the spot, and
  /// the stack gets only the wait for it, so the job still ends after the
  /// release. Kept for the unwinding, the value would be held while the job
  /// waits for its children, and a child waiting for that very value — a
  /// slot of a pool — would never end. So the release runs alongside the
  /// body, the children and whatever else the job is doing then. A branch
  /// of [JobContext.runAll] standing at its second barrier runs no callback
  /// either, and its group waits there for the cleanup of a sibling that
  /// may want the same slot: it releases on the spot too. While the core
  /// runs the stack the registration goes on the stack as a late one does,
  /// and the same pass takes it off after the callback that is running: the
  /// callbacks of the stack do not overlap. On a job that has finished the
  /// disposer runs on the spot and nobody waits for it.
  void _releaseAbandoned<T>(
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
    T value,
  ) {
    final disposer = dispose ?? discard;
    if (disposer == null) {
      return;
    }
    if (_owner.isFinished) {
      unawaited(_dispose(disposer, value));
      return;
    }
    if (_owner.isDisposing && !_owner._betweenPasses) {
      addCleanup(() => disposer(value), always: true, value: value);
      return;
    }
    // No `value:` on the registration: the value is being released, and
    // `disown` must not take back what is no longer there to hand on. Taken
    // off once the release is over, so that a job an engine finishes by hand
    // does not count it among the cleanups it leaves behind. Registered
    // before the release starts: a disposer that finishes the job by hand
    // would leave no stack to register on.
    late final Future<void> release;
    final remove = addCleanup(() => release, always: true);
    release = _dispose(disposer, value);
    release.whenComplete(remove).ignore();
  }

  /// Hands [value] to the body's own disposer. Its error goes to
  /// [notifyError]: the job is already giving up, and a failed disposal must
  /// not stand in for the cancellation the body is waiting for.
  Future<void> _dispose<T>(
    FutureOr<void> Function(T value) disposer,
    T value,
  ) async {
    try {
      await disposer(value);
    } on Object catch (error, stackTrace) {
      notifyError(error, stackTrace);
    }
  }

  @override
  Future<T> uncancellable<T>(FutureOr<T> Function() action) async {
    // Before `throwIfFinished`: for work that outlived its job both
    // complaints are true, but the call from the fork is the one to fix.
    throwIfUnattended('run an uncancellable action');
    throwIfFinished('run an uncancellable action');
    check();
    enterUncancellable();
    try {
      return await action();
    } finally {
      leaveUncancellable();
    }
  }

  @override
  Future<void> pause([Duration duration = Duration.zero]) async {
    // Asked here, before `abandonable` asks: the message names the call made.
    throwIfFinished('pause');
    Timer? timer;
    try {
      // `abandonable` asks the checkpoint first, so on a job that is cancelled
      // already no timer is made.
      await abandonable<void>(() {
        final elapsed = Completer<void>();
        timer = Timer(duration, elapsed.complete);
        return elapsed.future;
      });
    } finally {
      // What `Future.delayed` under `abandonable` cannot do: the walk away from
      // the waiting takes the timer with it.
      timer?.cancel();
    }
  }

  @override
  void Function() onCancel(void Function() callback) {
    throwIfFinished('register onCancel');
    throwIfCancelled();
    return addCancelCallback(_guardedCancelCallback(callback));
  }

  /// Wraps a cancel callback of the caller's, from [onCancel] or `join`.
  ///
  /// The callback runs from inside the core's own cancellation: its error
  /// belongs to `notifyError`, not to whoever happened to trigger the cancel.
  void Function() _guardedCancelCallback(void Function() callback) => () {
    try {
      callback();
    } on Object catch (error, stackTrace) {
      if (error is StackOverflowError && _owner._outOfStack) {
        // Not `onError`, and above all not the zone, while the core
        // is unwinding a cascade that ran out of stack: see
        // `JobBase.whenCancelled`, which keeps the same rule for the
        // same reason.
        rethrow;
      }
      notifyError(error, stackTrace);
    }
  };

  /// Puts a registration on the cleanup stack of the owner.
  ///
  /// The public [onDispose] and [onDiscard] are this with [value] unset;
  /// `abandonable`, `join` and `run` pass the value they hand to the body, so
  /// that `disown` can find the registration by it.
  @protected
  void Function() addCleanup(
    FutureOr<void> Function() disposer, {
    required bool always,
    Object? value,
  }) {
    if (_owner.isFinished) {
      throw StateError(
        '$_owner has already finished, cannot register a cleanup',
      );
    }
    final cleanup = _Cleanup(
      disposer,
      always: always,
      order: _owner._cleanupOrder++,
      owner: _owner,
      value: value,
    );
    _owner._cleanups.add(cleanup);
    // Held in a variable and reached through the registration, not through
    // this context: the caller may keep the remover until its own end, and
    // it must not keep the disposer or the job — see [_Cleanup.release].
    _Cleanup? held = cleanup;
    return () {
      final cleanup = held;
      held = null;
      // Null once the registration has run or been dropped.
      final owner = cleanup?.owner;
      if (cleanup == null || owner == null) return;
      // Both lists: the unwinding moves a registration it decided to put off
      // out of the stack, and a disposer running below it may still take
      // that one back.
      owner._cleanups.remove(cleanup);
      owner._skipped.remove(cleanup);
    };
  }

  @override
  void Function() onDispose(FutureOr<void> Function() disposer) =>
      addCleanup(disposer, always: true);

  @override
  void Function() onDiscard(FutureOr<void> Function() disposer) =>
      addCleanup(disposer, always: false);

  @override
  bool disown(Object value) {
    if (_owner.isFinished) {
      throw StateError('$_owner has already finished, cannot disown');
    }
    // Both stores, and the newest wins: the unwinding moves the
    // registrations it puts off out of the stack, and a late value can be
    // registered while they are aside, so neither list alone holds the
    // order. One waiting for an outcome that has not happened yet is still
    // a registration, and handing the value on must still take it back.
    List<_Cleanup>? found;
    var at = -1;
    void look(List<_Cleanup> list) {
      for (var i = list.length - 1; i >= 0; i--) {
        if (identical(list[i].value, value) &&
            (found == null || list[i].order > found![at].order)) {
          found = list;
          at = i;
        }
      }
    }

    look(_owner._cleanups);
    look(_owner._skipped);
    if (found case final list?) {
      list.removeAt(at).release();
      return true;
    }
    return false;
  }

  @override
  Future<T> abandonable<T>(
    FutureOr<T> Function() action, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
  }) async {
    throwIfFinished('run an abandonable action');
    _oneCleanupOnly(dispose, discard);
    check();
    final result = action();
    if (result is! Future<T>) {
      // Work handed over with `unattended` waits for the value, so it goes
      // on below like the body's: see `join`.
      if (_owner.bodyEnded && !_inOwnFork) {
        await _keepLate(dispose, discard, result);
        return result;
      }
      // The action may have cancelled this job while it ran, and a value
      // made after the mark is one the body must not see: `_race` answers
      // that way for a future completing after the mark, and `join` for an
      // action of its own. A member whose answer turns on whether the call
      // happened to be synchronous is a member nobody can reason about.
      //
      // The cancellation alone, not `check()`: `abandonable` promises to end
      // the waiting when the job is marked, and the rules of a domain are no
      // part of that promise.
      try {
        throwIfCancelled();
      } on Cancelled {
        final disposer = dispose ?? discard;
        if (disposer != null) {
          await _dispose(disposer, result);
        }
        rethrow;
      }
      _keepOnStack(dispose, discard, result);
      return result;
    }
    return _race(result, dispose, discard);
  }

  /// Completes with [future] or with the job's cancellation, whichever
  /// comes first. A result arriving after cancellation goes to [dispose] or
  /// [discard], or nowhere if there is none, as `_releaseAbandoned` says; an
  /// error arriving after cancellation goes to [notifyError].
  Future<T> _race<T>(
    Future<T> future,
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
  ) {
    final completer = Completer<T>();
    // Whether this call was made from inside work handed over with
    // `unattended`. A late failure then still has a listener -- the work
    // itself -- and the fork announces what the work leaves uncaught, so
    // the core announcing it as well would say one error twice.
    final fromFork = _inOwnFork;
    late final void Function() remove;
    late final void Function() removeRace;
    // Whether the action has ended, with a value or an error. From then on
    // the call no longer waits for it, and nothing below is the action's.
    var ended = false;
    void onCancel() {
      if (!completer.isCompleted) {
        final cancelled = pendingCancel!;
        completer.completeError(
          cancelled,
          cancelled.stackTrace ?? StackTrace.current,
        );
        // A body that has ended walked away from this call, and a body that
        // cancels itself is told here as much as one cancelled from outside.
        // The cancellation is the job's own outcome, and its copy must not
        // reach the zone as an error of an abandoned call; the error branch of
        // `forward` does the same.
        if (_owner.bodyEnded) {
          completer.future.ignore();
        }
      }
    }

    Future<void> forward() async {
      try {
        final value = await future;
        ended = true;
        // `finish` ends the wait of a call still waiting for its action. This
        // one is not: its value may already be on the stack below, waiting
        // for a microtask to reach its holder.
        removeRace();
        if (completer.isCompleted) {
          // The cancellation finished the call first, so the value reaches
          // nobody: cleaned up whatever the outcome, and at once.
          _releaseAbandoned(dispose, discard, value);
        } else if (pendingCancel != null) {
          // The job is marked without this race having heard it: a raw
          // callback registered before this one threw and stopped the pass.
          // (An engine that ends the job by hand in the cascade of the
          // cancellation cuts the pass short too, but `finish` tells the
          // race itself.) Whoever waits for the value
          // -- the body, work handed over with `unattended`, or the holder of
          // a future the body walked away from -- gets what the race would
          // have given it: the cancellation that arrived while the call was in
          // flight, not a complaint that the job is over and not the value.
          // The value goes where the race would have sent it: on a job still
          // running its release keeps the job from ending.
          onCancel();
          _releaseAbandoned(dispose, discard, value);
        } else if (_owner.bodyEnded && !fromFork) {
          // The body is not waiting for the value. Work handed over with
          // `unattended` is, and it takes the branch below: the value is
          // its on the terms the call asked for, and on a job that is over
          // `_keepOnStack` releases it and throws, and the work hears that.
          //
          // The registration below costs a microtask even when there is
          // nothing to register, and a cancellation arriving in it
          // finishes this future through the callback still standing.
          // Hence the second reading: without it the completion throws
          // `Future already completed` out of the core, and the job
          // reports an error of its own internals to whoever listens.
          await _keepLate(dispose, discard, value);
          if (!completer.isCompleted) {
            completer.complete(value);
          }
        } else {
          // Synchronously and before `complete`: between the registration
          // and the body there must be no `await`.
          _keepOnStack(dispose, discard, value);
          completer.complete(value);
        }
      } on Object catch (error, stackTrace) {
        if (!ended) {
          ended = true;
          removeRace();
          // The job is marked without this race having heard it, as in the
          // branch of the value above: an observer told of a job ended by
          // hand in the cascade failed the action before `finish` reached
          // this race, or a raw callback threw and stopped the pass. The
          // caller is told the cancellation, and the error is a late one.
          //
          // Telling it can fail where the zone's error callback throws. The
          // failure is reported, and the caller then gets the error of the
          // action below rather than waiting for good.
          if (!completer.isCompleted && pendingCancel != null) {
            try {
              onCancel();
            } on Object catch (failure, failureTrace) {
              notifyError(failure, failureTrace);
            }
          }
        }
        if (!completer.isCompleted && _owner.bodyEnded && !fromFork) {
          // The body is gone, and it is not the one still holding this future.
          // Whatever is -- a `.timeout` that fired, a `Future.any` that took
          // another branch -- walked away from it and swallows what it is
          // handed, so handing the error over and saying nothing would lose it
          // for good. Announced here, the way the failure of any abandoned
          // action is, and the future completed all the same, so that nothing
          // left waiting on it waits for ever; `ignore` keeps that copy from
          // being announced a second time by the zone.
          if (!_isOwnCancellation(error)) {
            _owner._notifyLeftBehind(error, stackTrace);
          }
          completer.completeError(error, stackTrace);
          completer.future.ignore();
        } else if (completer.isCompleted) {
          // Less this job giving up. A call the body walked away from
          // keeps the context, and after the mark every door back into it
          // throws: `check` and, while the body runs, the waits throw the
          // very cancellation that became the outcome; once the body is
          // gone, the waits and the children throw a [_ClosedDoor].
          // Reported, either would arrive at `onError` as a failure of
          // something, when it is the answer to a decision whoever listens
          // has heard already. The same filter stands in `_unattendedError`,
          // for work handed over the same way.
          if (!_isOwnCancellation(error)) {
            _owner._notifyLeftBehind(error, stackTrace);
          }
        } else {
          completer.completeError(error, stackTrace);
        }
      } finally {
        remove();
      }
    }

    if (_owner.isFinished) {
      // The action ended the job: nothing will call a registration, and it
      // would hold the call until the action ends, if it ever does.
      remove = removeRace = () {};
    } else {
      final removeCallback = addCancelCallback(onCancel);
      removeRace = _owner._races.add(onCancel);
      remove = () {
        removeCallback();
        removeRace();
      };
    }
    // The action may have cancelled this job while it ran: `_markCancelled`
    // already emptied the callbacks, so the registration above would never
    // be called and the body would wait for the full action for nothing.
    if (pendingCancel != null) {
      onCancel();
    }
    unawaited(forward());
    return completer.future;
  }

  @override
  Future<T> run<T>(
    ChildJob<T> child, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
  }) {
    // Before the child starts: an admission error must leave nothing
    // running behind it.
    _oneCleanupOnly(dispose, discard);
    _startOwn(child);

    return _awaitChild(child, dispose: dispose, discard: discard);
  }

  @override
  void start(ChildJob<Object?> child) => _startOwn(child);

  @override
  Future<List<T>> runAll<T>(Iterable<ChildJob<T>> children) {
    // Read once, by copy, before anything starts: an `Iterable` promises
    // neither repeatability nor stability, and the bodies below start
    // synchronously and may change the list this was made from. A
    // generator that throws throws from here, before any child has run.
    final branches = List<Job<T>>.of(children);
    // By identity and not by `==`: a job of a domain may compare itself by
    // a key, and two children of one queue are equal and still two jobs.
    // Before the first start, so that a repeat is refused without half of
    // the group already running.
    // The places go into the message: a job with no key reads `Job()`, and
    // two of those are told apart only by where they stand.
    final seen = Map<Job<T>, int>.identity();
    for (final (index, child) in branches.indexed) {
      if (seen[child] case final first?) {
        throw ArgumentError.value(
          '$child',
          'children',
          'is in the group more than once, at $first and at $index',
        );
      }
      seen[child] = index;
    }
    // Everything that needs no adoption, for every handle, before the first
    // start: otherwise a handle refused at the end of the list leaves the
    // branches before it started, their bodies already past their first
    // `await`. An empty group is asked the same about the context: it is
    // not a way around its checks.
    _checkCanRun('run a group of children');
    for (final child in branches) {
      _checkChild(child, 'children');
    }
    if (childRefusal case final pending?) {
      // Every branch turned away, not the first one alone: the rest would be
      // left `created`, and whoever awaits one of them would wait for good. An
      // engine refusing the adoption is a different answer, and the one `run`
      // would give: the first such refusal comes out instead of the
      // cancellation, once the rest are turned away.
      (Object, StackTrace)? refusal;
      for (final child in branches) {
        try {
          _turnAway(child, pending);
        } on Object catch (error, stackTrace) {
          if (!identical(error, pending)) {
            refusal ??= (error, stackTrace);
          }
        }
      }
      if (refusal case (final error, final stackTrace)) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      // Given here and not by the turning away: an engine refusing one of the
      // branches throws its own error out instead.
      _owner._giveRefusal(pending);
      throw pending;
    }
    if (branches.isEmpty) {
      // A checkpoint all the same, as a group of children is once they have
      // committed: a body that goes on after the call must find the rules
      // of its domain still holding. Through the future, as theirs comes.
      return Future<List<T>>.sync(() {
        check();
        return <T>[];
      });
    }
    return _RunAllGroup<T>(this, branches).run();
  }

  Future<T> _awaitChild<T>(
    Job<T> child, {
    FutureOr<void> Function(T value)? dispose,
    FutureOr<void> Function(T value)? discard,
  }) async {
    final value = await child.value;
    if (_owner.bodyEnded) {
      await _keepLate(dispose, discard, value);
      return value;
    }
    // The child ended [Done], so its own conditional registration went with
    // the value and is gone: this call is the only one holding the
    // resource. A checkpoint throwing here -- the parent's cancellation, or
    // a rule of its domain refusing -- takes the value away from the body,
    // and the body may catch that and still end [Done]. So the value is
    // released on the spot, as `join` releases it, and not left on the
    // stack, where a `discard` would never run on a job that succeeded.
    try {
      check();
    } on Object {
      final disposer = dispose ?? discard;
      if (disposer != null) {
        await _dispose(disposer, value);
      }
      rethrow;
    }
    _keepOnStack(dispose, discard, value);

    return value;
  }

  /// Adopts and starts [child] synchronously.
  ///
  /// A domain that restricts child ownership overrides this method, performs
  /// its own validation, then calls `super.startChild(child)`. It applies the
  /// synchronous admission rules of [run] and does not observe the child's
  /// outcome. It takes any [Job], so the type that keeps a job which starts
  /// itself away from [run] does not guard it: such a job is refused here with
  /// an [ArgumentError] — one from `Job(body)`, [Job.then] or [Job.each].
  ///
  /// A job cancelled before anyone ran it is over already: it is neither
  /// adopted nor started, and neither [JobBase.adoptedBy] nor
  /// [beforeChildStart] is asked; an engine that refuses such a job checks
  /// it here before calling `super`. It is still a checkpoint: a job giving
  /// up throws its refusal from here.
  @protected
  @mustCallSuper
  void startChild<T>(Job<T> child) {
    _checkCanRun('run a child');
    _checkChild(child, 'child');
    child as JobBase<T>;
    // Taken at the door, before any code of a domain runs: a start that code
    // makes is not the one the group made.
    final ofGroup = identical(child, _attemptChild);
    if (ofGroup) {
      _attemptChild = null;
    }
    if (_cancelledBeforeStart(child) case final cancelled?) {
      // Over already, and never started: nothing to adopt and nothing to
      // start, and the domain is not asked -- an engine released before
      // this path would take the handle in `adoptedBy`. An engine that
      // refuses such a handle does it in its own `startChild`. A checkpoint
      // all the same, as any start is: a job giving up turns it away with
      // its refusal. Else the child is linked to this job by its outcome,
      // as a child that ended under it is, so the body that lets the
      // cancellation out ends [Cancelled] by its child -- the same as when
      // the cancellation comes a moment after the start.
      final pending = identical(child, _turningAway)
          ? _turningAwayWith
          : childRefusal;
      if (pending != null) {
        if (ofGroup) {
          _attemptRefusal = pending;
        } else {
          _owner._giveRefusal(pending);
        }
        throw pending;
      }
      _owner._outcomeChild[cancelled] = child;
      return;
    }
    child
      ..adoptedBy(this)
      .._observer ??= _owner._observer
      .._parent = _owner
      .._level = _owner.level + 1;
    final Cancelled? pending;
    if (identical(child, _turningAway)) {
      pending = _turningAwayWith;
    } else {
      try {
        pending = childRefusal;
      } on Object catch (error, stackTrace) {
        // Code of a domain, and the child is adopted already: ended, not
        // left half-adopted, as a rule that throws ends it.
        child
          ..ignoreFailure()
          ..finish(Failed(error, stackTrace));
        rethrow;
      }
    }
    if (pending != null) {
      throw _refuseChild(child, pending, ofGroup: ofGroup);
    }
    _startAdopted(child, ofGroup: ofGroup);
  }

  /// Turns [child] away because this job is already giving up, and returns
  /// the cancellation to throw into the body.
  ///
  /// For a start [ofGroup], written down in the attempt before the child is
  /// told anything, and not given to the job: the group gives the refusal it
  /// throws out itself, and what it throws out may be another error. For any
  /// other start, given once the child is told: an engine whose `finish`
  /// throws gives the body its error instead.
  Cancelled _refuseChild(
    JobBase<Object?> child,
    Cancelled pending, {
    required bool ofGroup,
  }) {
    if (ofGroup) {
      _attemptRefusal = pending;
    }
    _owner._cancelChild(child, pending);
    if (!ofGroup) {
      _owner._giveRefusal(pending);
    }
    return pending;
  }

  /// Whether this job is still open to a child for [action], once the code
  /// of the domain has answered for it. Off the fields and not the getters:
  /// the getters are code of a domain too.
  void _checkStillOpen(String action) {
    if (_owner._finished) {
      throw _ClosedDoor(_owner, '$_owner has already finished, cannot $action');
    }
    if (_owner._bodyEnded) {
      throw _ClosedDoor(_owner, '$_owner has ended its body, cannot $action');
    }
  }

  /// Whether this job may start children right now, for [action].
  void _checkCanRun(String action) {
    throwIfUnattended(action);
    throwIfFinished(action);
    if (_owner.bodyEnded) {
      // The body is gone, and a child started now would be waited for by
      // nobody: the core has already left the children behind.
      throw _ClosedDoor(_owner, '$_owner has ended its body, cannot $action');
    }
  }

  /// The checks of a child that need no adoption: what it is and where it
  /// is in its life. [runAll] makes them for the whole list before the
  /// first start, so that a handle refused here leaves nothing running.
  void _checkChild<T>(Job<T> child, String name) {
    if (child is! JobBase<T> || JobBase._builtOnCore[child] != true) {
      throw ArgumentError.value('$child', name, 'is not a job of this core');
    }
    if (child is _AutoJob) {
      // Refused before the status is even looked at, so that the answer
      // does not depend on which got here first: on the same synchronous
      // stripe this call would still find it `created` and adopt it, one
      // microtask later it is already running on its own. The start of a
      // child belongs to its parent.
      throw ArgumentError.value(
        '$child',
        name,
        'starts itself; a child is made with Job.deferred',
      );
    }
    if (child is _ThenJob<Object?, Object?>) {
      // Refused before the status too, and for the same reason: while its
      // source runs this call would find it `created`, and once the source
      // has finished it is already running on its own.
      throw ArgumentError.value(
        '$child',
        name,
        'is a continuation, which starts itself once its source finishes',
      );
    }
    if (child is _SharedJob) {
      throw ArgumentError.value(
        '$child',
        name,
        'is a continuation, which finishes with its source',
      );
    }
    if (child is _EachJob) {
      // Running since the call that made it, so the status below would
      // refuse it too — with words about a job somebody started, which say
      // nothing to a caller who wrote `Job.each` where `ctx.each` belongs.
      throw ArgumentError.value(
        '$child',
        name,
        'follows its stream by itself; a child is made with ctx.each',
      );
    }
    if (_cancelledBeforeStart(child) != null) {
      // Cancelled where it stood, before anyone ran it: a race the caller
      // did not lose by mistake. [startChild] takes it as a child that ended
      // with that cancellation at its start.
      return;
    }
    if (child.status != JobStatus.created) {
      // Words of the way out too, as the refusals above give: a handle
      // started by hand, or passed to a second call, is the usual cause.
      throw StateError(
        child.status == JobStatus.running
            ? '$child is already running; a child is started by the call '
                  'that takes it, and not before'
            : '$child has already finished; a job runs once, and a child '
                  'needs a new Job.deferred',
      );
    }
  }

  /// The cancellation [child] ended with before anyone ran it, or `null`.
  ///
  /// A handle nobody adopted: one a context took and turned away was run by
  /// that call, and is refused as any handle that has had its run. The level
  /// tells, and not the parent: a job lets go of its parent when it ends.
  ///
  /// Off the fields and not the getters: the getters are code of a domain.
  static Cancelled? _cancelledBeforeStart(JobBase<Object?> child) {
    if (child._status != JobStatus.finished || child._level != 0) {
      return null;
    }
    return switch (child._outcome) {
      final Cancelled cancelled when !cancelled.started => cancelled,
      _ => null,
    };
  }

  /// Asks the rule of the domain and starts [child], adopted already.
  void _startAdopted<T>(JobBase<T> child, {required bool ofGroup}) {
    // Everything that can refuse the child happens before it joins the waiting
    // list, and a refusal that arrives as a throw — a rule of a domain, a
    // context that would not be built — ends the child rather than leaving it
    // be. By now it has a parent, a level and an observer, and a job like that,
    // left alive, would sit half-adopted: parented, levelled, never started and
    // waited for by nobody. `finish` tells the child's observer, as it does for
    // every failure handed in, and a child the rule has already ended is told
    // too. `ignoreFailure` first: the error is already on its way to the body
    // through the rethrow, and the body is where it is answered for, not the
    // zone. Two throws leave the child be after all, and the `catch` says why:
    // one that threw the routine of the child out of its start, and a stack
    // that ran out while the start was under way.
    Cancelled? markedWhileAsking;
    try {
      final rejection = beforeChildStart(child);
      if (rejection != null) {
        child.finish(rejection);
        return;
      }
      // The rule is code of a domain, and it may give up on this job while
      // answering: `solo` lets a `canStart` call `cancel()` or `close()`
      // and still say yes. A child joining the list after that would be
      // waited for by a parent whose cascade has already walked the list
      // without it, and nothing would ever reach it — a second `cancel`
      // turns around on the mark. Or the rule closed a section, and the
      // domain now knows of a cancellation the job is about to accept: the
      // refusal is asked again. Read here and refused below, outside the
      // `catch`: the child ends `Cancelled`, not `Failed(Cancelled)`. The
      // answer may itself accept a cancellation and answer `null`: the job
      // has accepted it, and it turns the child away all the same. Off the
      // field, not the getter: a domain may override that.
      markedWhileAsking = childRefusal ?? _owner._pendingCancel;
      if (markedWhileAsking == null) {
        // The rule and the refusal may also have ended the body of this job,
        // or the job, while answering: a rule that completes what the body
        // awaits with a `Completer.sync` does. The parent may then have
        // walked its list of children without this one, and a child let in
        // now would run past the end of the body. Refused as a start after
        // the body has ended is, and inside the `try`: the child ends with the
        // error, as one a rule throws at does.
        _checkStillOpen('run a child');
        // Up before the child joins the list and down once its start has
        // returned, by a store both times.
        child._startInFlight = true;
        _owner._waitFor(child);
        child
          ..start()
          .._startInFlight = false;
      }
    } on Object catch (error, stackTrace) {
      if (child._startInFlight &&
          (child._tornError != null || error is StackOverflowError)) {
        // Nothing here. The routine of the child was thrown out of the
        // start, and only the rest of that routine ends such a job: the
        // body may have run, and what it registered is released there. Or
        // the stack ran out, and whatever this did would need the stack
        // that has just run out; the check for that is itself allowed to
        // throw. The child stays where the throw left it, the mark of its
        // start still up: on the list, and the owner ends it once its own
        // body is over. A child the stack ran out on at the door of
        // `_waitFor`, before the list took it, is on no list, and nothing
        // ends it, as nothing ends a job `run` never took.
        rethrow;
      }
      // Off the list by hand: `finish` below takes a child off it, and
      // turns around on one that is over already. A rule that ended the
      // child and still let it in put such a child on the list, and its
      // start threw.
      _owner._stopWaitingFor(child);
      child
        ..ignoreFailure()
        ..finish(Failed(error, stackTrace));
      rethrow;
    }
    if (markedWhileAsking case final pending?) {
      throw _refuseChild(child, pending, ofGroup: ofGroup);
    }
  }

  @override
  void log(Object? message) => _owner._notifyLog(message);

  @override
  void unattended(FutureOr<void> Function() action) {
    // First, and by name: a context outliving its job is the mistake this
    // member is likeliest to be caught in, and the message has to say
    // which call threw. The cleanup window stays open on purpose — a
    // disposer starting work nobody waits for is what this is for.
    if (_owner.isFinished) {
      throw StateError(
        '$_owner has already finished, cannot start unattended work',
      );
    }
    // The zone a job born in this work reports to. Taken from the fork
    // around us when there is one, so nesting does not walk the address
    // one fork outwards on every level: the answer is the zone the body
    // itself runs in, however deep the call is.
    final from = (Zone.current[_unattendedKey] as Zone?) ?? Zone.current;
    runZonedGuarded<void>(
      () {
        action();
      },
      _unattendedError,
      // Two values, and the key of the second is the job's own: forks of
      // different jobs nest, and one shared key would let the inner one
      // hide the outer. Under a key of its own each job sees its own work
      // and nobody else's.
      //
      // Not the job itself as the key. A zone looks a key up by `==`, and a
      // job of a domain may well compare itself by a key of its own: of two
      // such jobs with forks nested, the inner fork would answer for the
      // outer job too, and work of one would pass for work of the other.
      zoneValues: {_unattendedKey: from, _owner._forkKey: _owner},
    );
  }

  /// The fork's handler: everything the work leaves uncaught, less this
  /// job's own giving up.
  void _unattendedError(Object error, StackTrace stackTrace) {
    if (_isOwnCancellation(error)) {
      return;
    }
    _owner._notifyLeftBehind(error, stackTrace);
  }

  /// Whether [error] is this job giving up rather than something failing.
  ///
  /// The job's own cancellation is not news: whoever listens has heard it
  /// on the outcome already. A `Cancelled` built inside the work is not
  /// this — there is nobody to cancel there, and the observer gets it.
  bool _isOwnCancellation(Object error) {
    if (error is _ClosedDoor) {
      // A door of this job it met after the job accepted a cancellation:
      // the work stops at it, and nothing failed. On a job that ended
      // otherwise, or at a door of another job, it is a mistake to hear.
      return _owner._isOwnClosedDoor(error);
    }
    // The type first: everything below compares by identity against an
    // outcome, and an outcome is not always a cancellation. Work that
    // outlived its job and threw `job.outcome!` would otherwise have a
    // `Done` or a `Failed` swallowed here.
    if (error is! Cancelled) {
      return false;
    }
    // `_outcome` and not only `_pendingCancel`: an engine that finishes a job
    // by hand never marks it, and the cancellation lives in the outcome alone.
    if (identical(error, _owner._pendingCancel) ||
        identical(error, _owner._outcome)) {
      return true;
    }
    // A child this job's own cascade took down, reaching the work through
    // `child.value`. The lookup is exact — the key is the outcome object
    // itself — so anyone else's child still comes through.
    final child = _owner._outcomeChild[error];
    return child != null &&
        error.reason is ParentCancelReason &&
        identical(_owner._cascadeChild[error.reason], child._cascadeIdentity);
  }
}

/// The zone-value key under which a fork of [JobContext.unattended]
/// carries the zone of the body. A fresh object, so nothing outside this
/// library can name it. The fork's other value is the mark of the job
/// that made it, under a key of that job's own.
final _unattendedKey = Object();

/// The context of a job of the core itself.
final class _CoreContext extends JobContextBase {
  _CoreContext(super.owner);
}

/// The [StateError] a door of a job's context throws once the job no longer
/// takes the call: it has finished, it cleans up after its body, or its body
/// has ended. A plain [StateError] to whoever catches it; the core knows it
/// apart to keep it out of `onError` when the job had accepted a cancellation
/// as the door closed and work the body left behind meets it.
final class _ClosedDoor extends StateError {
  /// The mark of the job whose door this is: its fork key, not the job, so
  /// that an error somebody keeps does not keep the job and its outcome.
  final Object _job;

  /// Whether the job had accepted a cancellation when the door threw. Taken
  /// then and not when the error comes back: a door met by a mistake before
  /// the cancellation stays a mistake when the work rethrows it after.
  final bool _afterCancel;

  _ClosedDoor(JobBase<Object?> job, super.message)
    : _job = job._forkKey,
      _afterCancel = job._pendingCancel != null || job._outcome is Cancelled;
}
