# solo and bloc, side by side

This guide compares [solo](https://pub.dev/packages/solo) with `Bloc` and
`Cubit` through eleven controller scenarios. Each section states the required
behavior, starts from the code that habit or the API's own vocabulary leads to,
and says what that code actually does. Only then does it show the
implementations that meet it — bloc's and solo's — with what the library
handles and what remains application code.

That code is the section's first attempt, and the states and traces quoted
under it are what running it produces. It is written with bloc, like the answer
under the bloc heading after it: that heading adds the version that meets the
requirement. Where one attempt does not get close enough to that, a second
follows under its own heading. Reading the attempts before the answer is the
point of the section. A reader who already knows the trap can skip to the bloc
heading and `### Solo`, or to the line that closes the section, **What solo
gives**.

The scenarios in order, with what the first attempt tries, what the answer of
bloc uses and what the solo version uses:

| Scenario | What the first attempt tries | What bloc uses | What solo uses |
| --- | --- | --- | --- |
| [Ordering updates to shared state](#ordering-updates-to-shared-state) | An event type per command, and `sequential()` on each of the two handlers | One registration for the common supertype, with `sequential()` | The one queue of the controller |
| [An observer fails during a state update](#an-observer-fails-during-a-state-update) | An observer, and a journal kept in `onChange`, both calling `super` first | A guard inside the observer | `Solo.observer`, whose failure does not reach the job |
| [Closing and cancelling in-flight work](#closing-and-cancelling-in-flight-work) | A `sequential()` handler that publishes the reply, then adds `MarkReplyRead` | `isClosed` checked before the call and after it | `close()`, which cancels the running job at `ctx.abandonable` |
| [Leaving a loading state when the work is cancelled](#leaving-a-loading-state-when-the-work-is-cancelled) | The reset to `Initial` in `finally` | The reset published from the `CancelRefresh` handler | `ifCancelled`, and `lastJobWhere` to find the job to cancel |
| [Restarting one operation within a shared queue](#restarting-one-operation-within-a-shared-queue) | A registration per command, and `restartable()` on `seek` | The wanted `seek` and the token of the one in flight in fields, and `onEvent` to stop it | `Policy.restart` on `seek`, with `ctx.join` and its `onCancel` |
| [Typed methods with queued execution](#typed-methods-with-queued-execution) | `Cubit` methods that return futures | Function events, and a cancel token per move | Methods that return a `Job`, with `Policy.restart` |
| [Removing selected pending work](#removing-selected-pending-work) | A leaving flag that the handler checks | The screen generation recorded on each event | `queue.removeWhere`, and `cancellable: false` on what has to run |
| [Awaiting a particular request](#awaiting-a-particular-request) | A completer on the event, and `droppable()` on the payment | A map of the payments in flight; for `Cubit`, a map and a future chain | A key per order with `Policy.droppable`, and the job the caller awaits |
| [Reacting to an independent external state change](#reacting-to-an-independent-external-state-change) | One registration for the build and the revocation | A registration of its own for the revocation, and a check of the state on both sides of the await of the build | `externalSetState`, and `enqueue<SignedIn, void>` on the build |
| [Finishing an in-flight write before restarting](#finishing-an-in-flight-write-before-restarting) | `restartable()` on the upload loop | A lock shared by the device calls | `Policy.restart`, with `ctx.join` around each write |
| [Releasing a resource returned after cancellation](#releasing-a-resource-returned-after-cancellation) | A check of `emit.isDone` before the result is used | A `try`/`finally` that owns the acquired buffer | `dispose` on `ctx.abandonable` |

`Bloc` processes events in handlers, and each `on<E>` call is one registration:
a handler for the events of type `E` and the transformer that determines how
those events are scheduled. `Cubit` exposes methods that update state directly;
it does not provide an event queue.

In `solo`, a controller method normally creates a `Job<T>` and adds it to a
queue of the controller. The jobs of a queue are root jobs, and they run one at
a time: a `Solo` has one queue, and a `SoloLanes` has one for each of its
lanes. The caller can await `job.value` for a value or exception, or `job.done`
for a `Done`, `Failed` or `Cancelled` outcome. Queue policies apply to
individual submissions.

The examples introduce other solo APIs where they are used. The
[README](https://github.com/vi-k/solo/blob/main/packages/solo/README.md) is the
introduction, and the pages it lists under
[Guides](https://github.com/vi-k/solo/blob/main/packages/solo/README.md#guides)
hold the detailed contracts. An app that keeps bloc can put the controllers of
these sections under its blocs; [solo under bloc](bloc.md) shows the bridges,
what they cost and three sections where the controller takes a workaround off
the bloc.

Examples use separate application models: the player's `Ready` is not the
report's `Ready`. Supporting state classes, event classes and fake APIs are not
shown here: they live with the code that extracts these examples from the
document, `tool/doc_snippets.py` in the repository. The examples were checked
with bloc 9.2.1, bloc_concurrency 0.3.0 and the local solo 1.0.0 source. Traces
describe those runs, not timing guarantees for arbitrary devices.

## Correspondences

The main API correspondences, for a reader who knows bloc:

| bloc | solo |
| --- | --- |
| `Bloc<E, S>`, `Cubit<S>` | `Solo<S>`, with one queue, and `SoloLanes<S>`, with a queue per lane; a `ValueListenable` with `SoloListenable` from `flutter_solo` mixed in |
| `BlocBase<S>`, the base of both | `SoloController<S>`, the base of both |
| Event class, `on<E>`, `add(E())` | Method returning `Job<T>` |
| `EventTransformer` | `Policy` on a job submission |
| `emit(next)` | `ctx.emit(next)` |
| `if (emit.isDone) return;` | Cancellation checkpoints such as `ctx.abandonable` and `ctx.check` |
| `emit.onEach`, `emit.forEach` | `ctx.each(stream, onData)` |
| `state`, `stream` | `currentState`, `addListener`, `addChangeListener`; `stream` with `SoloStream` mixed in |
| `BlocObserver` | `SoloObserver` |
| `BlocBuilder`, `BlocSelector` | `ValueListenableBuilder` or `SoloBuilder`, and `SoloSelector`; the last two are in `flutter_solo` |
| `BlocListener` for a change this screen did not make | `SoloListener` from `flutter_solo`; its reaction is a job, cancelled when the screen leaves |
| `BlocListener` for an operation's result | Await that operation's `job.done`; for news that outlives the screen, [a notice the screen accepts](state.md#a-notice-the-screen-accepts) |
| `BlocProvider` | Deliberately not part of the package: dependencies are passed by other means and packages, such as [scopo](https://pub.dev/packages/scopo), and a provider would close a controller from a synchronous `dispose`, no better than a `State` does |
| `close()` | `close()` |
| `blocTest` | `test` and an awaited job outcome |

`sequential`, `droppable` and `restartable` correspond to `Policy.sequential`,
`Policy.droppable` and `Policy.restart`, and are not the same thing renamed: a
transformer rules every event of its registration, a policy the jobs with one
key.
[Restarting one operation within a shared queue](#restarting-one-operation-within-a-shared-queue),
[Awaiting a particular request](#awaiting-a-particular-request) and
[Finishing an in-flight write before restarting](#finishing-an-in-flight-write-before-restarting)
show where the two part. `Policy.keepLatest` removes queued work with the same
key while leaving the running job alone. No policy runs root jobs side by side:
the root jobs of a `Solo` run one at a time, and so do those of each lane of a
`SoloLanes`, while a pool of a `SoloLanes` runs up to a set number at once and
the jobs of one key one at a time, as in
[A pool of places](lanes.md#a-pool-of-places). Other independent concurrent
work goes to children, to lanes of their own, as in
[Two queues over one state](lanes.md#two-queues-over-one-state), or to separate
controllers, as in
[A tap that does not wait for a reload](jobs.md#a-tap-that-does-not-wait-for-a-reload).

## Ordering updates to shared state

A notes controller uploads a note and refreshes the list from the server. If
refresh starts before upload completes, its response can contain the old list.
Publishing that response after upload would remove the new note from local
state, even if both handlers read the latest local state. The requirement is to
serialize the complete operations, including I/O.

### The first attempt

An event type per command, a handler per event, and on both of them the
transformer whose name is the requirement:

```dart
// The first attempt: two queues, and a stale list wins.
class SplitNotesBloc extends Bloc<NotesEvent, NotesState> {
  final Api _api;

  SplitNotesBloc(this._api) : super(const NotesState()) {
    on<UploadNote>((e, emit) async {
      emit(state.copyWith(uploading: true));
      await _api.upload(e.note);
      emit(state.copyWith(notes: [...state.notes, e.note], uploading: false));
    }, transformer: sequential());
    on<RefreshList>((e, emit) async {
      final serverNotes = await _api.list();
      emit(state.copyWith(notes: serverNotes));
    }, transformer: sequential());
  }
}
```

The server holds one note, `n0`, and the screen adds `UploadNote(n1)` and
`RefreshList` one right after the other. The final state is
`NotesState([n0], uploading: false)`: the uploaded note is not in it. The order
of execution says why. Below are the server's own entries and every
publication, each with the event that made it; the local list starts empty
because nothing has been read yet:

```text
UploadNote emits [], uploading: true
upload n1 starts
list reads [n0]
server receives n1 and holds [n0, n1]
UploadNote emits [n1], uploading: false
RefreshList emits [n0]
```

Refresh reads the server on line three, before the upload reaches it on line
four, and publishes that answer on line six, after the upload has published its
own. Both requests are in flight at once, and a handler publishes when its
response arrives, not when the server produced it. The server answers the list
with what it holds at that moment, and the answer is still on its way back when
the upload of the new note lands and publishes. This can happen with a long
list or a slow connection. Nobody can guarantee that responses from the server
arrive in the order the requests went out. The response is older than the state
it replaces, and no reading of the local `state` inside either handler can
tell: the obsolete list is in the response, not in the state.

Each transformer schedules the events of its own registration, but here there
are two registrations, so the two handlers still run at the same time. The
[per-handler ordering discussion](https://github.com/felangel/bloc/issues/2790)
describes that distinction.

The same two registrations have another way to lose the note, and this one
involves no transformer at all. Written in a single line,
`emit(state.copyWith(notes: await _api.list()))` evaluates the receiver `state`
before it awaits the argument, so the state it publishes was read while the
upload was still under way. That variant ends at
`NotesState([n0], uploading: true)` and overwrites the upload flag as well.

### The second attempt

The missing half is one registration for both commands. By itself it is not
enough either: a registration that names no transformer gets the default one,
and the default runs its events concurrently. That default is one field,
`Bloc.transformer`, which a program may assign. Each `Bloc` reads it while
being constructed, so an assignment governs the blocs made after it and leaves
the ones already alive as they were:

```dart
// The second attempt: one registration, but no queue.
class ConcurrentNotesBloc extends Bloc<NotesEvent, NotesState> {
  final Api _api;

  ConcurrentNotesBloc(this._api) : super(const NotesState()) {
    on<NotesEvent>((e, emit) async {
      switch (e) {
        case UploadNote(:final note):
          emit(state.copyWith(uploading: true));
          await _api.upload(note);
          emit(state.copyWith(notes: [...state.notes, note], uploading: false));
        case RefreshList():
          final serverNotes = await _api.list();
          emit(state.copyWith(notes: serverNotes));
      }
    });
  }
}
```

The state is `NotesState([n0], uploading: false)` again, from an order
identical to the one above, line for line. The two attempts fail for different
reasons. The first has two queues, one per registration, and neither waits for
the other. The second has one registration but no queue at all: the default
transformer starts every event at once, without waiting for the one before. The
result does not tell them apart.

### Bloc

Both halves together: one registration for the common supertype, with
`sequential()` on it:

```dart
class NotesBloc extends Bloc<NotesEvent, NotesState> {
  final Api _api;

  NotesBloc(this._api) : super(const NotesState()) {
    on<NotesEvent>((e, emit) async {
      switch (e) {
        case UploadNote(:final note):
          emit(state.copyWith(uploading: true));
          await _api.upload(note);
          emit(state.copyWith(notes: [...state.notes, note], uploading: false));
        case RefreshList():
          final serverNotes = await _api.list();
          emit(state.copyWith(notes: serverNotes));
      }
    }, transformer: sequential());
  }
}
```

The final state is `NotesState([n0, n1], uploading: false)`, and one line of
the order has moved:

```text
UploadNote emits [], uploading: true
upload n1 starts
server receives n1 and holds [n0, n1]
UploadNote emits [n1], uploading: false
list reads [n0, n1]
RefreshList emits [n0, n1]
```

Refresh now reads a server that already holds the note, so the answer it
publishes is not obsolete. The ordering is what makes the response current;
checking the local state on arrival would not have.

One registration also means one transformer for every command handled there, so
each operation that needs this ordering has to be handled in it.

### Solo

The jobs that the methods of one controller create share its queue:

```dart
final class NotesController extends Solo<NotesState> {
  final Api _api;

  NotesController(this._api) : super(const NotesState());

  Job<void> upload(Note note) => enqueue<NotesState, void>(key: 'upload', (
    ctx,
  ) async {
    ctx.emit(ctx.state.copyWith(uploading: true));
    await ctx.join(() => _api.upload(note));
    ctx.emit(
      ctx.state.copyWith(notes: [...ctx.state.notes, note], uploading: false),
    );
  });

  Job<void> refresh() => enqueue<NotesState, void>(key: 'refresh', (ctx) async {
    final serverNotes = await ctx.abandonable(_api.list);
    ctx.emit(ctx.state.copyWith(notes: serverNotes));
  });
}
```

`ctx.join(action)` calls the operation and waits for it. After a successful
response it checks cancellation before returning the result. Upload uses `join`
so that even a cancelled upload holds the queue until the server has answered:
the queue does not start the next job while the upload is still in progress.
`refresh` uses `ctx.abandonable`, which can stop waiting on cancellation
because this example allows its read result to be abandoned.

The final state is also `NotesState([n0, n1], uploading: false)`, from the same
order as the bloc above, with job keys where that run has event types:

```text
upload emits [], uploading: true
upload n1 starts
server receives n1 and holds [n0, n1]
upload emits [n1], uploading: false
list reads [n0, n1]
refresh emits [n0, n1]
```

There is nothing to remember here about transformers or the order events are
processed in: there is no transformer to pass and no scheduling to choose. The
root jobs of a `Solo` run one at a time, and that is the only way they run.
Ready jobs start in the order they were added. Two things change that order,
and each happens only where the code asks for it. `enqueueJob` with
`first: true` puts a job ahead of what is waiting, and a job waiting for an
accumulation window can be passed by a ready one standing behind it. Both are
on the jobs page, in
[Working the queue directly](jobs.md#working-the-queue-directly). Adding
another queued method to a `Solo` preserves the ordering, because its queue is
one per controller rather than one per command; no arrangement of its methods
can give two of them a queue each. A `SoloLanes` gives a queue to each lane its
constructor declares, so where the ordering splits is written in one place. The
same queue also holds back a command that does not touch the notes, a change of
filter say: it waits behind a refresh like any other. Such a command goes to a
lane of its own, as in
[Two queues over one state](lanes.md#two-queues-over-one-state) on the lanes
page, or to a separate controller, as in
[A tap that does not wait for a reload](jobs.md#a-tap-that-does-not-wait-for-a-reload)
on the jobs page. This guarantee covers root jobs; child jobs can run inside a
parent, in parallel too, and independent external changes have a separate path
described in
[Reacting to an independent external state change](#reacting-to-an-independent-external-state-change).

Use context waiting methods inside job bodies to check cancellation and state
rules. A plain `await` still keeps the body and queue occupied but does not
react to cancellation.

Work started without awaiting it can outlive the job; it must not be assumed to
finish before `close()`. That is how a Dart future works: nothing ties it to
the code that started it, so neither the job nor the controller knows it
exists. If such work has to end before the job does, it is started as a child
with `ctx.run`. The parent waits for its children even when its body does not
await them, the queue does not start the next job until then, and `close()`
waits for them too. The page [Children and chains](children.md) covers them.

**What solo gives:** after upload and refresh the state is
`NotesState([n0, n1], uploading: false)`, because the root jobs of a `Solo` run
one at a time and there is no transformer to pass.

## An observer fails during a state update

A recorder starts its native recording, publishes `Recording`, then arms a
level meter. A telemetry observer throws while processing the update. The
recorder operation should finish independently of telemetry reporting.

### The first attempt

An observer that reports every change, and a controller that keeps a local
journal of them. Both are written the way the hooks invite, calling `super`
first:

```dart
// The first attempt: an observer that throws stops the emit.
class RecorderBloc extends Bloc<StartRecording, RecorderState> {
  final Recorder _recorder;
  final Journal _journal;

  RecorderBloc(this._recorder, this._journal) : super(const Idle()) {
    on<StartRecording>((e, emit) async {
      await _recorder.start();
      emit(const Recording());
      _recorder.armMeter();
    });
  }

  @override
  void onChange(Change<RecorderState> change) {
    super.onChange(change);
    _journal.note('${change.nextState}');
  }
}

class TelemetryObserver extends BlocObserver {
  final Telemetry _telemetry;

  TelemetryObserver(this._telemetry);

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    _telemetry.send(change.nextState);
  }
}
```

With telemetry down, so that every `send` throws, the device starts, but the
state remains `Idle`. The level meter is never armed. The local journal is
empty too, and not through an unlucky line order: `onChange`'s own
documentation asks for `super.onChange` to be called first, which puts the
global observer ahead of the controller's own note. Writing that note before
`super` saves the journal — it then holds `[Recording]` — and saves nothing
else: the state is still `Idle` and the meter still unarmed. The handler ends
with `telemetry unavailable`, which lands in the zone unhandled, and the same
observer failure in a `Cubit` method reaches the method's caller.

Both `Bloc` and `Cubit` publish through `BlocBase.emit`. It calls `onChange`
before updating the state, and an error from that call is passed to `onError`
and rethrown — into the handler that was publishing. The reporting an observer
exists for is therefore on the same path as the operation it reports on.

### Bloc and Cubit

Catch telemetry errors within the observer, so that they cannot interrupt the
update:

```dart
class GuardedTelemetryObserver extends BlocObserver {
  final Telemetry _telemetry;
  final Log _fallback;

  GuardedTelemetryObserver(this._telemetry, this._fallback);

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    try {
      _telemetry.send(change.nextState);
    } on Object catch (error, stackTrace) {
      _fallback.write(error, stackTrace);
    }
  }
}
```

With the guard the state reaches `Recording`, the device gets both calls,
`[native start, arm meter]`, and the journal holds `[Recording]`. The fallback
logger receives the telemetry error. This approach works when every relevant
observation callback handles its failures and its fallback does not throw.

`onError` is not a second place to put that guard. `emit` catches the
exception, hands it to `onError` and rethrows it, so an override there reports
the failure without preventing it. With `onError` overridden and the observer
still throwing, the state ends at `Idle` with the meter unarmed, exactly as
without the guard. The failure is reported twice: once by `emit`, once by the
handler it broke.

### Solo

The observer, installed as `Solo.observer`, and the controller's own hooks are
invoked independently. Each hook's exception is reported to the current Dart
zone:

```dart
final class RecorderController extends Solo<RecorderState> {
  final Recorder _recorder;
  final Journal _journal;

  RecorderController(this._recorder, this._journal) : super(const Idle());

  Job<void> start() => enqueue<RecorderState, void>(key: 'start', (ctx) async {
    await ctx.join(_recorder.start);
    ctx.emit(const Recording());
    _recorder.armMeter();
  });

  @override
  void onChange(SoloTransition<RecorderState> transition) =>
      _journal.note('${transition.current}');
}

final class TelemetryObserver extends SoloObserver {
  final Telemetry _telemetry;

  TelemetryObserver(this._telemetry);

  @override
  void onChange(
    SoloController<Object> solo,
    SoloTransition<Object> transition,
  ) => _telemetry.send(transition.current);
}
```

`SoloObserver` receives `SoloController<Object>` because it observes
controllers with different state types. The controller's own hook uses its
specific state type.

With the throwing observer, the state still reaches `Recording`, the meter is
armed, the journal holds `[Recording]` and the job finishes with `Done(null)`:
the failing hook changes neither the job's outcome nor the queue. The telemetry
error goes to `Zone.current.handleUncaughtError` — to whatever the application
already does with uncaught asynchronous errors, and nowhere else. Left
unhandled there it can still terminate the application: hook isolation keeps
the operation's control flow, it does not take over the reporting. The
controller's own hook goes the same way: had `_journal.note` thrown, its error
would reach the zone too. The observer would not hear it, because its `onError`
is for what a job threw, not for what a hook threw.

**What solo gives:** an observer that throws changes neither the job's outcome
nor the queue: the state reaches `Recording`, the meter is armed, and the
observer's error goes to the zone and nowhere else.

## Closing and cancelling in-flight work

A user sends a chat message and leaves the screen before the reply arrives. The
controller must prevent the old operation from updating a closed screen or
scheduling follow-up work after closure: the user never saw the reply, and
marking it read would tell the server that they did.

### The first attempt

The screen is gone and the controller is closed, so the handler is written as
though closing had ended it:

```dart
// The first attempt: closing does not end the handler.
class UnguardedChatBloc extends Bloc<ChatEvent, ChatState> {
  final Api _api;

  UnguardedChatBloc(this._api) : super(const ChatState()) {
    on<SendMessage>((e, emit) async {
      final reply = await _api.send(e.text);
      emit(state.withReply(reply));
      add(const MarkReplyRead());
    }, transformer: sequential());
    on<MarkReplyRead>((e, emit) => _api.markRead(), transformer: sequential());
  }
}
```

With `sequential()`, `close()` waits for the API call still in flight, and the
state after it is `ChatState(reply to hi)`: the reply was published into a
controller that was already closing. The follow-up `add` then throws
`Bad state: Cannot add new events after calling close`, and that error arrives
in the zone unhandled while `close()` is still being awaited. Neither the code
that sent the message nor the code that closes the bloc is handed it. No read
is reported to the server — but only because the `add` that would have reported
it is the call that threw. Half the requirement holds by the accident that
broke the other half.

Closing behavior depends on the transformer in the versions of bloc named at
the top of this page. With `sequential()`, `close()` runs the queue out: the
handler in flight and every event waiting behind it are handled in turn, each
of them can still emit, and `close()` returns after the last. With
`concurrent` — the one a registration gets by default — or with `restartable`
there is no queue to run: every event added before `close()` reaches its
handler at once, since nothing holds it back. With `droppable` the events that
arrived while a handler was busy were dropped on arrival. In these three cases
`close()` returns before the bodies finish, and the cancelled emitters ignore
the writes that follow. No case interrupts an API call or the rest of a handler
body, and none drops an event the transformer had let through.

### Bloc

This sequential handler checks closure before its call and after it:

```dart
class ChatBloc extends Bloc<ChatEvent, ChatState> {
  final Api _api;

  ChatBloc(this._api) : super(const ChatState()) {
    on<SendMessage>((e, emit) async {
      if (isClosed) return;
      final reply = await _api.send(e.text);
      if (isClosed) return;
      emit(state.withReply(reply));
      add(const MarkReplyRead());
    }, transformer: sequential());
    on<MarkReplyRead>((e, emit) => _api.markRead(), transformer: sequential());
  }
}
```

The check after the call prevents both the reply update and the `MarkReplyRead`
event. The check before it is for the messages queued behind: `close()` still
runs the `sequential()` queue out, but their handlers now return before calling
the API. So closing waits for the call already in flight and its handler, and
for nothing else. Both checks need bloc 9.2.1 or later: from that version
`isClosed` is true as soon as `close()` begins, and before it only once
`close()` had finished. The separate `MarkReplyRead` registration is safe for
this example because it does not write shared state; otherwise the ordering
concern of
[Ordering updates to shared state](#ordering-updates-to-shared-state) would
apply.

`add` after close throws `StateError`, so callers that can submit late events
need their own handling. A `Cubit` method also continues after closure, but its
direct `emit` then throws rather than using a cancelled handler emitter.

Another case is an unawaited future that emits after its handler completed
normally, while the `Bloc` is still open. This triggers a debug assertion; with
assertions disabled, the late write changes state. The
[completed-handler issue](https://github.com/felangel/bloc/issues/2961)
discusses this lifetime constraint. Cancellation support is also discussed in
[the async-operation proposal](https://github.com/felangel/bloc/issues/3069).

### Solo

`close()` stops accepting jobs, cancels queued jobs, requests cancellation of
the running job and waits for its completion, including cleanup:

```dart
final class ChatController extends Solo<ChatState> {
  final Api _api;

  ChatController(this._api) : super(const ChatState());

  Job<void> send(String text) =>
      enqueue<ChatState, void>(key: 'send', (ctx) async {
        final reply = await ctx.abandonable(() => _api.send(text));
        ctx.emit(ctx.state.withReply(reply));
        markReplyRead();
      });

  Job<void> markReplyRead() =>
      enqueue<ChatState, void>((ctx) => ctx.abandonable(_api.markRead));
}

Future<void> onScreenClosed(ChatController chat) async {
  await chat.close();
  chat.send('bye'); // never runs: the job comes back Cancelled(closed)
}
```

In this body, `ctx.abandonable` throws `Cancelled` when closing cancels the
job. The reply update and `markReplyRead()` call are not reached. That method
would submit a separate root job through the controller's `enqueue`; it is not
a child of `send`.

With a plain await instead, closing would wait for the API response. The
`ctx.emit` after it would still throw `Cancelled`, so the reply would not be
published. Calls made after closure return jobs already completed with
`Cancelled(closed)`, so the call site needs no `isClosed` guard.

A message still queued behind the running one ends `Cancelled(closed)` without
starting, so it never reaches the API, as with the check before the call in the
bloc above. The difference is the call already in flight: `ctx.abandonable`
lets go of it, and `close()` returns without waiting for its reply, where the
bloc waits for it. When queued work has to go out,
`close(mode: SoloCloseMode.drain)` runs the queue first, as `sequential()` does
without the check before the call;
[Cancelling and closing a controller](cancellation.md#cancelling-and-closing-a-controller)
on the cancellation page takes it apart. The `markReplyRead()` each reply calls
still comes back `Cancelled(closed)` there, because a closing controller takes
no new root job.

A `ctx` is valid while its job runs, and the unawaited future of the bloc
heading above has a counterpart here. A body that starts a future and does not
await it returns, and the future then calls `ctx.emit` on a job that is over.
That call throws `Bad state: Job(send) has already finished, cannot emit` with
a hint at the way out, in debug and release alike, and the state stays as it
was. Where bloc has an assertion that disappears in release, this is an
ordinary error that does not.

**What solo gives:** `close()` cancels the running job at `ctx.abandonable` and
returns without waiting for the reply; the reply update and `markReplyRead()`
are not reached, and a queued message or a call after `close()` ends
`Cancelled(closed)`, with no `isClosed` check in the code.

## Leaving a loading state when the work is cancelled

Cancellation can also happen while the controller remains open. A refresh
indicator has two states, `Initial` and `Loading`. A `StartRefresh` event
begins work; `CancelRefresh` cancels that handler through the same
`restartable()` registration. The indicator must return to `Initial` when the
refresh is cancelled. This example tracks only whether refresh is active; the
API returns no data to display.

### The first attempt

The reset belongs where the work ends, whichever way it ends, and `finally` is
where a body says that:

```dart
// The first attempt: finally emits into a cancelled emitter.
class RefreshBloc extends Bloc<RefreshEvent, RefreshState> {
  final RefreshApi _api;

  RefreshBloc(this._api) : super(const Initial()) {
    on<RefreshEvent>((event, emit) async {
      if (event is CancelRefresh) return;
      emit(const Loading());
      try {
        await _api.refresh();
      } finally {
        emit(const Initial());
      }
    }, transformer: restartable());
  }
}
```

After `StartRefresh`, state is `Loading`. `CancelRefresh` replaces that handler
but publishes no new state. The API future continues running. When it
eventually completes, `finally` calls the old, cancelled emitter, which ignores
`Initial`. The state therefore remains `Loading` even after the API call ends.
Cancellation itself did not throw into the old body.

### Bloc

Publish the reset from the handler that is actually running — the one for the
cancel event. Replace the `CancelRefresh` branch with:

```dart
if (event is CancelRefresh) {
  emit(const Initial());
  return;
}
```

Now state becomes `Initial` when the cancel event is handled. The old handler's
later `emit` is still ignored and cannot overwrite a newer refresh. With
`restartable`, all event types in this registration can replace the current
handler; a separate `on<CancelRefresh>` registration would not cancel
`StartRefresh` by itself.

### Solo

Attach the reset to the operation's final outcome:

```dart
final class RefreshController extends Solo<RefreshState> {
  final RefreshApi _api;

  RefreshController(this._api) : super(const Initial());

  Job<void> refresh() => enqueue<RefreshState, void>(
    key: 'refresh',
    policy: Policy.restart,
    ifFailed: (state, error, stackTrace) => const Initial(),
    ifCancelled: (state, cancelled) => const Initial(),
    (ctx) async {
      ctx.emit(const Loading());
      await ctx.abandonable(_api.refresh);
      ctx.emit(const Initial());
    },
  );

  Job<void>? cancelRefresh() {
    final refresh = lastJobWhere((job) => job.key == 'refresh');
    unawaited(refresh?.cancel());
    return refresh;
  }
}
```

`cancelRefresh()` finds the running refresh by its key and cancels it, so
cancelling takes no more than the controller — as sending `CancelRefresh` takes
no more than the bloc. It hands back the job it is cancelling rather than a
future, for the same reason `refresh()` does: `controller.cancelRefresh();` is
a finished statement, and a project with `discarded_futures` enabled has
nothing to say about it. A caller that wants the outcome awaits
`controller.cancelRefresh()?.done` instead, and `null` there means there was
nothing to cancel.

`lastJobWhere` searches the queue from the end and falls back to the running
job, so it answers with the queued refresh when one is waiting. That order is
the one this method needs: a refresh can only be queued behind another because
a second `refresh()` was called, and `Policy.restart` cancelled the running one
at that moment. `ctx.abandonable` ends the wait for the API, and `ifCancelled`
returns `Initial` before the queue proceeds. A successful refresh publishes
`Initial` from the body; `ifFailed` resets the indicator on failure while the
job still reports `Failed`.

The timing differs: bloc's cancel-event handler updates state when it runs,
while solo's state handler runs after the cancelled job's cleanup. Neither
example stops the API operation itself. If an independent external state makes
the solo job invalid, its final state handlers are skipped.
[Reacting to an independent external state change](#reacting-to-an-independent-external-state-change)
explains external state, and
[State after failure or cancellation](state.md#state-after-failure-or-cancellation)
on the state page gives the rules of these handlers.

**What solo gives:** `ifCancelled` returns the indicator to `Initial` after the
cancelled job's cleanup, `ifFailed` resets it on failure, and `cancelRefresh()`
finds the refresh to cancel by its key.

## Restarting one operation within a shared queue

A player must run `play`, `pause` and `seek` one at a time. During a slider
drag, queued `seek` positions become obsolete and an active `seek` should stop
before its replacement starts. `play` and `pause` retain their order. The
player API in this example accepts a token and returns when cancelled.

### The first attempt

One registration per command, and on the one that must be replaceable, the
transformer named after the requirement:

```dart
// The first attempt: three registrations, and every seek runs.
class SplitPlayerBloc extends Bloc<PlayerCommand, PlayerState> {
  final Player _player;

  SplitPlayerBloc(this._player) : super(const PlayerState()) {
    on<Play>((e, emit) => _player.play(), transformer: sequential());
    on<Pause>((e, emit) => _player.pause(), transformer: sequential());
    on<Seek>((e, emit) async {
      await _player.seek(e.position);
      emit(PlayerState(position: e.position));
    }, transformer: restartable());
  }
}
```

The user starts playback, drags the slider through three positions and presses
pause: `Play`, `Seek(1ms)`, `Seek(2ms)`, `Seek(3ms)`, `Pause`, one after
another with nothing awaited in between.

The device trace is `[play start, seek 1 start, seek 2 start, pause start,
seek 3 start, play end, pause end, seek 1 end, seek 2 end, seek 3 end]`, and
the final state is `PlayerState(3ms)` — the position the user asked for. What
the device made of five commands running at once, the state does not say.

Two things went wrong at once. A transformer orders the events of one
registration and nothing beyond it, and there are three registrations here: a
`pause` waits for another `pause` and never for `play`. And `restartable()`
cancels the replaced handler's emitter without stopping the native call it is
awaiting: all three seeks ran on the device, the third of them after `pause`.
Only the last `emit` reached the state, which is why the state alone shows none
of this.

### The second attempt

One registration for all three commands, so that one queue holds them all:

```dart
// The second attempt: one queue that keeps every obsolete seek.
class SerialPlayerBloc extends Bloc<PlayerCommand, PlayerState> {
  final Player _player;

  SerialPlayerBloc(this._player) : super(const PlayerState()) {
    on<PlayerCommand>((command, emit) async {
      switch (command) {
        case Play():
          await _player.play();
        case Pause():
          await _player.pause();
        case Seek(:final position):
          await _player.seek(position);
          emit(PlayerState(position: position));
      }
    }, transformer: sequential());
  }
}
```

The commands now reach the device in the order they were pressed, and the state
ends at `PlayerState(3ms)` again — this time with the device agreeing, since it
really is paused at the third position. The trace is `[play start, play end,
seek 1 start, seek 1 end, seek 2 start, seek 2 end, seek 3 start, seek 3 end,
pause start, pause end]`.

What the queue cannot do is drop what the drag has already made pointless.
Positions 1 and 2 were obsolete before they started, and the device seeks to
each of them in turn; `pause` waits behind all three. Ordering and replacement
are separate requirements, and `sequential()` answers only the first.

### Bloc

The one queue stays. What the implementation adds is a way to tell which `seek`
is still wanted and to stop the one in flight:

```dart
class PlayerBloc extends Bloc<PlayerCommand, PlayerState> {
  final Player _player;
  Duration? _newestSeek;
  CancelToken? _seeking;

  PlayerBloc(this._player) : super(const PlayerState()) {
    on<PlayerCommand>((command, emit) async {
      switch (command) {
        case Play():
          await _player.play();
        case Pause():
          await _player.pause();
        case Seek(:final position):
          if (position != _newestSeek) return;
          final token = CancelToken();
          _seeking = token;
          await _player.seek(position, cancelToken: token);
          _seeking = null;
          if (token.cancelled) return;
          emit(PlayerState(position: position));
      }
    }, transformer: sequential());
  }

  @override
  void onEvent(PlayerCommand event) {
    super.onEvent(event);
    if (event is Seek) {
      _newestSeek = event.position;
      _seeking?.cancel();
    }
  }
}
```

`onEvent` runs inside `add`, before the event reaches the queue: it records the
newest position and cancels the token of a `seek` already in flight. The
handler does the rest — it drops a position that is no longer the newest, and,
being sequential, waits for the player to return before it proceeds.

For positions `1, 2, 3` queued together, the device receives
`[play, seek 3, pause]`. If `seek 1` is already active when `seek 3` arrives,
the trace is `[seek 1 start, seek 1 stopped, seek 3 start, seek 3 end]`.

Comparing position values is insufficient when the drag repeats a value. Input
`1, 2, 1` produces `[play, seek 1, seek 1, pause]`. Telling such events apart
means marking each one as it arrives instead of comparing what it carries. That
is the scheme [Removing selected pending work](#removing-selected-pending-work)
writes out, with the condition it comes with: the events have to be distinct
objects.

The application keeps three things right: which position is the newest
(`_newestSeek`), which token belongs to the `seek` in flight (`_seeking`), and
the check after the await that keeps a cancelled `seek` from publishing. A
command that needs a different replacement rule brings its own branch and its
own bookkeeping into the same handler. And `add` returns nothing, so a skipped
or interrupted `seek` leaves the caller no outcome to read.

### Solo

Queue policy belongs to each job submission, and `Ready` is the working state
type these player jobs accept:

```dart
enum PlayerKey { play, pause, seek }

final class PlayerController extends Solo<PlayerState> with SoloStream {
  final Player _player;

  PlayerController(this._player) : super(Ready());

  Job<void> play() => enqueue<Ready, void>(key: PlayerKey.play, (ctx) async {
    await ctx.join(_player.play);
    ctx.emit(ctx.state.copyWith(playing: true));
  });

  Job<void> pause() => enqueue<Ready, void>(key: PlayerKey.pause, (ctx) async {
    await ctx.join(_player.pause);
    ctx.emit(ctx.state.copyWith(playing: false));
  });

  Job<void> seek(Duration position) => enqueue<Ready, void>(
    key: PlayerKey.seek,
    policy: Policy.restart,
    (ctx) async {
      final token = CancelToken();
      await ctx.join(
        () => _player.seek(position, cancelToken: token),
        onCancel: token.cancel,
      );
      ctx.emit(ctx.state.copyWith(position: position));
    },
  );
}
```

`Policy.restart` removes cancellable queued seeks with the same key and
requests cancellation of the active `seek`. The `onCancel` of `ctx.join`
forwards that request to the player immediately. `ctx.join` waits for the
operation to return before the current job can finish and the replacement can
start. If the operation throws as it stops, its error reaches the body, and the
job's outcome still remains cancelled. The error then goes to the controller's
`onError` hook and on to `onUnanswered`, as any failure of the body of a
cancelled job does, unless the application has named it once in
`Job.isCancellationError`.

`with SoloStream` adds the `stream` of states these traces are read from; the
policy does not need it. The traces are those of the bloc answer above:
`[play, seek 3, pause]` for the drag, and
`[seek 1 start, seek 1 stopped, seek 3 start, seek 3 end]` when `seek 1` is
already active. `pause` and `play` remain in the same queue with their default
sequential policy. The token is local to the `seek` body, and callers can
inspect the outcome of each `seek`, including `Cancelled(replaced)` for a
replaced request.

**What solo gives:** with `Policy.restart` on `seek` only, the device gets
`[play, seek 3, pause]`, a `seek` in flight stops before its replacement
starts, and every `seek` has an outcome to read.

## Typed methods with queued execution

A map exposes `moveTo` and `setZoom`. Callers should invoke them as methods of
the controller itself, as in `controller.moveTo(point)`, with their own
arguments and without a class per command. A move made stale by a newer one
should not hold the map: rapid drag updates should leave it at the latest
position without driving it through every older one first, and a zoom should
not cancel a move. In the scenario below a drag sends position 1, then, while
the map is still moving there, positions 2 and 3, and the user zooms to 4.

### The first attempt

`Cubit` supports methods that return futures directly, so the typed call
interface costs nothing:

```dart
// The first attempt: the calls run at once, and any of them can win.
class MapCubit extends Cubit<MapState> {
  final MapApi _map;

  MapCubit(this._map) : super(const MapState());

  Future<void> moveTo(Point<double> point) async {
    await _map.moveTo(point);
    emit(state.copyWith(center: point));
  }

  Future<void> setZoom(double value) async {
    await _map.setZoom(value);
    emit(state.copyWith(zoom: value));
  }
}
```

These methods do not serialize calls. With unequal native-call durations the
trace can come out like this: `[moveTo 1 start, moveTo 2 start, moveTo 3 start,
moveTo 3 end, moveTo 2 end, moveTo 1 end]`. The state can end at any of the
three positions: here it ends at `MapState(1, z4)`, the oldest request, because
that call returned last. Nothing in the code decides which one wins.

A future chain can serialize calls, with additional tracking to discard
obsolete requests. The application must also decide how closure waits for or
invalidates that chain; `Cubit` does not manage it automatically.

### Bloc with function events

An event can itself be a function. One sequential registration runs those
functions, while public methods provide the typed call interface. A method runs
when it is called, so `moveTo` cancels the token of the move before it right
there and hands a token of its own to the function it adds:

```dart
typedef MapCommand = Future<void> Function(Emitter<MapState>);

class CommandMapBloc extends Bloc<MapCommand, MapState> {
  final MapApi _map;
  CancelToken? _moving;

  CommandMapBloc(this._map) : super(const MapState()) {
    on<MapCommand>((command, emit) => command(emit), transformer: sequential());
  }

  void moveTo(Point<double> point) {
    _moving?.cancel();
    final token = _moving = CancelToken();
    add((emit) async {
      if (token.cancelled) return;
      await _map.moveTo(point, cancelToken: token);
      if (token.cancelled) return;
      emit(state.copyWith(center: point));
    });
  }

  void setZoom(double value) => add((emit) async {
    await _map.setZoom(value);
    emit(state.copyWith(zoom: value));
  });
}
```

The trace is `[moveTo 1 start, moveTo 1 stopped, moveTo 3 start, moveTo 3 end]`
and the state ends at `MapState(3, z4)`: the first move stops when the third is
called, the second finds its token cancelled before it starts, and the zoom
waits its turn in the queue. The check after the call keeps a move stopped
halfway from publishing its point.

An ordinary event class would be just as typed — `add(MoveTo(point))` checks
its argument like any other constructor. But then the command vocabulary lives
beside the controller instead of on it, and every command needs its class. The
closure removes both, and what it costs is the event's identity: an observer of
this bloc receives `(Emitter<MapState>) => Future<void>` for each of the four
commands, with no name and no arguments to record. The shown methods return
`void`, and returning a result requires an additional mechanism, as in
[Awaiting a particular request](#awaiting-a-particular-request).

`restartable()` in place of the token does not answer. One registration has one
transformer for every command, so a zoom restarts a move as well, and a restart
cancels the emitter of the handler, not the call to the map. On the same drag
the trace is the one of the first attempt, `[moveTo 1 start, moveTo 2 start,
moveTo 3 start, moveTo 3 end, moveTo 2 end, moveTo 1 end]`, and the state ends
at `MapState(0, z4)`: the map has come to rest at position 1, and the state
records none of the three moves.

### Solo

Each method returns a job and specifies its replacement policy:

```dart
enum MapKey { moveTo, setZoom }

final class MapController extends Solo<MapState> {
  final MapApi _map;

  MapController(this._map) : super(const MapState());

  Job<void> moveTo(Point<double> point) => enqueue<MapState, void>(
    key: MapKey.moveTo,
    policy: Policy.restart,
    (ctx) async {
      final token = CancelToken();
      await ctx.join(
        () => _map.moveTo(point, cancelToken: token),
        onCancel: token.cancel,
      );
      ctx.emit(ctx.state.copyWith(center: point));
    },
  );

  Job<void> setZoom(double value) => enqueue<MapState, void>(
    key: MapKey.setZoom,
    policy: Policy.restart,
    (ctx) async {
      final token = CancelToken();
      await ctx.join(
        () => _map.setZoom(value, cancelToken: token),
        onCancel: token.cancel,
      );
      ctx.emit(ctx.state.copyWith(zoom: value));
    },
  );
}

void onMapDrag(MapController map, Point<double> point) => map.moveTo(point);
```

The trace is
`[moveTo 1 start, moveTo 1 stopped, moveTo 3 start, moveTo 3 end]`: the first
request was already under way and stops before the latest one begins, and the
middle one does not start. Both the map and `MapState(3, z4)` reflect the
latest request. It is the trace of the bloc above, and what differs is around
it. Each call returns a job with an outcome of its own: the first two moves end
`Cancelled(replaced)`, each replaced by the next. Replacement is the
`Policy.restart` of the method rather than a field and two checks of a token.
The token is tied to the job by the `onCancel` of `ctx.join`, so `close()`
stops a move in flight as well, where the `close()` of the bloc above waits for
it to end. And an observer sees the key of each job, `MapKey.moveTo`, where the
observer of the bloc sees a function with no name. Callers may await
`job.value` or `job.done` to wait for the operation, or omit waiting. The
returned job itself is not a `Future`; what becomes of the failure of a job
nobody waits for is in
[Handled and unhandled failures](errors.md#handled-and-unhandled-failures) on
the errors page.

**What solo gives:** typed methods return a `Job` with an outcome of its own,
`Policy.restart` replaces a move with no token kept in a field, `close()` stops
the move in flight, and an observer sees the key of each job.

## Removing selected pending work

A BLE screen queues connect, a battery read, rename and disconnect. When the
screen closes, the pending read should be discarded, while the requested rename
must still complete before disconnect.

### The first attempt

One `sequential()` registration orders all device commands. Its pending events
cannot be enumerated or removed through the `Bloc` API, so the handler has to
check whether a read is still relevant. A leaving flag is the obvious thing to
check: the screen sets it when it goes and clears it when it comes back.

```dart
// The first attempt: a flag that a returning screen clears.
class FlagDeviceBloc extends Bloc<DeviceEvent, DeviceState> {
  final Ble _ble;
  var _leaving = false;

  FlagDeviceBloc(this._ble) : super(const DeviceState()) {
    on<DeviceEvent>((e, emit) async {
      switch (e) {
        case Connect():
          await _ble.connect();
          emit(state.copyWith(online: true));
        case ReadBattery():
          if (_leaving) return;
          emit(state.copyWith(battery: await _ble.battery()));
        case Rename(:final name):
          await _ble.rename(name);
        case Disconnect():
          await _ble.disconnect();
          emit(const DeviceState());
      }
    }, transformer: sequential());
  }

  @override
  void onEvent(DeviceEvent event) {
    super.onEvent(event);
    if (event is Disconnect) _leaving = true;
    if (event is Connect) _leaving = false;
  }
}
```

On the way out the flag works:
`[_leaving = true, connect, rename kitchen, disconnect]`. The trace carries the
writes to `_leaving` among the device calls, and the write stands ahead of all
of them. `onEvent` runs inside `add`, while the queue is drained once all four
commands are in it. The flag is already set when the handler reaches the first,
and the read is skipped.

What it cannot express is a screen that comes back before the old events drain.
The same four commands, and a `Connect` after them from the screen that opened:
`[_leaving = true, _leaving = false, connect, battery, rename kitchen,
disconnect, connect]`. Both writes land before the first device call, and the
second one clears the flag, so the read queued by the screen that left is valid
again. That reading was taken for a screen that is gone.

### Bloc

A flag says where the screen is now; what the queue needs to know is which
screen each event belongs to. This version records the screen generation on
each event:

```dart
class DeviceBloc extends Bloc<DeviceEvent, DeviceState> {
  final Ble _ble;
  final _stampOf = Expando<int>();
  int _screen = 0;

  DeviceBloc(this._ble) : super(const DeviceState()) {
    on<DeviceEvent>((e, emit) async {
      switch (e) {
        case Connect():
          await _ble.connect();
          emit(state.copyWith(online: true));
        case ReadBattery():
          if (_stampOf[e] != _screen) return;
          emit(state.copyWith(battery: await _ble.battery()));
        case Rename(:final name):
          await _ble.rename(name);
        case Disconnect():
          await _ble.disconnect();
          emit(const DeviceState());
      }
    }, transformer: sequential());
  }

  @override
  void onEvent(DeviceEvent event) {
    super.onEvent(event);
    if (event is Disconnect) _screen++;
    _stampOf[event] = _screen;
  }
}
```

The generation is bumped where the flag was set and just as early:
`[_screen = 1, connect, rename kitchen, disconnect]`. The difference is that
the queued events keep the stamp they were given, so a `Connect` after them
changes nothing for the read:
`[_screen = 1, connect, rename kitchen, disconnect, connect]`.

The generation records are application state associated with the queue. Events
still reach the handler, which must check each discardable command. The
`Expando` scheme also requires distinct event objects. If the screen that opens
asks for the battery through the same canonical `const ReadBattery()`, that
`add` overwrites the stamp of the queued read, and the stale read runs after
all: `[_screen = 1, connect, battery, rename kitchen, disconnect, connect,
battery]`. `add` provides no result indicating that a read was skipped.

### Solo

The controller can remove matching jobs directly from its queue:

```dart
enum DeviceKey { connect, readBattery, rename, disconnect }

final class DeviceController extends Solo<DeviceState> {
  final Ble _ble;

  DeviceController(this._ble) : super(const Offline());

  Job<void> connect() => enqueue<Offline, void>(
    key: DeviceKey.connect,
    cancellable: false,
    (ctx) async {
      await ctx.join(_ble.connect);
      ctx.emit(const Connected());
    },
  );

  Job<void> readBattery() =>
      enqueue<Connected, void>(key: DeviceKey.readBattery, (ctx) async {
        final battery = await ctx.join(_ble.battery);
        ctx.emit(ctx.state.copyWith(battery: battery));
      });

  Job<void> rename(String name) => enqueue<Connected, void>(
    key: DeviceKey.rename,
    cancellable: false,
    (ctx) => ctx.join(() => _ble.rename(name)),
  );

  Job<void> disconnect() {
    queue.removeWhere((job) => job.key == DeviceKey.readBattery);
    return enqueue<Connected, void>(
      key: DeviceKey.disconnect,
      cancellable: false,
      (ctx) async {
        await ctx.join(_ble.disconnect);
        ctx.emit(const Offline());
      },
    );
  }
}
```

The device calls are the same, but the removal happens when `disconnect` is
called. The removed read job completes with `Cancelled(manual)`; its caller can
observe that result. Rename stays queued, and disconnect runs after it.
`removeWhere` works on the queue alone: if the read has already started, it is
not removed, and the device receives
`[connect, battery, rename kitchen, disconnect]`.

The rename carries `cancellable: false`, and that is the other half of the
requirement. The removal in `disconnect` names the read, so the rename survives
it by not being named — which says nothing about code that later sweeps the
whole queue with `cancelAll()` or `queue.clear()`. A rename the user asked for
has to reach the device in that case too, so the guarantee belongs to the job
rather than to a line that removes somebody else. A sweep skips such a job
instead of removing it, and `force: true` is what takes it.

`connect` and `disconnect` carry `cancellable: false` too, for what happens
once they have started. `ctx.join` lets the device call finish even after a
cancellation, and a body cancelled in the meantime skips the `emit` after it. A
sweep arriving while `disconnect` runs would leave the device disconnected and
the state at `Connected`, and one arriving during `connect` the reverse. A
sweep turns a running `cancellable: false` job down, so the state follows the
device to `Offline` and `Connected`. The read is the one command left
cancellable: it changes nothing on the device, and dropping it costs only the
reading.

The controller is longer than the bloc above it, and the two do not compare
line for line. The events that version runs on are not in this document: a
sealed base and four classes, one of which a caller constructs for every
command. Here the methods are that vocabulary.

They also carry the state each command needs. The screen is closing,
`Disconnect` is already queued, and at that moment a refresh timer adds
`ReadBattery`. In the stamped version above, the new event takes the current
generation — the one `Disconnect` has just bumped — so the stamp check lets it
through. The queue reaches it after the disconnect, and the handler calls
`_ble.battery` on a device that is no longer connected. The device refuses;
bloc reports the error to `onError` and rethrows it, and since nothing awaits
that handler it lands in the zone as an unhandled
`Bad state: battery: not connected`.

Here `enqueue<Connected, void>` is checked when the job starts, so the same
read ends as `Cancelled(rules: is not Connected)` and the call is never made.
In bloc the same guard is written by hand: one more `if` in the `switch`, for
every command that needs it.

**What solo gives:** `queue.removeWhere` takes the pending read out at the call
to `disconnect`, `cancellable: false` makes a sweep skip the rename, and a read
queued behind the disconnect ends `Cancelled(rules: is not Connected)` and
never reaches the device.

## Awaiting a particular request

A checkout can be called by both a Pay button and a platform request. The
platform handler must return the result of its order. Concurrent requests for
the same order should share one payment; distinct orders should execute
sequentially.

The controller keeps one state. It names the order being charged and carries
the receipt of the payment that finished last, so two orders paid one after
another leave only the second receipt in it. A screen can navigate on `Paid`
through a `BlocListener` once it checks whose receipt arrived. A function
answering a platform request needs the result of its own request, delivered
whether or not another order followed it.

### The first attempt

`Bloc.add` returns `void`, and the
[awaiting-events discussion](https://github.com/felangel/bloc/issues/1556)
covers this use case: the result has to travel on the event itself, as a
completer the caller awaits. `droppable()` drops the events that arrive while
its handler is busy, and the repeated requests for an order arrive exactly
then, while its payment is running, so it is the transformer to reach for:
another request during a charge should not start a second one.

```dart
// The first attempt: dropped events leave their callers waiting.
class Pay extends CheckoutEvent {
  final Order order;
  final Completer<Receipt> result;

  Pay(this.order) : result = Completer<Receipt>();
}

class DroppableCheckoutBloc extends Bloc<CheckoutEvent, CheckoutState> {
  final Api _api;

  DroppableCheckoutBloc(this._api) : super(Idle()) {
    on<Pay>((e, emit) async {
      emit(Paying(e.order.id));
      final receipt = await _api.pay(e.order);
      e.result.complete(receipt);
      emit(Paid(receipt));
    }, transformer: droppable());
  }

  Future<Receipt> pay(Order order) {
    final event = Pay(order);
    add(event);
    return event.result.future;
  }
}
```

Three requests — order A twice, then order B — make one API call, and one
caller in three is answered:
`[Receipt(for A), never answered, never answered]`. The other two are still
waiting after everything else has finished, and would wait for as long as the
process lives — `droppable()` dropped their events, and a dropped event's
completer is completed by nobody.

Order B, the second of those two, shows the other half: it is a different
payment, and it was dropped as well. A transformer rules every event of its
registration, whatever order the event carries, and none of the four of
bloc_concurrency 0.3.0 tells one key from another, so `droppable()` drops what
arrives while a handler is running, not what duplicates it. An answer has to
meet both traps: tell the orders apart, and give a repeated request the
completer of the payment in flight rather than one that nobody completes.

### Bloc

The event carries its completer as above. What the sharing needs is a map of
the payments in flight. Through it, a caller of an order already running is
given the completer of that payment instead of a dropped event of its own:

```dart
class CheckoutBloc extends Bloc<CheckoutEvent, CheckoutState> {
  final Api _api;
  final _inFlight = <String, Completer<Receipt>>{};

  CheckoutBloc(this._api) : super(Idle()) {
    on<Pay>((e, emit) async {
      try {
        emit(Paying(e.order.id));
        final receipt = await _api.pay(e.order);
        e.result.complete(receipt);
        emit(Paid(receipt));
      } on Object catch (error, stackTrace) {
        if (!e.result.isCompleted) {
          e.result.completeError(error, stackTrace);
        }
        emit(PaymentFailed(e.order.id, error));
      } finally {
        _inFlight.remove(e.order.id);
      }
    }, transformer: sequential());
  }

  Future<Receipt> pay(Order order) {
    final running = _inFlight[order.id];
    if (running != null) return running.future;
    final event = Pay(order);
    _inFlight[order.id] = event.result;
    try {
      add(event);
    } on Object {
      _inFlight.remove(order.id);
      rethrow;
    }
    return event.result.future;
  }
}
```

`await bloc.pay(order)` now returns a receipt. Three calls for two orders make
two API calls, and both callers for one order receive its receipt. The state
left behind is `Paid(Receipt(for B))`: the payment that finished last, not a
record of both.

The completer must finish on every path. The `add` catch removes the map entry
when a closed `Bloc` refuses the event. `isCompleted` prevents double
completion if an `emit` throws after the receipt has been delivered. Completing
the receipt before publishing `Paid` prevents an observer error from replacing
an already obtained receipt, though the state then reads `PaymentFailed` for an
order that was charged. The transformer stays `sequential()`: the map is what
shares a payment, and what reaches the queue after it are distinct orders,
which should run in order rather than drop one another.

### Cubit

A `Cubit` method can return a receipt directly, but overlapping calls are not
deduplicated or serialized automatically. This version adds an in-flight map
and a future chain:

```dart
class CheckoutCubit extends Cubit<CheckoutState> {
  final Api _api;
  final _inFlight = <String, Future<Receipt>>{};
  Future<void> _tail = Future.value();

  CheckoutCubit(this._api) : super(Idle());

  Future<Receipt> pay(Order order) {
    final running = _inFlight[order.id];
    if (running != null) {
      return running;
    }
    final turn = Completer<void>();
    final before = _tail;
    _tail = turn.future;
    final result = before.then((_) => _pay(order)).whenComplete(turn.complete);
    _inFlight[order.id] = result;
    return result;
  }

  Future<Receipt> _pay(Order order) async {
    try {
      emit(Paying(order.id));
      final receipt = await _api.pay(order);
      emit(Paid(receipt));
      return receipt;
    } finally {
      _inFlight.remove(order.id);
    }
  }
}
```

It also makes two API calls for three requests covering two orders. Its closure
handling remains incomplete: `Cubit` does not wait for this custom chain. In
the case where closure happens during payment, the charge succeeds, but the
later `emit(Paid(...))` throws
`Bad state: Cannot emit new states after calling close`, so the caller receives
that error instead of the receipt. A production implementation must coordinate
closure with its payment chain and result delivery.

### Solo

Use the order identity as the key and return the job directly:

```dart
final class CheckoutController extends Solo<CheckoutState> {
  final Api _api;

  CheckoutController(this._api) : super(const Idle());

  Job<Receipt> pay(Order order) => enqueue<CheckoutState, Receipt>(
    key: ('pay', order.id),
    policy: Policy.droppable,
    cancellable: false,
    (ctx) async {
      ctx.emit(Paying(order.id));
      final receipt = await _api.pay(order);
      ctx.emit(Paid(receipt));
      return receipt;
    },
  );

  bool withdraw(Order order) =>
      queue.removeWhere((job) => job.key == ('pay', order.id), force: true) > 0;
}
```

The platform handler can inspect that job's outcome:

```dart
Future<Map<String, Object?>> handlePayRequest(
  CheckoutController checkout,
  Order order,
) async {
  switch (await checkout.pay(order).done) {
    case Done(:final value):
      return {'paid': true, 'receipt': value.id};
    case Cancelled(:final reason):
      return {'paid': false, 'cancelled': reason.name};
    case Failed(:final error):
      return {'paid': false, 'error': '$error'};
  }
}
```

The key is `('pay', order.id)`, the same for every request for one order, and
`Policy.droppable` returns the job already queued or running under it instead
of adding another. Both callers share its receipt, while another order creates
another job. The three requests again make two API calls.

The charge is a plain `await`. `ctx.abandonable`, `ctx.join` and
`ctx.uncancellable` are for a job that can be cancelled. They differ in what
each does with a cancellation arriving during a call: `abandonable` lets go of
the call, `join` stays with it until it answers, `uncancellable` holds the
cancellation back until the step ends. This job cannot be cancelled while it
runs. It sets no `keepWhile` and accepts the base `CheckoutState`, so no state
rule can reject it. That is the width that matters, because a state rule
cancels even a non-cancellable job: a narrower type would allow cancellation
after a charge was sent but before it was recorded. Every other cancellation is
rejectable, and `cancellable: false` rejects it: `Job.cancel` from a screen, a
closing controller.

The body publishes `Paid` before completing with the receipt, and `close()`
waits for that completion. API failures still produce `Failed`; a failure state
can be supplied with `enqueue(ifFailed: ...)`. No waiting method could retract
a charge anyway: this API provides no cancellation mechanism.

The flag also refuses manual cancellation while the payment is queued. A
payment the user may still withdraw before charging starts is taken out of the
queue by `withdraw`. `force: true` removes a queued job whatever its flag, and
the queue never touches a running job, so a charge already on its way stays and
`withdraw` returns `false`. `close()` and `queue.clear(force: true)` can still
discard a queued payment without charging, and a submission after close also
never starts. These cases, `withdraw` among them, explain the platform
handler's `Cancelled` branch.

Wrapping the whole body in `ctx.uncancellable` instead of the flag would not do
the same. A section holds a cancellation back rather than refusing it. A cancel
arriving during the charge lands when the section closes, after `Paid` is
published, and the job ends `Cancelled`, so the platform handler answers
`paid: false` for a payment that was made.

Sharing an in-memory job only deduplicates concurrent calls to this controller.
Payment retries across process restarts or network failures also require an
idempotent payment API; neither example provides that.

**What solo gives:** with a key per order and `Policy.droppable`, the callers
of one order share its job and receipt, and another order gets its own job.
`cancellable: false` turns down a cancel from a screen, and the platform
handler reads its own request's outcome.

## Reacting to an independent external state change

A controller builds a report from data already on the device. The session is
revoked while the build runs, because the user signed out on another device;
the build is local, so nothing stops it. The controller must reflect
`SignedOut` promptly and prevent the finished build from publishing its report
over it.

### The first attempt

`Bloc`'s direct `emit` is marked `@visibleForTesting` and documented for
internal use, so the listener adds a `SessionRevoked` event instead. One
registration for both events is what
[Ordering updates to shared state](#ordering-updates-to-shared-state) asks for,
and it is what a reader who has just learned that lesson writes:

```dart
// The first attempt: the revocation waits behind the build.
class FunnelReportBloc extends Bloc<ReportEvent, ReportState> {
  final Reports _reports;

  FunnelReportBloc(this._reports, Auth auth) : super(SignedIn()) {
    auth.onRevoked = (reason) => add(SessionRevoked(reason));
    on<ReportEvent>((e, emit) async {
      switch (e) {
        case SessionRevoked(:final reason):
          emit(SignedOut(reason));
        case BuildReport(:final range):
          if (state is! SignedIn) return;
          final report = await _reports.build(range);
          if (state is! SignedIn) return;
          emit(Ready(report));
      }
    }, transformer: sequential());
  }
}
```

The published states are
`[Ready(Report(30 days)), SignedOut(signed out elsewhere)]`. The session was
already revoked when the report was published: the revocation event waited its
turn behind the build it invalidates. The check after the await is the part
worth looking at. It cannot fire here at all — the one event that would change
the state is queued behind this very handler — so deleting it changes nothing
that this controller does. A screen watching it shows the report of a session
that is gone.

What [Ordering updates to shared state](#ordering-updates-to-shared-state)
requires and the promptness needed here pull in opposite directions, and one
registration cannot do both.

### Bloc

Give the revocation its own registration, so that it does not wait behind the
build:

```dart
class ReportBloc extends Bloc<ReportEvent, ReportState> {
  final Reports _reports;
  final Auth _auth;

  ReportBloc(this._reports, this._auth) : super(SignedIn()) {
    _auth.onRevoked = (reason) => add(SessionRevoked(reason));
    on<SessionRevoked>((e, emit) => emit(SignedOut(e.reason)));
    on<BuildReport>((e, emit) async {
      if (state is! SignedIn) return;
      final report = await _reports.build(e.range);
      if (state is! SignedIn) return;
      emit(Ready(report));
    }, transformer: sequential());
  }

  @override
  Future<void> close() {
    _auth.onRevoked = null;
    return super.close();
  }
}
```

The state goes straight to `SignedOut(signed out elsewhere)`, and the report is
not published. The same check now fires: the revocation no longer waits behind
the build, and it does not cancel the build's handler or emitter either. That
check is what the second registration buys, not something it replaces.

`Cubit` can reflect the notification directly from a subclass method, but its
asynchronous operations still need equivalent validity checks.

### Solo

`externalSetState` is a protected method for reflecting an independent source's
already completed state change. The listener belongs inside the controller
subclass:

```dart
final class ReportController extends Solo<ReportState> with SoloStream {
  final Reports _reports;
  final Auth _auth;

  ReportController(this._reports, this._auth) : super(const SignedIn()) {
    _auth.onRevoked = (reason) => externalSetState(SignedOut(reason));
  }

  Job<void> build(Range range) =>
      enqueue<SignedIn, void>(key: 'report', (ctx) async {
        final report = await ctx.join(() => _reports.build(range));
        ctx.emit(Ready(report));
      });

  @override
  void onClose() {
    _auth.onRevoked = null;
  }
}
```

Published by an ordinary job, `SignedOut` would queue behind the build and wait
for the very work it makes worthless. `externalSetState` updates state
immediately and checks running bodies against their rules. Here,
`enqueue<SignedIn, void>` permits the build only while state is `SignedIn`, so
the revocation cancels it with `Cancelled(rules: is not SignedIn)`.
`with SoloStream` adds the `stream` of states the outcome is read from here;
`externalSetState` does not need it.

`externalSetState` is for a fact that has already happened: the session is
gone, and no job waiting in line can change that. A request to do something —
refresh this, fetch that, try again — is ordinary work and belongs in the
queue.

Both implementations stop the auth listener, at different moments. `ReportBloc`
clears it in `close()`, before the bloc closes: a revocation added to a closed
bloc would throw. `ReportController` clears it in `onClose`, which comes once
every job is over, while `isFinished` is still false: a `SoloCloseMode.drain`
still hears the revocation while its queue runs, and after the end nothing
reaches `externalSetState`. Left in place, the listener would keep the closed
controller reachable from `auth`, and a revocation would throw from
`externalSetState`.

On the success path, the job may finish by emitting `Ready`, even though that
state is outside `SignedIn`. Its own `emit` is excluded from the rule check; a
later state checkpoint would cancel it. This allows a final transition while
requiring the working type to cover continued work.

The build already in progress still finishes in both examples. `join` waits for
it before allowing another root job to start. Work that can be stopped can
additionally be reached through the `onCancel` of `ctx.join`, as in
[Restarting one operation within a shared queue](#restarting-one-operation-within-a-shared-queue).
Final `ifFailed` and `ifCancelled` state handlers, if supplied, are disabled by
an incompatible external update, so they do not overwrite `SignedOut` during
cleanup.

**What solo gives:** `externalSetState` publishes `SignedOut` at once instead
of queueing it behind the build, and the rule of `enqueue<SignedIn, void>`
cancels the build with `Cancelled(rules: is not SignedIn)`.

## Finishing an in-flight write before restarting

A firmware upload writes BLE chunks sequentially. A replacement upload must
stop the old loop and wait for its current write before sending any new chunk.
This example's BLE API cannot abort an accepted write.

### The first attempt

`restartable()` is the policy the requirement names: a new upload replaces the
one running. The loop is written as though the replacement stopped it:

```dart
// The first attempt: the replaced loop goes on writing.
class UnguardedFirmwareBloc extends Bloc<FirmwareEvent, FirmwareState> {
  final Ble _ble;

  UnguardedFirmwareBloc(this._ble) : super(Idle()) {
    on<Flash>((e, emit) async {
      var written = 0;
      for (final chunk in e.chunks) {
        await _ble.write(chunk);
        emit(Flashing(++written, e.chunks.length));
      }
    }, transformer: restartable());
  }
}
```

The first upload carries chunks `0` to `5`; a second one, chunks `100` to
`105`, replaces it while chunk `1` is being written. The device receives
`[0, 1, 100, 2, 101, 3, 102, 4, 103, 5, 104, 105]`: both loops went on writing,
and the two uploads interleave on the wire. `restartable()` cancels the
replaced handler's emitter, and a cancelled emitter ignores writes — but the
Dart body awaiting `_ble.write` is not interrupted by that. The
[restartable-handler discussion](https://github.com/felangel/bloc/issues/3349)
describes why cancellation does not interrupt awaited futures.

### The second attempt

Since the body is not interrupted, it has to notice: `emit.isDone` is true once
the emitter has been cancelled.

```dart
// The second attempt: two writers still share the wire.
class FirmwareBloc extends Bloc<FirmwareEvent, FirmwareState> {
  final Ble _ble;

  FirmwareBloc(this._ble) : super(Idle()) {
    on<Flash>((e, emit) async {
      var written = 0;
      for (final chunk in e.chunks) {
        await _ble.write(chunk);
        if (emit.isDone) return;
        emit(Flashing(++written, e.chunks.length));
      }
    }, transformer: restartable());
  }
}
```

The old loop now stops: the same restart writes `[0, 1, 100, 101, …]`. The
device still sees two writers, though. The replacement handler starts while the
old write is pending, and the trace is `[write 0 start, write 0 end,
write 1 start, write 100 start, write 1 end, write 100 end, …]` — the check
governs what is published, not what the wire is doing.

### Bloc

A shared lock serializes the device calls:

```dart
class Lock {
  Future<void> _tail = Future.value();

  Future<T> protect<T>(Future<T> Function() action) {
    final turn = Completer<void>();
    final before = _tail;
    _tail = turn.future;
    return before.then((_) => action()).whenComplete(turn.complete);
  }
}

class LockedFirmwareBloc extends Bloc<FirmwareEvent, FirmwareState> {
  final Ble _ble;
  final _wire = Lock();

  LockedFirmwareBloc(this._ble) : super(Idle()) {
    on<Flash>((e, emit) async {
      var written = 0;
      for (final chunk in e.chunks) {
        await _wire.protect(() async {
          if (emit.isDone) return;
          await _ble.write(chunk);
        });
        if (emit.isDone) return;
        emit(Flashing(++written, e.chunks.length));
      }
    }, transformer: restartable());
  }
}
```

The trace now orders each write's completion before the next start:
`[write 0 start, write 0 end, write 1 start, write 1 end, write 100 start,
write 100 end, …]`.

Check `emit.isDone` inside the lock as well as after the write. An event may be
replaced while waiting for the lock; checking only before entry would let its
obsolete write start later. The lock orders device access, while the emitter
check stops obsolete handlers. Every operation using that device must follow
the same locking rule.

A separate event that publishes `Broken` does not change this emitter's
`isDone`. In that scenario, additional state checks are still needed to stop
flashing and preserve `Broken`, as in
[Reacting to an independent external state change](#reacting-to-an-independent-external-state-change).

### Solo

The job occupies the controller's queue until its body and cleanup finish:

```dart
final class FirmwareController extends Solo<FirmwareState> {
  final Ble _ble;

  FirmwareController(this._ble) : super(const Idle());

  Job<void> flash(List<Chunk> chunks) => enqueue<NotBroken, void>(
    key: 'flash',
    policy: Policy.restart,
    (ctx) async {
      var written = 0;
      for (final chunk in chunks) {
        await ctx.join(() => _ble.write(chunk));
        ctx.emit(Flashing(++written, chunks.length));
      }
    },
  );
}
```

`Policy.restart` requests cancellation and enqueues the replacement. `join`
waits for the current write and throws `Cancelled` once it returns, before the
next iteration; the replaced upload ends at `Cancelled(replaced)`. The
replacement starts after that job completes. The device gets the chunks in the
order of the locked bloc, `[0, 1, 100, 101, …]`, and no write starts before the
one ahead of it has ended.

An external `Broken` state also cancels this job because it no longer matches
`NotBroken`. When the state turns `Broken` during the third write, the upload
stops after `[0, 1, 2]` with `Cancelled(rules: is not NotBroken)`. The one
checkpoint in `join` covers both replacement and state invalidation.

If the upload starts child jobs through `ctx.run`, the parent also waits for
those children and their cleanup. Work intentionally allowed to outlive the job
can use `ctx.unattended`, whose errors are reported through the job's hooks; it
does not keep the queue occupied.

**What solo gives:** `ctx.join` around each write is the one checkpoint: a
replaced upload ends `Cancelled(replaced)` after its current write, no two
writes overlap, and a `Broken` state stops the upload the same way.

## Releasing a resource returned after cancellation

An audio editor opens a native PCM buffer to draw a waveform. The user selects
a different clip while decoding is pending. The old waveform should be
discarded, but its buffer must still be released. These decoder calls may
overlap safely because their buffers are independent. A decoder requiring
serialized access needs the waiting behavior of
[Finishing an in-flight write before restarting](#finishing-an-in-flight-write-before-restarting)
instead.

### The first attempt

Checking `emit.isDone` before using the result prevents a stale waveform
update, and after
[Finishing an in-flight write before restarting](#finishing-an-in-flight-write-before-restarting)
that check is the reflex:

```dart
// The first attempt: the stale buffer is never released.
class PreviewBloc extends Bloc<OpenPreview, PreviewState> {
  final Decoder _decoder;

  PreviewBloc(this._decoder) : super(const NoPreview()) {
    on<OpenPreview>((e, emit) async {
      final buffer = await _decoder.open(e.clip);
      if (emit.isDone) return;
      emit(Preview(buffer.waveform()));
      await buffer.release();
    }, transformer: restartable());
  }
}
```

The user opens clip 1 and then clip 2 while the first is still decoding, and
the decoder answers the second request first. The state ends at `Preview(2)`,
which is correct, and the stale buffer is released zero times: the early return
leaves it to the garbage collector, which does not know how to release a native
buffer. Nothing about the state says so.

### Bloc

Move the check inside a `try`/`finally` that owns the acquired buffer:

```dart
class GuardedPreviewBloc extends Bloc<OpenPreview, PreviewState> {
  final Decoder _decoder;

  GuardedPreviewBloc(this._decoder) : super(const NoPreview()) {
    on<OpenPreview>((e, emit) async {
      final buffer = await _decoder.open(e.clip);
      try {
        if (emit.isDone) return;
        emit(Preview(buffer.waveform()));
      } finally {
        await buffer.release();
      }
    }, transformer: restartable());
  }
}
```

Both versions finish at `Preview(2)`. The first attempt releases one buffer of
the two — the current one; the guarded version releases both, once each. The
`finally` runs on the cancelled path too, which is the only reason the stale
buffer is released at all.

The handler continues waiting after emitter cancellation and releases the
buffer when it arrives. This is a working resource-management pattern; every
exit after acquisition must remain inside the `try` block. Additional resources
or ownership transfers need corresponding cleanup decisions. `Cubit` can use
the same pattern with an application-defined stale-request check, since it has
no handler emitter or `emit.isDone`.

### Solo

Register disposal on the call that acquires the buffer:

```dart
final class PreviewController extends Solo<PreviewState> {
  final Decoder _decoder;

  PreviewController(this._decoder) : super(const NoPreview());

  Job<void> open(Clip clip) => enqueue<PreviewState, void>(
    key: 'preview',
    policy: Policy.restart,
    (ctx) async {
      final buffer = await ctx.abandonable(
        () => _decoder.open(clip),
        dispose: (buffer) => buffer.release(),
      );
      ctx.emit(Preview(buffer.waveform()));
    },
  );
}
```

`ctx.abandonable` can end the cancelled job before the decoder finishes. A late
buffer is still passed to `dispose`; one returned while the job is active is
released during its cleanup. The replacement job may therefore start without
waiting for the obsolete decode, while each buffer is released.

Use `dispose` here because the buffer is temporary, including on success.
`discard` is for a resource handed to the caller as the successful result; it
would not release this temporary buffer after a successful waveform update.

The guarded bloc and this controller both go through
`[open 1, open 2, ready 2, sample 2, release 2, ready 1, release 1]` and end at
`Preview(2)`.

Late disposal can happen after the controller closes. In solo, `close()`
finishes before the obsolete buffer arrives; it is released when decoding
finally returns it. Use `join` when both the operation and its resource release
must finish before the queue or controller proceeds.

**What solo gives:** `dispose` on `ctx.abandonable` releases every buffer, the
late one included, while the replacement starts without waiting for the
obsolete decode.
