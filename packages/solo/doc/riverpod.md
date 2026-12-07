# solo under riverpod

An app built on riverpod keeps riverpod: the graph of providers, the cache, the
`AsyncValue` a screen switches on. This page is about what goes under a
provider when the work there has an order to keep and a resource to close. A
`solo` controller lives in a provider: the provider makes it, the screen reads
its state through it, and the provider's disposal closes it. The code runs
against riverpod 3.5 in pure Dart: `flutter_riverpod` hands out the same `Ref`.

Where riverpod leaves the work to the app, this page and its neighbours take it
apart:

| The trap in riverpod | What answers it | Where |
| --- | --- | --- |
| A `Ref` used after an `await` in a method of a notifier, a field checked against the current call | The next call cancels the job kept in a field, and a check of that field before the write keeps a cancelled job off the state | [A notifier that starts again](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/riverpod-and-bloc.md#a-notifier-that-starts-again) |
| A provider disposed while its work runs | `ref.onDispose(job.cancel)` | [A provider that is gone](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/riverpod-and-bloc.md#a-provider-that-is-gone) |
| A debounce made of a flag and a throw after the disposal | `ctx.pause` in a job under the provider; in `solo`, `accumulate` with `debounce` | [A pause of the job](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/time.md#a-pause-of-the-job), [A search that fires on every keystroke](accumulation.md#a-search-that-fires-on-every-keystroke) |
| The state of a controller on the screen | `ref.notifyListeners` and `select` | [A controller under a provider](#a-controller-under-a-provider) |
| A resource taken before its cleanup is registered | `discard` where it is taken, `onClose` for what the controller keeps | [A controller under a provider](#a-controller-under-a-provider) |

The debounce of riverpod's [guide](https://riverpod.dev/docs/how_to/cancel)
throws `Exception('Cancelled')` after the disposal. An app that wants to tell
that cancellation from a failure by its type throws a class of its own;
`async_job` gives every piece of code that type already: `Cancelled`.

The page shows the bridge and what it costs. How a controller answers the
scenarios a state layer meets, next to bloc, is on
[solo and bloc, side by side](vs-bloc.md). The states and traces under the
fragments are what the code prints when it runs.

## A controller under a provider

The controller is a camera. `open()` publishes `Opening`, opens the device and
publishes `Ready` with it:

```dart
sealed class CameraState {
  const CameraState();
}

final class Closed extends CameraState {
  const Closed();
}

final class Opening extends CameraState {
  const Opening();
}

final class Ready extends CameraState {
  const Ready(this.device);

  final Device device;
}
```

```dart
final class Camera extends Solo<CameraState> {
  Camera() : super(const Closed());

  Job<void> open() => enqueue<CameraState, void>(
    key: #camera,
    policy: Policy.restart,
    canStart: (state) => state is! Ready,
    ifCancelled: (state, cancelled) => const Closed(),
    (ctx) async {
      ctx.emit(const Opening());
      final device = await ctx.join(
        Device.open,
        discard: (device) => device.close(),
      );
      ctx.emit(Ready(device));
    },
  );

  @override
  void onClose() {
    if (currentState case Ready(:final device)) {
      unawaited(device.close());
    }
  }
}
```

`Device` stands for the platform's camera: opening it takes 50 ms, and
`close()` releases it. `ctx.join` waits for the opening even when the job is
cancelled meanwhile, and its `discard` closes a device that arrives for a job
that did not end `Done`. `ifCancelled` puts the camera back to `Closed` when
the job is cancelled — by the next `open()`, under `Policy.restart`, or by the
controller's `close()`. `canStart` drops an `open()` on a camera already
`Ready`: its job would emit `Opening` over the device that `Ready` holds, and
nothing would close that one. A device in `Ready` is the controller's, not a
job's, and `close()` does not close it: `onClose` does, once every job of the
controller is over. A controller whose closing is a job of its own, one that
waits for the hardware, is in
[Disposing of the camera](camera.md#disposing-of-the-camera). The traces show
the device by its number: `Ready(1)` holds the first one opened.

The provider makes the controller and closes it on disposal. The screen needs
the state as well, and the controller calls its listeners on every change.
`ref.notifyListeners` is what riverpod gives a provider whose object changes in
place, so the controller's listener is that call.

### The first attempt

```dart
// The first attempt: the controller calls a Ref already disposed.
final camera = Provider.autoDispose<Camera>((ref) {
  final controller = Camera()..addListener(ref.notifyListeners);
  ref.onDispose(() => unawaited(controller.close()));
  return controller;
});
```

The screen opens the camera and leaves 10 ms later, while the device is still
opening. `outcome` is that of the job `open()` returned, `states` are what the
screen saw, and `device` is what happened to the device:

```text
screen left at 10 ms
outcome: Cancelled(closed)
states: Closed, Opening
device: open 1 start, open 1 done, close 1
zone: Cannot use the Ref of Provider<Camera> after it has been disposed.
```

The screen was the provider's last listener, so riverpod disposes the provider,
and `onDispose` closes the controller. `close()` cancels the opening, and its
`ifCancelled` publishes `Closed`. The controller's listener is still
`ref.notifyListeners` of a `Ref` disposed a moment ago; the call throws, and
the controller hands a listener's error to the zone.

### Removing the listener

```dart
final camera = Provider.autoDispose<Camera>((ref) {
  final controller = Camera()..addListener(ref.notifyListeners);
  ref.onDispose(() {
    controller.removeListener(ref.notifyListeners);
    unawaited(controller.close());
  });
  return controller;
});

// The screen: ref.watch(camera.select((camera) => camera.currentState))
```

The same screen leaves 10 ms in, and then, with a fresh provider, 80 ms in:

```text
screen left at 10 ms
outcome: Cancelled(closed)
states: Closed, Opening
device: open 1 start, open 1 done, close 1
zone: nothing
screen left at 80 ms
outcome: Done(null)
states: Closed, Opening, Ready(1)
device: open 1 start, open 1 done, close 1
```

The listener goes before the controller closes, and the `Closed` of the
cancellation reaches no one: the screen is gone with the provider.
`removeListener` compares with `==`, and two tear-offs of `ref.notifyListeners`
are equal, so naming the method twice removes what the first line added.
Leaving 80 ms in, after the opening, the job has ended `Done`, and `close()`
has nothing to cancel: `onClose` closes the device that `Ready` holds.

The screen reads the state with `select`: the provider itself changes nothing
but notifies, and `select` hands the screen each new `currentState`. A
`StreamProvider` over the stream of `SoloStream` would not do: the stream
carries changes, not the state the camera is in when the screen subscribes. In
Flutter the screen can also take the controller with
`ref.watch(camera.select((camera) => camera))` and build from it with
`SoloBuilder` of [`flutter_solo`](https://pub.dev/packages/flutter_solo). The
`select` matters: the bridge notifies the listeners of `camera` on every change
of state, and a widget with `ref.watch(camera)` would rebuild with each of
them.

## What you take on

The controller adds a layer. The provider holds the controller, the controller
holds the state, and the state is a type of the controller, not an
`AsyncValue`. The bridge of the first section is code of the app, one per
controller, and the `removeListener` in its `onDispose` is not optional.

The provider decides how long the controller lives. A `ref.read` of an
`autoDispose` provider with no listener makes a controller and does not keep
it: riverpod disposes of the provider at the end of the event loop's next turn,
unless a listener has come by then. The opening of the camera takes longer, and
the job it was asked for ends `Cancelled`:

```text
read without a listener
outcome: Cancelled(closed)
device: open 1 start, open 1 done, close 1
```

A rebuild of the provider closes the controller and cancels its jobs:
`ref.invalidate`, or a change in a provider the bridge reads with `ref.watch`.
Here the screen stays while the camera is open, and the provider is
invalidated; the screen gets a new controller, in `Closed`:

```text
camera invalidated
states: Closed, Opening, Ready(1), Closed
device: open 1 start, open 1 done, close 1
the first controller finished: true
```

riverpod does not retry a failed job of the controller: its retry is for a
provider that fails to build, and the provider of a controller does not fail. A
retry is written in the body of the job, as
[Retrying a failed call](errors.md#retrying-a-failed-call) shows.

`solo` is one more dependency with a model of its own: a queue, keys, policies,
state rules.

`solo` is not needed for one operation under a provider: that is a job of
`async_job`, as
[With riverpod and bloc](https://github.com/vi-k/solo/blob/main/packages/async_job/doc/riverpod-and-bloc.md)
shows. Nor for a request riverpod keeps per argument with a provider family:
riverpod alone does that.
