## Unreleased

### Documentation

- The README asks for `solo_lints: ^0.5.0`, which carries the rules of
  `async_job_lints` 0.3.0 and sees more waits for the own queue.

## 2.1.1

This package re-exports `solo`, so the changes of `solo` 2.2.2 and of the core
under it are this package's too: see
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md).

### Changed

- Requires `solo` 2.2.2 (`^2.2.2`).

### Documentation

- The README says at the start of Outcomes that a job is not a `Future`:
  `await controller.load()` compiles and waits for nothing, and removing the
  `await`, as `await_only_futures` suggests, keeps the bug. It also says that a
  call `ctx.abandonable` walked away from runs on and its failure rides on no
  outcome, so `load` names `ApiException` in `isExpectedError` for that too.
  The example names the failure of its service in `isExpectedError` the same
  way.
- [A device app](doc/device-app.md) catches a list of cameras the platform
  fails to give at the call and shows `Broken` with Retry, lets go of a camera
  opened after a `close()` with `onDiscard`, and follows no camera errors once
  the bloc is closed.

## 2.1.0

This package re-exports `solo`, so the changes of `solo` 2.2.0 and of the core
under it are this package's too: see
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md).

### Added

- Requires `solo` 2.2 (`^2.2.0`), and re-exports what it adds.

### Documentation

- The README shows a client that can stop its request waited for with
  `ctx.join`, whose `onCancel` cancels its token, next to `abandonable`, which
  leaves the request running.

## 2.0.2

### Documentation

- The README asks for `solo_lints: ^0.4.0`, whose rules see the pools of
  `SoloLanes`: `lane_outside_constructor` reports `pool(...)` outside the
  constructor body, and `await_own_queue` reports a body queued in a pool that
  waits for a job of the same pool.

## 2.0.1

### Documentation

- The README asks for `solo_lints: ^0.3.0`, which brings the warning
  `lane_outside_constructor` and the lint `stale_emit` for the lanes of
  `SoloLanes`.

## 2.0.0

This package re-exports `solo`, and this release comes with `solo` 2.0.0:
`SoloLanes`, a controller with several queues over one state, and the base
`SoloController` arrive with the same import. See
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md)
for what they bring and what breaks there.

### Breaking changes

- **The field `solo` of `SoloBuilder`, `SoloSelector` and `SoloListener`, and
  the controller `SoloSelection.from` takes, are a `SoloController<S>` instead
  of a `Solo<S>`.** A `Solo` goes there as before, and so does a `SoloLanes`;
  what breaks is code that reads `builder.solo` into a variable of type
  `Solo<S>`.
- **`SoloListenable` is a mixin on `SoloController`, no longer a subtype of
  `Solo`.** It mixes into a `SoloLanes` as well, and a value of type
  `SoloListenable` does not go where a `Solo` is expected.

### Documentation

- The README says that the root jobs of a `Solo` run one at a time, and so do
  those of each lane of a `SoloLanes`, and lists both with `SoloController`
  among what arrives with the import.
- `pubspec.yaml` and the dartdoc of the library say the same in place of
  exclusive ownership.
- `doc/mixins.md` adds "A base for both kinds": the shared base as a mixin on
  `SoloController`, for a `Solo` and a `SoloLanes` alike, and the order of
  `with` that decides whether its report of a listener's failure runs.
- A new guide, [A device app](doc/device-app.md): a camera app on the `camera`
  plugin, with its code in the repository, a section for each situation of the
  phone, tests, and the same screen on bloc.

## 1.1.0

### Added

- `SoloListener`, a widget that runs a reaction, a job of the core, on every
  change of a controller that `listenWhen` lets through, with the state of that
  change, and `SoloListenerMode`, what a change does while an earlier reaction
  runs: `concurrent`, `sequential`, `droppable`, `keepLatest` or `restart`.
  Leaving the tree, or a new controller, cancels the reactions, and a failure
  goes to `FlutterError`. The README takes it apart in "Reacting to a change"
  and "A reaction the next change replaces".
- `solo` 1.1.0 is required, for `Solo.addChangeListener`.

### Documentation

- The README asks for `solo_lints: ^0.2.0`, which brings the warnings
  `discarded_outcome` and `outcome_after_await` on the outcome of a job.
- `pubspec.yaml` names the documentation site, and pub.dev links to it.

## 1.0.0

This package re-exports `solo` and, through it, `async_job`, so their changes
are its own: see
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md)
and
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Breaking changes

- **`ctx.wait` of `async_job`, deprecated in favour of `ctx.abandonable` in
  0.3.0, is removed.**
- **`Policy.replace` of `solo` is renamed `Policy.keepLatest`.**
- **`HandlerCancelReason` of `async_job` is renamed `BodyCancelReason`, and its
  `name` is `body` instead of `handler`.**
- **`SoloContext.each` of `solo` returns `SoloJob<void>`, as
  `SoloContext.child` does.**

### Documentation

- The README says what each kind of change comes in from 1.0.0 on: a fix in a
  patch release, an addition in a minor one, a break in a major one.
- The README names the analyzer plugin `solo_lints` in `Install`, and says to
  run `dart analyze` for it: from Flutter 3.44 on, `flutter analyze` shows none
  of its diagnostics.
- The README says that a new value of an enum or a new subclass of a sealed
  class comes in a major release, and that on `close()` a running job made with
  `cancellable: false` runs to its end while a queued one is dropped.
- The mixins page says that an `await for` over the `stream` holds `close()`
  with `SoloStream`, with `SoloListenable` or without it.

## 0.6.0

### Breaking changes

- **Flutter 3.38.1 with Dart 3.10.0 is the lowest SDK the package supports, up
  from Flutter 3.27.0 with Dart 3.6.0.**

### Documentation

- The README names the errors `load` expects, and the button no longer calls
  `ignoreFailure()`.

## 0.5.0

This package re-exports `solo` and, through it, `async_job`, so their changes
are its own: see
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md)
and
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

## 0.4.0

This package re-exports `solo` and, through it, `async_job`, so their changes
are its own: see
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md)
and
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

## 0.3.0

This package re-exports `solo` and, through it, `async_job`, so their changes
are its own: see
[the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md)
and
[the `async_job` changelog](https://github.com/vi-k/solo/blob/main/packages/async_job/CHANGELOG.md).

### Breaking changes

- **`Solo.onError` is a notice in `solo`, and the new `Solo.onUnanswered`
  answers for an error nobody else has: one no outcome carries, and a `Failed`
  nobody observes.** Setting `Solo.observer`, or overriding `onError` without
  calling `super`, no longer keeps such an error out of the zone: see the same
  entry of
  [the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md).
- **`Job.ignore()` is renamed to `Job.ignoreFailure()`** in `async_job`.
- **In `solo`, `Solo.run` is renamed to `enqueue`, and `Solo.add` to
  `enqueueJob`.** See the same entry of
  [the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md).
- **The state handlers of `enqueue` and `job` are renamed in `solo`: `onError`
  to `ifFailed`, `onCancel` to `ifCancelled`.**
- **`ctx.run` and `ctx.runAll` take a `ChildJob`** in `async_job`, and `solo`'s
  `SoloJob` is one: a helper that returns `job(...)` for `ctx.run` is declared
  `SoloJob<T>`, not `Job<T>`.
- **`SoloListenable` is a mixin on `Solo`,** the way `solo`'s `SoloStream` is:
  `extends SoloListenable<S>` becomes `extends Solo<S> with SoloListenable`.
  See
  [The controller as a `ValueListenable`](README.md#the-controller-as-a-valuelistenable).
- **`SoloListenable` no longer carries a stream.** A controller whose `stream`
  somebody reads mixes in both, `with SoloStream, SoloListenable`. See
  [A controller with both deliveries](doc/mixins.md#a-controller-with-both-deliveries).
- **In `solo`, the controller's synchronous read is `currentState`, not
  `state`.**
- **`ValueListenable` is no longer re-exported.** A file that names the type
  imports `package:flutter/foundation.dart`.
- **`close` takes `solo`'s new `SoloCloseMode`.**
- **`publish` is no longer a public member of a controller with
  `SoloListenable`.**
- **The listeners are dropped when the engine finishes closing, right after the
  observer's `onClose` and the controller's own.** Write the last state
  synchronously, in the controller's `onClose`.

### Deprecated

- `ctx.wait` in `async_job` is deprecated in favour of `ctx.abandonable` and
  goes away in the next release.

### Changes you will see on upgrade

- A listener that throws is reported through `FlutterError.reportError`, the
  way `ChangeNotifier` reports one, and no longer throws out of the `emit` or
  the `externalSetState` that made the change: the job whose `emit` it was ends
  `Done` where it used to end `Failed`.
- Errors that `0.2.0` kept to the hooks reach `Solo.unansweredHandler` or the
  zone: see the same heading of
  [the `solo` changelog](https://github.com/vi-k/solo/blob/main/packages/solo/CHANGELOG.md).

### Added

- `SoloBuilder`: what `ValueListenableBuilder` is, for a controller that is not
  a `ValueListenable`. See [Usage](README.md#usage).
- `SoloSelection<S, T>`: a `ValueListenable` of one value picked out of
  another, notifying only when that value changes. For a controller that is not
  a `ValueListenable`, `SoloSelection.from` makes one. See
  [Selecting one value](README.md#selecting-one-value).
- `SoloSelector`, the widget that picks for you: a controller, a `selector` and
  a `builder`.
- `select` and `listen` as methods, with `SoloSubscription` and
  `SoloSubscriptions`, in an import of their own,
  `package:flutter_solo/listenable.dart`. See
  [Listening without keeping the callback](README.md#listening-without-keeping-the-callback)
  and [Methods from a second import](README.md#methods-from-a-second-import).

### Fixed

- A listener that throws no longer cuts off the listeners behind it, and no
  longer lets a job go on running against a state its `keepWhile` forbids.
- A listener added after the controller had finished closing is ignored: it is
  neither registered nor kept, and nothing is thrown. It used to be kept in
  memory for good.
- One pass of notifying is linear in the number of listeners; it was quadratic.

### Documentation

- The README's examples compile, and the page gained the sections on the
  controller as a `ValueListenable`, on selections and on `listen`.
- The package has guides of its own, [Mixins](doc/mixins.md) and
  [Testing](doc/testing.md).
- The example no longer sticks on a failed load.

## 0.2.0

The first published release. 0.1.0 never left the tree.

- `SoloListenable<S>`: a `Solo<S>` that is also a `ValueListenable<S>`, for
  `ValueListenableBuilder`, `ListenableBuilder`, `AnimatedBuilder` and
  `Listenable.merge`. Listeners are called synchronously, in subscription
  order, on every state change; the `stream` of `Solo` still works and arrives
  a microtask later.
- Read-only on purpose: `value` and `state` are the same object, and there is
  no setter — the state belongs to the jobs.
- `close()` cancels what is running, drops every listener and stops notifying
  for good; nothing else closes the controller for you.
- Re-exports `package:solo/solo.dart`, which re-exports
  `package:async_job/async_job.dart`, so `flutter_solo` is the only dependency
  an app adds and the only import it writes.
- Floor: `solo: ^0.2.0`, whose job kernel is `async_job: ^0.2.0` with
  synchronous `job.whenCancelled(callback)` registration.

## 0.1.0

Never published.
