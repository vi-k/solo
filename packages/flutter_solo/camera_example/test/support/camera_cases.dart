/// The expectations of the camera screen, for both controllers that run it.
///
/// `CameraSession` of the app runs them in `camera_session_test.dart` and
/// `camera_screen_test.dart`; `CameraBloc`, the app's controller on bloc,
/// runs the same ones in `bloc_camera_test.dart`. A case drives the
/// controller through [CameraDriver], or the whole app through its
/// buttons, and looks at the platform, the state and the screen; what a
/// controller returns from a command is its own, and its own test file
/// checks it.
library;

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_solo_camera_example/camera_app.dart';
import 'package:flutter_solo_camera_example/camera_bloc.dart';
import 'package:flutter_solo_camera_example/camera_screen.dart';
import 'package:flutter_solo_camera_example/camera_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_camera_platform.dart';

/// A controller of the camera screen as the cases drive it: the commands of
/// `CameraSession`, each sent without waiting for it, and the state.
abstract interface class CameraDriver {
  /// The state the screen shows.
  CameraState get currentState;

  /// The part of the screen that shows the controller and listens to the
  /// lifecycle of the app.
  Widget get view;

  void open();
  void takePicture();
  void cycleFlash();
  void toggleTorch();
  void switchCamera();
  void startRecording();
  void stopRecording();

  /// Lets the camera go and closes the controller, as the camera screen
  /// does when it leaves; the future ends once the platform has let the
  /// camera go.
  Future<void> release();

  /// Closes the controller without a release before it, as the camera
  /// screen does once a release has failed.
  Future<void> close();

  /// What [release] ends with when a [close] comes during it: a matcher of
  /// the error it throws, or of `null` for a release that ends as usual.
  Matcher get releaseCutByClose;

  /// The state a [close] during the opening leaves: a matcher of [Ready]
  /// for a close that waits for the opening, whose camera the state then
  /// holds, as after a close with the camera open.
  Matcher get closeDuringOpening;
}

/// Makes a [CameraDriver] whose controller hands every picture and video
/// to [onCaptured]. With [onUnanswered], an error of a command nobody
/// waits for goes there rather than to the zone of the test.
typedef MakeDriver =
    CameraDriver Function(
      void Function(XFile file) onCaptured, {
      void Function(Object error)? onUnanswered,
    });

/// Turns the real event loop once, for the `close()` of a bloc to end.
///
/// The bloc waits for the cancel of the subscriptions of its handlers, and
/// a subscription with nothing to wait for answers with a future the SDK
/// made in the root zone. The fake clock of `testWidgets` does not run the
/// callbacks of that zone; the real event loop does.
Future<void> letCloseEnd(WidgetTester tester) => tester.runAsync(() async {});

/// Registers the cases that drive the controller [make] gives.
void controllerCases(MakeDriver make) {
  late FakeCameraPlatform platform;
  late List<XFile> captured;

  setUp(() {
    platform = FakeCameraPlatform();
    CameraPlatform.instance = platform;
    captured = [];
  });

  /// Releases the camera of [controller] and closes it, the way the camera
  /// screen does when it leaves.
  Future<void> finish(WidgetTester tester, CameraDriver controller) async {
    final released = controller.release();
    await tester.pump(platform.disposeTime);
    await letCloseEnd(tester);
    await released;
  }

  /// Shows the view of [controller], which listens to the lifecycle of the
  /// app, and opens the camera.
  Future<CameraDriver> openShown(
    WidgetTester tester, {
    void Function(Object error)? onUnanswered,
  }) async {
    final controller = make(captured.add, onUnanswered: onUnanswered);
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: controller.view),
    );
    controller.open();
    await tester.pump(platform.openTime);
    return controller;
  }

  /// Closes [controller] during an opening and lets the opening end. A
  /// camera the state holds after the close is the owner's to let go, as
  /// after a release that failed, and the owner lets it go here; any
  /// other camera the controller has to let go itself.
  Future<void> closeDuringOpening(
    WidgetTester tester,
    CameraDriver controller,
  ) async {
    final closed = controller.close();
    await tester.pump(platform.openTime);
    await tester.pump(platform.disposeTime);
    await letCloseEnd(tester);
    await closed;

    expect(controller.currentState, controller.closeDuringOpening);
    if (controller.currentState case Ready(:final camera)) {
      final released = camera.dispose();
      await tester.pump(platform.disposeTime);
      await released;
    }
  }

  testWidgets('open shows the preview', (tester) async {
    final controller = await openShown(tester);

    expect(controller.currentState, isA<Ready>());
    expect(find.byType(CameraPreview), findsOneWidget);
    expect(platform.log.take(3), [
      'create back #1',
      'initialize #1 start',
      'initialize #1 end',
    ]);
    await tester.pumpWidget(const SizedBox());
    await finish(tester, controller);
  });

  testWidgets('no camera on the device', (tester) async {
    platform.cameras = const [];
    final controller = make(captured.add);
    controller.open();
    await tester.pump();

    expect(controller.currentState, isA<NoCamera>());
    expect(platform.openCameras, 0);
    await finish(tester, controller);
  });

  testWidgets('a close during the opening lets the camera go', (tester) async {
    final controller = make(captured.add);
    controller.open();
    await tester.pump(platform.openTime ~/ 2);
    expect(platform.log, ['create back #1', 'initialize #1 start']);
    // Closed without a release, as after a release that failed.
    await closeDuringOpening(tester, controller);

    expect(
      platform.log,
      containsAllInOrder(['initialize #1 end', 'dispose #1 end']),
    );
    expect(platform.openCameras, 0);
  });

  testWidgets('a picture goes to onCaptured', (tester) async {
    final controller = make(captured.add);
    controller.open();
    await tester.pump(platform.openTime);
    controller.takePicture();
    await tester.pump(platform.captureTime);

    expect(captured.map((file) => file.path), ['/fake/picture-1.jpg']);
    expect(
      platform.log,
      containsAllInOrder(['capture #1 start', 'capture #1 end']),
    );
    await finish(tester, controller);
  });

  group('rapid taps', () {
    testWidgets('flash taps apply in order', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      // The plugin's controller starts with the flash on auto.
      expect((controller.currentState as Ready).flash, FlashMode.auto);
      controller
        ..cycleFlash()
        ..cycleFlash()
        ..cycleFlash();
      await tester.pump();

      expect(platform.log.where((l) => l.startsWith('flash')), [
        'flash #1 always',
        'flash #1 off',
        'flash #1 auto',
      ]);
      expect((controller.currentState as Ready).flash, FlashMode.auto);
      await finish(tester, controller);
    });

    testWidgets('a shot during a shot is dropped', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..takePicture()
        ..takePicture();
      await tester.pump(platform.captureTime);

      expect(platform.log.where((l) => l == 'capture #1 start'), hasLength(1));
      expect(captured, hasLength(1));
      await finish(tester, controller);
    });

    testWidgets('a shot after a shot is taken', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller.takePicture();
      await tester.pump(platform.captureTime);
      controller.takePicture();
      await tester.pump(platform.captureTime);

      expect(platform.log.where((l) => l == 'capture #1 start'), hasLength(2));
      expect(captured, hasLength(2));
      await finish(tester, controller);
    });

    testWidgets('a switch during a shot waits for it', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..takePicture()
        ..switchCamera();
      await tester.pump(platform.captureTime);
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);

      expect(
        platform.log,
        containsAllInOrder([
          'capture #1 end',
          'dispose #1 start',
          'dispose #1 end',
          'create front #2',
          'initialize #2 end',
        ]),
      );
      expect(platform.log, isNot(contains('capture #1 failed')));
      expect(captured, hasLength(1));
      await finish(tester, controller);
    });

    testWidgets('a tap while the camera opens waits for it', (tester) async {
      final controller = make(captured.add);
      controller
        ..open()
        ..takePicture();
      await tester.pump(platform.openTime);
      await tester.pump(platform.captureTime);

      expect(
        platform.log,
        containsAllInOrder(['initialize #1 end', 'capture #1 start']),
      );
      expect(captured, hasLength(1));
      await finish(tester, controller);
    });
  });

  group('the torch', () {
    /// The calls of the flash and the torch the platform got.
    Iterable<String> flashes() =>
        platform.log.where((line) => line.startsWith('flash '));

    bool torch(CameraDriver controller) =>
        (controller.currentState as Ready).torch;

    testWidgets('on, then off and on while it lights: one call', (
      tester,
    ) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      expect(torch(controller), isFalse);
      controller.toggleTorch();
      await tester.pump(platform.torchTime ~/ 2);
      expect(platform.log.last, 'flash #1 torch start');
      controller
        ..toggleTorch()
        ..toggleTorch();
      await tester.pump(platform.torchTime);
      await tester.pump();

      expect(flashes(), ['flash #1 torch start', 'flash #1 torch end']);
      expect(torch(controller), isTrue);
      expect(platform.torchOn(1), isTrue);
      await finish(tester, controller);
    });

    testWidgets('on and off during a shot: no call', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..takePicture()
        ..toggleTorch()
        ..toggleTorch();
      await tester.pump(platform.captureTime);
      await tester.pump();

      expect(platform.log, contains('capture #1 end'));
      expect(flashes(), isEmpty);
      expect(torch(controller), isFalse);
      await finish(tester, controller);
    });

    testWidgets('three taps from off while a recording starts: one call', (
      tester,
    ) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..startRecording()
        ..toggleTorch()
        ..toggleTorch()
        ..toggleTorch();
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.torchTime);
      await tester.pump();

      expect(flashes(), ['flash #1 torch start', 'flash #1 torch end']);
      expect(torch(controller), isTrue);
      expect((controller.currentState as Ready).recording, isTrue);
      controller.stopRecording();
      await tester.pump(platform.stopTime);
      expect((controller.currentState as Ready).recording, isFalse);
      expect(torch(controller), isTrue);
      await finish(tester, controller);
    });

    testWidgets('a recording keeps the torch on', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..toggleTorch()
        ..startRecording();
      await tester.pump(platform.torchTime);
      await tester.pump(platform.recordStartTime);
      expect((controller.currentState as Ready).recording, isTrue);
      expect(torch(controller), isTrue);
      controller.stopRecording();
      await tester.pump(platform.stopTime);

      expect((controller.currentState as Ready).recording, isFalse);
      expect(torch(controller), isTrue);
      expect(flashes(), ['flash #1 torch start', 'flash #1 torch end']);
      await finish(tester, controller);
    });

    testWidgets('the flash waits while the torch is on', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller.toggleTorch();
      await tester.pump(platform.torchTime);
      controller.cycleFlash();
      await tester.pump();

      expect(flashes(), ['flash #1 torch start', 'flash #1 torch end']);
      expect((controller.currentState as Ready).flash, FlashMode.always);
      expect(torch(controller), isTrue);
      controller.toggleTorch();
      await tester.pump();
      expect(flashes().last, 'flash #1 always');
      expect(torch(controller), isFalse);
      expect(platform.torchOn(1), isFalse);
      await finish(tester, controller);
    });

    testWidgets('a tap that finds the camera lost leaves the next its own', (
      tester,
    ) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..startRecording()
        ..toggleTorch();
      await tester.pump(platform.recordStartTime ~/ 2);
      platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.disposeTime);
      expect(controller.currentState, isA<Broken>());
      controller.open();
      await tester.pump(platform.openTime);
      controller.toggleTorch();
      await tester.pump(platform.torchTime);

      expect(flashes(), ['flash #2 torch start', 'flash #2 torch end']);
      expect(torch(controller), isTrue);
      await finish(tester, controller);
    });

    testWidgets('a switch to a camera without a torch puts it out', (
      tester,
    ) async {
      final controller = await openShown(tester);
      final button = find.byKey(const Key('torch'));
      expect(find.byIcon(Icons.flashlight_off), findsOneWidget);
      await tester.tap(button);
      await tester.pump(platform.torchTime);
      await tester.pump();
      expect(find.byIcon(Icons.flashlight_on), findsOneWidget);
      controller.switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump();

      final front = controller.currentState as Ready;
      expect(front.camera.description.lensDirection, CameraLensDirection.front);
      expect(front.torch, isFalse);
      expect(button, findsNothing);
      expect(flashes(), [
        'flash #1 torch start',
        'flash #1 torch end',
        'flash #1 auto',
        'flash #2 auto',
      ]);
      expect(
        platform.log,
        containsAllInOrder(['flash #1 auto', 'dispose #1 start']),
      );
      controller.switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump();

      final back = controller.currentState as Ready;
      expect(back.camera.description.lensDirection, CameraLensDirection.back);
      expect(back.torch, isFalse);
      expect(button, findsOneWidget);
      expect(find.byIcon(Icons.flashlight_off), findsOneWidget);
      expect(flashes().last, 'flash #3 auto');
      expect(platform.torchOn(3), isFalse);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    // The torch flag of `camera_android_camerax` belongs to the platform,
    // not to a camera: a torch left lit when its camera goes keeps the next
    // camera from lighting its own, and a camera without a torch refuses
    // to put it out. The fake runs as the Galaxy here.
    group('the torch goes out while its camera is open', () {
      /// Lights the torch of the camera [controller] opened.
      Future<void> light(WidgetTester tester, CameraDriver controller) async {
        controller.toggleTorch();
        await tester.pump(platform.torchTime);
        await tester.pump();
        expect(torch(controller), isTrue);
      }

      testWidgets('before the release: the next screen lights its torch', (
        tester,
      ) async {
        final first = make(captured.add);
        first.open();
        await tester.pump(platform.openTime);
        await light(tester, first);
        await finish(tester, first);
        final next = make(captured.add);
        next.open();
        await tester.pump(platform.openTime);
        await light(tester, next);

        expect(flashes(), [
          'flash #1 torch start',
          'flash #1 torch end',
          'flash #1 auto',
          'flash #2 torch start',
          'flash #2 torch end',
        ]);
        expect(
          platform.log,
          containsAllInOrder(['flash #1 auto', 'dispose #1 start']),
        );
        expect(platform.torchOn(2), isTrue);
        await finish(tester, next);
      });

      testWidgets('before the app leaves: back, it lights the torch', (
        tester,
      ) async {
        final controller = await openShown(tester);
        await light(tester, controller);
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump();
        await tester.pump(platform.disposeTime);
        expect(controller.currentState, isA<Closed>());
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(platform.openTime);
        expect(torch(controller), isFalse);
        await light(tester, controller);

        expect(flashes(), [
          'flash #1 torch start',
          'flash #1 torch end',
          'flash #1 auto',
          'flash #2 torch start',
          'flash #2 torch end',
        ]);
        expect(
          platform.log,
          containsAllInOrder(['flash #1 auto', 'dispose #1 start']),
        );
        expect(platform.torchOn(2), isTrue);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });

      testWidgets('before a switch to another camera with a torch', (
        tester,
      ) async {
        // An iPhone 13 mini goes from its front camera to its second back
        // camera, and from there to its first: both back cameras have a
        // torch.
        platform.useCamerasOf(FakePhone.iphone);
        final controller = make(captured.add);
        controller.open();
        await tester.pump(platform.openTime);
        for (var i = 0; i < 2; i++) {
          controller.switchCamera();
          await tester.pump(platform.disposeTime);
          await tester.pump(platform.openTime);
          await tester.pump();
        }
        expect(
          (controller.currentState as Ready).camera.description.name,
          platform.cameras[2].name,
        );
        await light(tester, controller);
        controller.switchCamera();
        await tester.pump(platform.disposeTime);
        await tester.pump(platform.openTime);
        await tester.pump(platform.torchTime);
        await tester.pump();

        expect(
          (controller.currentState as Ready).camera.description.name,
          platform.cameras[0].name,
        );
        expect(
          flashes(),
          containsAllInOrder([
            'flash #3 torch start',
            'flash #3 torch end',
            'flash #3 auto',
            'flash #4 torch start',
            'flash #4 torch end',
          ]),
        );
        expect(
          flashes().where((line) => line == 'flash #4 torch start'),
          hasLength(1),
        );
        expect(
          platform.log,
          containsAllInOrder(['flash #3 auto', 'dispose #3 start']),
        );
        expect(torch(controller), isTrue);
        expect(platform.torchOn(4), isTrue);
        await finish(tester, controller);
      });

      testWidgets('before a switch to the front during a recording', (
        tester,
      ) async {
        final controller = make(captured.add);
        controller.open();
        await tester.pump(platform.openTime);
        await light(tester, controller);
        controller
          ..startRecording()
          ..switchCamera()
          ..stopRecording()
          ..cycleFlash();
        await tester.pump(platform.recordStartTime);
        await tester.pump(platform.switchTime);
        await tester.pump(platform.stopTime);
        await tester.pump();

        final ready = controller.currentState as Ready;
        expect(ready.torch, isFalse);
        expect(ready.flash, FlashMode.always);
        expect(flashes(), [
          'flash #1 torch start',
          'flash #1 torch end',
          'flash #1 auto',
          'flash #1 always',
        ]);
        expect(
          platform.log,
          containsAllInOrder(['flash #1 auto', 'switch #1 front start']),
        );
        expect(platform.log, isNot(contains('camera #1 error')));
        await finish(tester, controller);
      });

      testWidgets('before a switch during a recording to another camera '
          'with a torch, which lights it again', (tester) async {
        // An iPhone 13 mini goes from its second back camera to its first
        // while it records: both have a torch, and neither plugin lights
        // the torch of the next camera.
        platform.useCamerasOf(FakePhone.iphone);
        final controller = make(captured.add);
        controller.open();
        await tester.pump(platform.openTime);
        for (var i = 0; i < 2; i++) {
          controller.switchCamera();
          await tester.pump(platform.disposeTime);
          await tester.pump(platform.openTime);
          await tester.pump();
        }
        await light(tester, controller);
        controller
          ..startRecording()
          ..switchCamera();
        await tester.pump(platform.recordStartTime);
        await tester.pump(platform.switchTime);
        await tester.pump(platform.torchTime);
        await tester.pump();

        final ready = controller.currentState as Ready;
        expect(ready.camera.description.name, platform.cameras[0].name);
        expect(ready.recording, isTrue);
        expect(ready.torch, isTrue);
        expect(platform.torchOn(3), isTrue);
        expect(
          platform.log,
          containsAllInOrder([
            'flash #3 torch end',
            'flash #3 auto',
            'switch #3 back start',
            'switch #3 back end',
            'flash #3 torch start',
            'flash #3 torch end',
          ]),
        );
        controller.stopRecording();
        await tester.pump(platform.stopTime);
        await tester.pump();
        expect(captured, hasLength(1));
        await finish(tester, controller);
      });
    });
  });

  // The platform says which cameras have a torch and a flash: a Galaxy A55
  // has a flash unit on its first back camera alone, and its second back
  // camera refuses a torch with an error that takes the screen to
  // `Broken`.
  group('the cameras the platform gives no torch', () {
    final torchButton = find.byKey(const Key('torch'));
    final flashButton = find.byKey(const Key('flash'));

    /// The calls of the flash and the torch on camera [id].
    Iterable<String> flashes(int id) =>
        platform.log.where((line) => line.startsWith('flash #$id '));

    /// Switches to the next camera of the device.
    Future<void> next(WidgetTester tester, CameraDriver controller) async {
      controller.switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump(platform.torchTime);
      await tester.pump();
    }

    testWidgets('a back camera without one: no button, and a tap calls '
        'nothing', (tester) async {
      platform.useCamerasOf(FakePhone.android);
      final controller = await openShown(tester);
      expect(torchButton, findsOneWidget);
      await next(tester, controller);
      expect(torchButton, findsNothing);
      await next(tester, controller);
      final ready = controller.currentState as Ready;
      expect(ready.camera.description.name, '2');
      expect(torchButton, findsNothing);
      expect(flashButton, findsNothing);
      controller.toggleTorch();
      await tester.pump(platform.torchTime);
      await tester.pump();

      expect(flashes(3), isEmpty);
      expect((controller.currentState as Ready).torch, isFalse);
      expect(platform.log, isNot(contains('camera #3 error')));
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a lit torch goes out before a switch to a back camera '
        'without one, and lights again back on its own', (tester) async {
      platform
        ..useCamerasOf(FakePhone.android)
        ..cameras = [platform.cameras[0], platform.cameras[2]];
      final controller = await openShown(tester);
      await tester.tap(torchButton);
      await tester.pump(platform.torchTime);
      await tester.pump();
      expect((controller.currentState as Ready).torch, isTrue);
      await next(tester, controller);

      final second = controller.currentState as Ready;
      expect(second.camera.description.name, '2');
      expect(second.torch, isFalse);
      expect(torchButton, findsNothing);
      expect(
        flashes(1),
        containsAllInOrder([
          'flash #1 torch start',
          'flash #1 torch end',
          'flash #1 auto',
        ]),
      );
      expect(flashes(1).where((line) => line == 'flash #1 auto'), hasLength(1));
      expect(
        platform.log,
        containsAllInOrder(['flash #1 auto', 'dispose #1 start']),
      );
      expect(flashes(2), isEmpty);
      expect(platform.log, isNot(contains('camera #2 error')));
      await next(tester, controller);
      expect(torchButton, findsOneWidget);
      expect(find.byIcon(Icons.flashlight_off), findsOneWidget);
      await tester.tap(torchButton);
      await tester.pump(platform.torchTime);
      await tester.pump();

      expect(
        flashes(3),
        containsAllInOrder([
          'flash #3 auto',
          'flash #3 torch start',
          'flash #3 torch end',
        ]),
      );
      expect(
        flashes(3).where((line) => line == 'flash #3 torch start'),
        hasLength(1),
      );
      expect((controller.currentState as Ready).torch, isTrue);
      expect(platform.torchOn(3), isTrue);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a camera without a flash: no button, and a switch sets no '
        'mode', (tester) async {
      platform.useCamerasOf(FakePhone.android);
      final controller = await openShown(tester);
      await tester.tap(flashButton);
      await tester.pump();
      for (var id = 2; id <= 4; id++) {
        await next(tester, controller);
        expect(flashButton, findsNothing, reason: 'camera #$id');
        expect(flashes(id), isEmpty, reason: 'camera #$id');
      }
      await next(tester, controller);

      expect((controller.currentState as Ready).flash, FlashMode.always);
      expect(flashes(5), contains('flash #5 always'));
      expect(
        flashes(5).where((line) => line == 'flash #5 always'),
        hasLength(1),
      );
      expect(find.byIcon(Icons.flash_on), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a tap of the flash behind a switch to a camera without a '
        'flash: no call on it, and the mode waits', (tester) async {
      platform
        ..useCamerasOf(FakePhone.android)
        ..cameras = [platform.cameras[0], platform.cameras[1]];
      final controller = await openShown(tester);
      controller
        ..switchCamera()
        ..cycleFlash();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump();
      await tester.pump();

      final front = controller.currentState as Ready;
      expect(front.camera.description.name, '1');
      expect(front.flash, FlashMode.always);
      expect(flashes(2), isEmpty);
      expect(platform.log, isNot(contains('camera #2 error')));
      await next(tester, controller);

      expect((controller.currentState as Ready).flash, FlashMode.always);
      expect(flashes(3), contains('flash #3 always'));
      expect(
        flashes(3).where((line) => line == 'flash #3 always'),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    for (final (name, failure) in [
      ('no handler', MissingPluginException()),
      ('a failure', PlatformException(code: 'error')),
    ]) {
      testWidgets('without an answer ($name): no torch, and the flash', (
        tester,
      ) async {
        platform.failLights = failure;
        final controller = await openShown(tester);
        expect(torchButton, findsNothing);
        expect(flashButton, findsOneWidget);
        controller.toggleTorch();
        await tester.pump(platform.torchTime);
        await tester.pump();

        expect(flashes(1), isEmpty);
        expect((controller.currentState as Ready).torch, isFalse);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });
    }
  });

  group('the flash after a switch', () {
    // The plugin opens the next camera with a flash mode of its own: on an
    // iPhone 13 mini `auto`, while the controller keeps the mode it had.
    testWidgets('a switch gives the next camera the mode of the button', (
      tester,
    ) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..cycleFlash()
        ..switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump();

      expect(
        platform.log,
        containsAllInOrder(['flash #1 always', 'initialize #2 end']),
      );
      expect(platform.log.last, 'flash #2 always');
      expect((controller.currentState as Ready).flash, FlashMode.always);
      await finish(tester, controller);
    });

    testWidgets('a switch during a recording leaves the flash', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..cycleFlash()
        ..startRecording()
        ..switchCamera()
        ..stopRecording();
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.switchTime);
      await tester.pump(platform.stopTime);

      expect(platform.log.where((l) => l.startsWith('flash ')), [
        'flash #1 always',
      ]);
      expect((controller.currentState as Ready).flash, FlashMode.always);
      await finish(tester, controller);
    });
  });

  group('a switch during a recording', () {
    testWidgets('recording goes on across a switch', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..startRecording()
        ..switchCamera()
        ..stopRecording();
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.switchTime);
      await tester.pump(platform.stopTime);

      expect(
        platform.log,
        containsAllInOrder([
          'record #1 start',
          'switch #1 front end',
          'record #1 end',
        ]),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect((controller.currentState as Ready).recording, isFalse);
      await finish(tester, controller);
    });

    testWidgets('stop during a switch waits for it', (tester) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      expect((controller.currentState as Ready).recording, isTrue);
      controller
        ..switchCamera()
        ..stopRecording();
      await tester.pump(platform.switchTime);
      await tester.pump(platform.stopTime);

      expect(
        platform.log,
        containsAllInOrder(['switch #1 front end', 'stop #1 start']),
      );
      expect(captured, hasLength(1));
      await finish(tester, controller);
    });

    testWidgets('a switch while the recording starts waits for it (iPhone)', (
      tester,
    ) async {
      platform.phone = FakePhone.iphone;
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..startRecording()
        ..switchCamera();
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.switchTime);

      expect(
        platform.log,
        containsAllInOrder([
          'record #1 start',
          'record #1 started',
          'switch #1 front start',
          'switch #1 front end',
        ]),
      );
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      controller.stopRecording();
      await tester.pump(platform.stopTime);

      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(platform.log, contains('record #1 end'));
      await finish(tester, controller);
    });

    testWidgets('a second tap of record or of stop adds nothing', (
      tester,
    ) async {
      final controller = make(captured.add);
      controller.open();
      await tester.pump(platform.openTime);
      controller
        ..startRecording()
        ..startRecording();
      await tester.pump(platform.recordStartTime);
      controller
        ..stopRecording()
        ..stopRecording();
      await tester.pump(platform.stopTime);

      expect(platform.log.where((l) => l == 'record #1 start'), hasLength(1));
      expect(platform.log.where((l) => l == 'stop #1 start'), hasLength(1));
      expect(captured, hasLength(1));
      await finish(tester, controller);
    });
  });

  group('the record button while a recording starts', () {
    final record = find.byKey(const Key('record'));

    /// The record button with the icon [icon].
    Finder showing(IconData icon) =>
        find.descendant(of: record, matching: find.byIcon(icon));

    /// The calls of the recording the platform got.
    Iterable<String> recordings() => platform.log.where(
      (line) => line.startsWith('record ') || line.startsWith('stop '),
    );

    /// Taps the record button and builds the frame after the tap.
    Future<void> tapRecord(WidgetTester tester) async {
      await tester.tap(record);
      await tester.pump();
    }

    testWidgets('shows stop at once, and a stop waits for the start', (
      tester,
    ) async {
      final controller = await openShown(tester);
      await tapRecord(tester);
      expect(showing(Icons.stop), findsOneWidget);
      await tester.pump(platform.recordStartTime ~/ 2);
      expect(platform.log.last, 'record #1 start');
      await tapRecord(tester);
      expect(showing(Icons.videocam), findsOneWidget);
      // The start has ended and the stop runs: the button still shows the
      // latest tap, not the recording the state holds.
      await tester.pump(platform.recordStartTime ~/ 2);
      await tester.pump();
      expect(platform.log.last, 'stop #1 start');
      expect(showing(Icons.videocam), findsOneWidget);
      await tester.pump(platform.stopTime);
      await tester.pump();

      expect(recordings(), [
        'record #1 start',
        'record #1 started',
        'stop #1 start',
        'record #1 end',
      ]);
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect((controller.currentState as Ready).recording, isFalse);
      expect(showing(Icons.videocam), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('start, stop and start: each tap in its turn', (tester) async {
      final controller = await openShown(tester);
      await tapRecord(tester);
      await tester.pump(platform.recordStartTime ~/ 2);
      await tapRecord(tester);
      await tapRecord(tester);
      expect(showing(Icons.stop), findsOneWidget);
      // The first start has ended and the stop runs, then the stop has
      // ended and the second start runs: the button shows the latest tap
      // all along.
      await tester.pump(platform.recordStartTime ~/ 2);
      await tester.pump();
      expect(platform.log.last, 'stop #1 start');
      expect(showing(Icons.stop), findsOneWidget);
      await tester.pump(platform.stopTime);
      await tester.pump();
      expect(platform.log.last, 'record #1 start');
      expect(showing(Icons.stop), findsOneWidget);
      await tester.pump(platform.recordStartTime);
      await tester.pump();

      expect(recordings(), [
        'record #1 start',
        'record #1 started',
        'stop #1 start',
        'record #1 end',
        'record #1 start',
        'record #1 started',
      ]);
      expect(captured, hasLength(1));
      expect((controller.currentState as Ready).recording, isTrue);
      expect(showing(Icons.stop), findsOneWidget);
      await tapRecord(tester);
      await tester.pump(platform.stopTime);
      expect(captured, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a start the loss of the camera cuts short leaves no stop', (
      tester,
    ) async {
      final controller = await openShown(tester);
      await tapRecord(tester);
      expect(showing(Icons.stop), findsOneWidget);
      await tester.pump(platform.recordStartTime ~/ 2);
      platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump();
      await tester.pump();
      expect(controller.currentState, isA<Broken>());
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);
      await tester.tap(find.byKey(const Key('retry')));
      await tester.pump(platform.openTime);
      await tester.pump();

      expect(controller.currentState, isA<Ready>());
      expect((controller.currentState as Ready).recording, isFalse);
      expect(showing(Icons.videocam), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });
  });

  // On a Galaxy A55 a stop after the loss of the video encoder never ended,
  // and the plugin waits for the end of a recording with no bound.
  group('a stop of the record button that does not end', () {
    final record = find.byKey(const Key('record'));
    final retry = find.byKey(const Key('retry'));

    /// The record button with the icon [icon].
    Finder showing(IconData icon) =>
        find.descendant(of: record, matching: find.byIcon(icon));

    /// Taps the record button and builds the frame after the tap.
    Future<void> tapRecord(WidgetTester tester) async {
      await tester.tap(record);
      await tester.pump();
    }

    /// Shows the camera, records, and taps stop; the stop has begun. Errors
    /// of commands nobody waits for go to [unanswered].
    Future<CameraDriver> recordAndStop(
      WidgetTester tester, [
      List<Object>? unanswered,
    ]) async {
      final controller = await openShown(tester, onUnanswered: unanswered?.add);
      await tapRecord(tester);
      await tester.pump(platform.recordStartTime);
      await tapRecord(tester);
      expect(platform.log.last, 'stop #1 start');
      return controller;
    }

    testWidgets('a stop that hangs is a failure once the bound is over', (
      tester,
    ) async {
      platform.hangStop = true;
      final controller = await recordAndStop(tester);
      // The button shows the latest tap: the stop, then a start that waits
      // behind it with a shot.
      expect(showing(Icons.videocam), findsOneWidget);
      controller.takePicture();
      await tapRecord(tester);
      expect(showing(Icons.stop), findsOneWidget);
      await tester.pump(stopTimeout - const Duration(milliseconds: 1));

      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isTrue),
      );
      expect(showing(Icons.stop), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();

      expect(controller.currentState, isA<Broken>());
      expect(retry, findsOneWidget);
      await tester.pump(platform.disposeTime);

      // The camera is let go, and the shot and the start skip it.
      expect(platform.log.skipWhile((l) => l != 'stop #1 start'), [
        'stop #1 start',
        'dispose #1 start',
        'dispose #1 end',
      ]);
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a stop that ends just before the bound is a stop', (
      tester,
    ) async {
      platform.stopTime = stopTimeout - const Duration(milliseconds: 1);
      final controller = await recordAndStop(tester);
      await tester.pump(platform.stopTime);
      await tester.pump();

      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isFalse),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(showing(Icons.videocam), findsOneWidget);
      await tester.pump(stopTimeout);

      expect(controller.currentState, isA<Ready>());
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a stop that ends after the bound hands nothing on', (
      tester,
    ) async {
      platform.stopTime = stopTimeout + const Duration(seconds: 1);
      final controller = await recordAndStop(tester);
      await tester.pump(stopTimeout);
      await tester.pump(platform.disposeTime);

      expect(controller.currentState, isA<Broken>());
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(platform.log, contains('record #1 end'));
      expect(controller.currentState, isA<Broken>());
      expect(retry, findsOneWidget);
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('retry after a stop that hangs opens the camera', (
      tester,
    ) async {
      platform.hangStop = true;
      final controller = await recordAndStop(tester);
      await tester.pump(stopTimeout);
      await tester.pump(platform.disposeTime);
      expect(controller.currentState, isA<Broken>());
      platform.hangStop = false;
      await tester.tap(retry);
      await tester.pump(platform.openTime);
      await tester.pump();

      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isFalse),
      );
      expect(showing(Icons.videocam), findsOneWidget);
      expect(
        platform.log,
        containsAllInOrder([
          'dispose #1 end',
          'create back #2',
          'initialize #2 end',
        ]),
      );
      expect(platform.openCameras, 1);
      // The camera it opens records and stops as usual.
      await tapRecord(tester);
      await tester.pump(platform.recordStartTime);
      await tapRecord(tester);
      await tester.pump(platform.stopTime);
      await tester.pump();

      expect(captured.map((file) => file.path), ['/fake/video-2.mp4']);
      expect(showing(Icons.videocam), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    // After a stop that gave up the plugin's controller still says it
    // records, and the plugin still waits for the end of that stop: a
    // second stop would leave a second loop waiting there. The camera is
    // let go without one, whichever command lets it go.
    for (final (name, behind) in [
      ('a loss', null),
      ('a loss with a release behind the stop', _Behind.release),
      ('a loss while the app is hidden', _Behind.hide),
    ]) {
      testWidgets('$name during a stop that hangs: no second stop', (
        tester,
      ) async {
        final unanswered = <Object>[];
        platform.hangStop = true;
        final controller = await recordAndStop(tester, unanswered);
        Future<void>? released;
        switch (behind) {
          case _Behind.release:
            await tester.pumpWidget(const SizedBox());
            released = controller.release();
          case _Behind.hide:
            for (final state in const [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
            ]) {
              tester.binding.handleAppLifecycleStateChanged(state);
            }
          case null:
        }
        await tester.pump(const Duration(seconds: 1));
        platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
        await tester.pump();
        await tester.pump();

        expect(controller.currentState, isA<Broken>());
        await tester.pump(
          stopTimeout -
              const Duration(seconds: 1) -
              const Duration(milliseconds: 1),
        );
        expect(platform.log, isNot(contains(startsWith('dispose'))));
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump(platform.disposeTime);
        await letCloseEnd(tester);

        // Checked before the wait: a release that hangs would never end it.
        expect(platform.log.skipWhile((l) => l != 'stop #1 start'), [
          'stop #1 start',
          'camera #1 error',
          'dispose #1 start',
          'dispose #1 end',
        ]);
        await released;
        expect(
          controller.currentState,
          behind == _Behind.release ? isA<Closed>() : isA<Broken>(),
        );
        expect(captured, isEmpty);
        expect(unanswered, isEmpty);
        expect(platform.openCameras, 0);
        if (behind != _Behind.release) {
          await tester.pumpWidget(const SizedBox());
          await finish(tester, controller);
        }
      });
    }

    // The mark of a stop that gave up belongs to that camera alone: the
    // camera Retry opens is stopped before its release, as any camera is.
    testWidgets('after a stop that hangs and Retry, a loss stops the next', (
      tester,
    ) async {
      final unanswered = <Object>[];
      platform.hangStop = true;
      final controller = await recordAndStop(tester, unanswered);
      await tester.pump(stopTimeout);
      await tester.pump(platform.disposeTime);
      expect(controller.currentState, isA<Broken>());
      platform.hangStop = false;
      await tester.tap(retry);
      await tester.pump(platform.openTime);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      platform.failFromOutside(2, FakeCameraPlatform.takenOnAndroid);
      await tester.pump();
      await tester.pump();
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      expect(
        platform.log.skipWhile((l) => l != 'camera #2 error'),
        containsAllInOrder([
          'camera #2 error',
          'stop #2 start',
          'record #2 end',
          'dispose #2 start',
          'dispose #2 end',
        ]),
      );
      expect(captured.map((file) => file.path), ['/fake/video-2.mp4']);
      expect(controller.currentState, isA<Broken>());
      expect(unanswered, isEmpty);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    // Only a stop that gave up marks its camera: after a stop that ended,
    // a loss during the next recording stops it as usual.
    testWidgets('after a stop that ends, a loss stops the next recording', (
      tester,
    ) async {
      final unanswered = <Object>[];
      final controller = await recordAndStop(tester, unanswered);
      await tester.pump(platform.stopTime);
      expect(captured, hasLength(1));
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump();
      await tester.pump();
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      expect(platform.log.where((l) => l == 'stop #1 start'), hasLength(2));
      expect(
        platform.log.skipWhile((l) => l != 'camera #1 error'),
        containsAllInOrder([
          'camera #1 error',
          'stop #1 start',
          'record #1 end',
          'dispose #1 start',
          'dispose #1 end',
        ]),
      );
      expect(captured.map((file) => file.path), [
        '/fake/video-1.mp4',
        '/fake/video-1.mp4',
      ]);
      expect(controller.currentState, isA<Broken>());
      expect(unanswered, isEmpty);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a release behind a stop that hangs ends after the bound', (
      tester,
    ) async {
      platform.hangStop = true;
      final controller = await recordAndStop(tester);
      await tester.pumpWidget(const SizedBox());
      final released = controller.release();
      await tester.pump(stopTimeout);
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);

      // Checked before the wait: a release that hangs would never end it.
      expect(platform.log.where((l) => l == 'dispose #1 start'), hasLength(1));
      expect(platform.log, contains('dispose #1 end'));
      await released;
      expect(controller.currentState, isA<Closed>());
      expect(platform.log.where((l) => l == 'stop #1 start'), hasLength(1));
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
    });
  });

  group('the screen leaves during a recording', () {
    /// Opens the camera and records, with errors of commands nobody waits
    /// for in [unanswered].
    Future<CameraDriver> record(
      WidgetTester tester, [
      List<Object>? unanswered,
    ]) async {
      final controller = make(captured.add, onUnanswered: unanswered?.add);
      controller
        ..open()
        ..startRecording();
      await tester.pump(platform.openTime);
      await tester.pump(platform.recordStartTime);
      expect((controller.currentState as Ready).recording, isTrue);
      return controller;
    }

    /// Lets the release under way end, with the stop and the release
    /// before it.
    Future<void> release(WidgetTester tester, Future<void> released) async {
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);
      await released;
    }

    testWidgets('stops it, hands it on, then lets the camera go', (
      tester,
    ) async {
      final unanswered = <Object>[];
      final controller = await record(tester, unanswered);
      late final List<String> atRelease;
      await release(
        tester,
        controller.release().then((_) => atRelease = [...platform.log]),
      );

      expect(
        atRelease,
        containsAllInOrder([
          'stop #1 start',
          'record #1 end',
          'dispose #1 start',
          'dispose #1 end',
        ]),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(controller.currentState, isA<Closed>());
      expect(platform.openCameras, 0);
      expect(unanswered, isEmpty);
    });

    testWidgets('a stop that fails still lets the camera go', (tester) async {
      final unanswered = <Object>[];
      platform.failStop = CameraException('stopFailed', 'The stop failed.');
      final controller = await record(tester, unanswered);
      await release(tester, controller.release());

      expect(
        platform.log,
        containsAllInOrder([
          'stop #1 start',
          'stop #1 failed',
          'dispose #1 start',
          'dispose #1 end',
        ]),
      );
      expect(captured, isEmpty);
      expect(controller.currentState, isA<Closed>());
      expect(platform.openCameras, 0);
      expect(unanswered, isEmpty);
    });

    testWidgets('a stop that hangs lets the camera go after a while', (
      tester,
    ) async {
      platform.hangStop = true;
      final controller = await record(tester);
      var done = false;
      final released = controller.release().then((_) => done = true);
      await tester.pump(releaseStopTimeout - const Duration(milliseconds: 1));

      expect(platform.log, contains('stop #1 start'));
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      expect(done, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);
      await released;

      expect(platform.log, contains('dispose #1 end'));
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
    });

    // A stop that ran out of time leaves the platform stuck, as far as
    // the controller can tell: a torch put out after it could hang as well
    // and keep the camera from its release.
    testWidgets('a stop that hangs leaves a lit torch alone', (tester) async {
      final controller = make(captured.add);
      controller
        ..open()
        ..toggleTorch()
        ..startRecording();
      await tester.pump(platform.openTime);
      await tester.pump(platform.torchTime);
      await tester.pump(platform.recordStartTime);
      expect((controller.currentState as Ready).torch, isTrue);
      platform
        ..hangStop = true
        ..hangFlash = true;
      final released = controller.release();
      await tester.pump(releaseStopTimeout);
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);

      // Checked before the wait: a release that hangs would never end it.
      expect(platform.log, contains('dispose #1 end'));
      await released;
      expect(
        platform.log.skipWhile((l) => l != 'stop #1 start'),
        isNot(contains(startsWith('flash'))),
      );
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
    });

    testWidgets('a stop that breaks still lets the camera go', (tester) async {
      final unanswered = <Object>[];
      platform.failStop = StateError('The stop broke.');
      final controller = await record(tester, unanswered);
      // The error is not swallowed: the release ends with it.
      final failed = expectLater(controller.release(), throwsA(anything));
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);
      await failed;

      expect(
        platform.log,
        containsAllInOrder(['stop #1 failed', 'dispose #1 end']),
      );
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
      expect(unanswered, isEmpty);
      final closed = controller.close();
      await letCloseEnd(tester);
      await closed;
    });

    testWidgets('a close during the stop still lets the camera go', (
      tester,
    ) async {
      final controller = await record(tester);
      // Each controller says how its release ends when the close cuts into
      // it; either way the camera is let go.
      Object? cut;
      final released = controller.release().catchError((Object error) {
        cut = error;
      });
      await tester.pump(platform.stopTime ~/ 2);
      expect(platform.log, contains('stop #1 start'));
      final closed = controller.close();
      await release(tester, released);
      await closed;

      expect(cut, controller.releaseCutByClose);
      expect(
        platform.log,
        containsAllInOrder(['record #1 end', 'dispose #1 end']),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(platform.openCameras, 0);
    });

    testWidgets('a stop of the record button under way gives one video', (
      tester,
    ) async {
      final controller = await record(tester);
      controller.stopRecording();
      await tester.pump(platform.stopTime ~/ 2);
      await release(tester, controller.release());

      expect(platform.log.where((l) => l == 'stop #1 start'), hasLength(1));
      expect(
        platform.log,
        containsAllInOrder(['record #1 end', 'dispose #1 start']),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(platform.openCameras, 0);
    });

    // The torch goes out after the stop, while the camera is open, as it
    // does when the app leaves: the video keeps its light to the end, and
    // the next screen finds the platform's flag of the torch down.
    testWidgets('a lit torch goes out after the stop, before the release', (
      tester,
    ) async {
      final controller = make(captured.add);
      controller
        ..open()
        ..toggleTorch()
        ..startRecording();
      await tester.pump(platform.openTime);
      await tester.pump(platform.torchTime);
      await tester.pump(platform.recordStartTime);
      expect((controller.currentState as Ready).torch, isTrue);
      await release(tester, controller.release());

      final afterLit = platform.log
          .skipWhile((l) => l != 'flash #1 torch end')
          .skip(1);
      expect(
        afterLit,
        containsAllInOrder([
          'stop #1 start',
          'record #1 end',
          'flash #1 auto',
          'dispose #1 start',
        ]),
      );
      expect(afterLit.where((l) => l == 'flash #1 auto'), hasLength(1));
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      final next = make(captured.add);
      next
        ..open()
        ..toggleTorch();
      await tester.pump(platform.openTime);
      await tester.pump(platform.torchTime);
      expect(platform.torchOn(2), isTrue);
      await finish(tester, next);
    });

    testWidgets('a camera lost during the stop is let go once', (tester) async {
      final controller = make(captured.add);
      controller
        ..open()
        ..toggleTorch()
        ..startRecording();
      await tester.pump(platform.openTime);
      await tester.pump(platform.torchTime);
      await tester.pump(platform.recordStartTime);
      final released = controller.release();
      await tester.pump(platform.stopTime ~/ 2);
      platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump();
      await release(tester, released);

      expect(platform.log.where((l) => l == 'stop #1 start'), hasLength(1));
      expect(platform.log.where((l) => l == 'dispose #1 start'), hasLength(1));
      // A camera the platform lost goes without the torch.
      expect(
        platform.log.skipWhile((l) => l != 'camera #1 error'),
        isNot(contains(startsWith('flash'))),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(platform.openCameras, 0);
    });
  });

  group('the app leaves the foreground', () {
    /// Takes the app through [states] as the platform reports them, all at
    /// once.
    void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden];
    const back = [AppLifecycleState.inactive, AppLifecycleState.resumed];

    testWidgets('recording is kept when the app leaves', (tester) async {
      final controller = await openShown(tester);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      lifecycle(tester, leave);
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      expect(captured, hasLength(1));
      expect(captured.single.path, '/fake/video-1.mp4');
      expect(platform.openCameras, 0);
      expect(controller.currentState, isA<Closed>());
      expect(
        platform.log,
        containsAllInOrder(['record #1 end', 'dispose #1 start']),
      );
      lifecycle(tester, back);
      await tester.pump(platform.openTime);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('coming back opens after the release', (tester) async {
      final controller = await openShown(tester);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      // Shown again at once, the view draws frames during the release: the
      // end of the recording rebuilds the preview, which must be gone.
      lifecycle(tester, [...leave, ...back]);
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);

      expect(
        platform.log,
        containsAllInOrder(['dispose #1 end', 'create back #2']),
      );
      expect(platform.openCameras, 1);
      expect(controller.currentState, isA<Ready>());
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a failed stop still lets the camera go', (tester) async {
      final unanswered = <Object>[];
      platform.failStop = CameraException('stopFailed', 'The stop failed.');
      final controller = await openShown(tester, onUnanswered: unanswered.add);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      lifecycle(tester, leave);
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
      expect(controller.currentState, isA<Closed>());
      // The stop of a release loses the video, as the release does.
      expect(unanswered, isEmpty);
      lifecycle(tester, back);
      await tester.pump(platform.openTime);

      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isFalse),
      );
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a stop that breaks still lets the camera go', (tester) async {
      final unanswered = <Object>[];
      platform.failStop = StateError('The stop broke.');
      final controller = await openShown(tester, onUnanswered: unanswered.add);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      lifecycle(tester, leave);
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      expect(
        platform.log,
        containsAllInOrder(['stop #1 failed', 'dispose #1 end']),
      );
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
      expect(controller.currentState, isA<Closed>());
      // The error stays the error of the command, which nobody awaits.
      expect(unanswered, [isA<StateError>()]);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a stop that hangs lets the camera go after a while', (
      tester,
    ) async {
      final controller = await openShown(tester);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      platform.hangStop = true;
      lifecycle(tester, leave);
      // The screen leaves while the app is hidden: its release waits in the
      // queue behind the stop.
      await tester.pumpWidget(const SizedBox());
      var released = false;
      final release = controller.release().then((_) => released = true);
      await tester.pump(releaseStopTimeout - const Duration(milliseconds: 1));

      expect(platform.log, contains('stop #1 start'));
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      expect(released, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);

      // Checked before the wait: a release that hangs would never end it.
      expect(platform.log, contains('dispose #1 end'));
      await release;
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
    });

    testWidgets('a stop that hangs leaves a lit torch alone', (tester) async {
      final controller = await openShown(tester);
      controller
        ..toggleTorch()
        ..startRecording();
      await tester.pump(platform.torchTime);
      await tester.pump(platform.recordStartTime);
      expect((controller.currentState as Ready).torch, isTrue);
      platform
        ..hangStop = true
        ..hangFlash = true;
      lifecycle(tester, leave);
      await tester.pump(releaseStopTimeout);
      await tester.pump(platform.disposeTime);

      expect(platform.log, contains('dispose #1 end'));
      expect(
        platform.log.skipWhile((l) => l != 'stop #1 start'),
        isNot(contains(startsWith('flash'))),
      );
      expect(platform.openCameras, 0);
      expect(controller.currentState, isA<Closed>());
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a close during the stop still lets the camera go', (
      tester,
    ) async {
      final controller = await openShown(tester);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      lifecycle(tester, leave);
      await tester.pump(platform.stopTime ~/ 2);
      expect(platform.log, contains('stop #1 start'));
      await tester.pumpWidget(const SizedBox());
      final closed = controller.close();
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);
      await closed;

      expect(
        platform.log,
        containsAllInOrder(['record #1 end', 'dispose #1 end']),
      );
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      expect(platform.openCameras, 0);
    });

    testWidgets('coming back opens the camera that was let go', (tester) async {
      final controller = await openShown(tester);
      controller.switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      lifecycle(tester, [...leave, ...back]);
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);

      expect(
        platform.log,
        containsAllInOrder([
          'create front #2',
          'dispose #2 end',
          'create front #3',
        ]),
      );
      expect(controller.currentState, isA<Ready>());
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a close during the opening on coming back lets the camera '
        'go', (tester) async {
      final controller = await openShown(tester);
      lifecycle(tester, [...leave, ...back]);
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime ~/ 2);
      expect(
        platform.log,
        containsAllInOrder(['dispose #1 end', 'initialize #2 start']),
      );
      expect(platform.log, isNot(contains('initialize #2 end')));
      await tester.pumpWidget(const SizedBox());
      await closeDuringOpening(tester, controller);

      expect(
        platform.log,
        containsAllInOrder(['initialize #2 end', 'dispose #2 end']),
      );
      expect(platform.openCameras, 0);
    });

    testWidgets('a permission dialog during open releases nothing', (
      tester,
    ) async {
      final controller = make(captured.add);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: controller.view,
        ),
      );
      controller.open();
      await tester.pump(platform.openTime ~/ 2);
      lifecycle(tester, back);
      await tester.pump(platform.openTime);
      await tester.pump(platform.disposeTime);

      expect(platform.log.where((l) => l.startsWith('dispose')), isEmpty);
      expect(controller.currentState, isA<Ready>());
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a shot the hidden app loses ends quietly', (tester) async {
      final unanswered = <Object>[];
      final controller = await openShown(tester, onUnanswered: unanswered.add);
      controller.takePicture();
      await tester.pump(platform.captureTime ~/ 2);
      lifecycle(tester, leave);
      platform.closeOnHide(1);
      // The failure comes in a timer of zero, and a pump without a
      // duration runs no timer of the fake time.
      await tester.pump(Duration.zero);
      await tester.pump(platform.disposeTime);

      expect(platform.log, contains('capture #1 failed'));
      // The screen shows the loss, so the failed picture is no error of
      // the app.
      expect(unanswered, isEmpty);
      expect(controller.currentState, isA<Broken>());
      expect(captured, isEmpty);
      expect(platform.log, contains('dispose #1 end'));
      expect(platform.openCameras, 0);
      lifecycle(tester, back);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Broken>());
      expect(find.byKey(const Key('retry')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });
  });

  testWidgets('a picture that fails on the open camera is an error', (
    tester,
  ) async {
    final unanswered = <Object>[];
    platform.failCapture = PlatformException(
      code: 'captureFailed',
      message: 'The capture failed.',
    );
    final controller = await openShown(tester, onUnanswered: unanswered.add);
    controller.takePicture();
    await tester.pump(platform.captureTime);
    await tester.pump();

    expect(platform.log, contains('capture #1 failed'));
    // The camera is still the one on the screen: the failure is the error
    // of the shot, which nobody awaits.
    expect(unanswered, [
      isA<CameraException>().having((e) => e.code, 'code', 'captureFailed'),
    ]);
    expect(controller.currentState, isA<Ready>());
    expect(captured, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await finish(tester, controller);
  });

  testWidgets('an error not of the camera stays an error after a loss', (
    tester,
  ) async {
    final unanswered = <Object>[];
    // A failure the plugin does not turn into a `CameraException`, as a
    // bug would give: a lost camera does not make it quiet.
    platform.failCapture = StateError('not the camera');
    final controller = await openShown(tester, onUnanswered: unanswered.add);
    controller.takePicture();
    await tester.pump(platform.captureTime ~/ 2);
    platform.failFromOutside(1, 'camera error');
    await tester.pump();
    await tester.pump();
    expect(controller.currentState, isA<Broken>());
    await tester.pump(platform.captureTime);
    await tester.pump(platform.disposeTime);

    expect(platform.log, contains('capture #1 failed'));
    expect(unanswered, [isA<StateError>()]);
    expect(controller.currentState, isA<Broken>());
    expect(captured, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await finish(tester, controller);
  });

  group('the camera is lost', () {
    final retry = find.byKey(const Key('retry'));

    /// The platform reports [description] for the camera [id]; the event
    /// comes after the frame it is sent in, and the next frame shows it.
    Future<void> fail(WidgetTester tester, int id, String description) async {
      platform.failFromOutside(id, description);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a camera taken away shows the failure', (tester) async {
      final controller = await openShown(tester);
      // The Galaxy reports a camera taken by another app as an error, with
      // no closing event.
      await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);

      expect(
        controller.currentState,
        isA<Broken>().having(
          (s) => s.error,
          'error',
          FakeCameraPlatform.takenOnAndroid,
        ),
      );
      expect(retry, findsOneWidget);
      await tester.pump(platform.disposeTime);
      expect(platform.log, contains('dispose #1 end'));
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a platform error shows the failure (iPhone)', (tester) async {
      platform.phone = FakePhone.iphone;
      final controller = await openShown(tester);
      await fail(tester, 1, 'camera error');

      expect(controller.currentState, isA<Broken>());
      await tester.pump(platform.disposeTime);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a second error of a lost camera changes nothing', (
      tester,
    ) async {
      final controller = await openShown(tester);
      platform
        ..failFromOutside(1, FakeCameraPlatform.takenOnAndroid)
        ..failFromOutside(1, 'a second failure');
      await tester.pump(platform.disposeTime);

      expect(
        controller.currentState,
        isA<Broken>().having(
          (s) => s.error,
          'error',
          FakeCameraPlatform.takenOnAndroid,
        ),
      );
      expect(platform.log.where((l) => l == 'dispose #1 start'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('commands waiting in the queue skip a lost camera', (
      tester,
    ) async {
      final controller = await openShown(tester);
      controller
        ..takePicture()
        ..cycleFlash();
      await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump(platform.captureTime);
      await tester.pump(platform.disposeTime);

      expect(controller.currentState, isA<Broken>());
      expect(platform.log, isNot(contains(startsWith('flash'))));
      // The picture under way ends after the loss and is not handed on.
      expect(platform.log, contains('capture #1 end'));
      expect(captured, isEmpty);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a camera lost while a recording starts stays lost', (
      tester,
    ) async {
      final controller = await openShown(tester);
      controller.startRecording();
      await tester.pump(platform.recordStartTime ~/ 2);
      await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      // The start ends after the loss, and the state still says the loss;
      // the recording it started stops before the release.
      expect(
        platform.log,
        containsAllInOrder([
          'record #1 started',
          'stop #1 start',
          'record #1 end',
          'dispose #1 start',
        ]),
      );
      expect(controller.currentState, isA<Broken>());
      expect(retry, findsOneWidget);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    group('a camera lost during a recording', () {
      /// Opens the camera, records and loses the camera, with errors of
      /// commands nobody waits for in [unanswered].
      Future<CameraDriver> recordAndLose(
        WidgetTester tester,
        List<Object> unanswered,
      ) async {
        final controller = await openShown(
          tester,
          onUnanswered: unanswered.add,
        );
        controller.startRecording();
        await tester.pump(platform.recordStartTime);
        await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
        return controller;
      }

      testWidgets('stops it, hands it on, then lets the camera go', (
        tester,
      ) async {
        final unanswered = <Object>[];
        final controller = await recordAndLose(tester, unanswered);
        expect(controller.currentState, isA<Broken>());
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);

        expect(
          platform.log,
          containsAllInOrder([
            'camera #1 error',
            'stop #1 start',
            'record #1 end',
            'dispose #1 start',
            'dispose #1 end',
          ]),
        );
        expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
        expect(controller.currentState, isA<Broken>());
        expect(platform.openCameras, 0);
        expect(unanswered, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });

      testWidgets('a release waiting in the queue stops it too', (
        tester,
      ) async {
        final controller = await openShown(tester);
        controller.startRecording();
        await tester.pump(platform.recordStartTime);
        // A picture holds the queue: the screen leaves, its release waits
        // behind the picture, and the camera is lost after that.
        controller.takePicture();
        await tester.pumpWidget(const SizedBox());
        late final List<String> atRelease;
        final released = controller.release().then((_) {
          atRelease = [...platform.log];
        });
        platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
        await tester.pump(platform.captureTime);
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);
        await letCloseEnd(tester);
        await released;

        expect(
          atRelease,
          containsAllInOrder([
            'capture #1 end',
            'stop #1 start',
            'record #1 end',
            'dispose #1 start',
            'dispose #1 end',
          ]),
        );
        expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
        expect(platform.openCameras, 0);
        expect(controller.currentState, isA<Closed>());
      });

      testWidgets('a stop that fails still lets the camera go', (tester) async {
        final unanswered = <Object>[];
        platform.failStop = CameraException('stopFailed', 'The stop failed.');
        final controller = await recordAndLose(tester, unanswered);
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);

        expect(
          platform.log,
          containsAllInOrder([
            'stop #1 start',
            'stop #1 failed',
            'dispose #1 start',
            'dispose #1 end',
          ]),
        );
        expect(captured, isEmpty);
        expect(controller.currentState, isA<Broken>());
        expect(platform.openCameras, 0);
        expect(unanswered, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });

      testWidgets('a stop that hangs lets the camera go after a while', (
        tester,
      ) async {
        final unanswered = <Object>[];
        platform.hangStop = true;
        final controller = await recordAndLose(tester, unanswered);
        await tester.pump(releaseStopTimeout - const Duration(milliseconds: 1));

        expect(platform.log, contains('stop #1 start'));
        expect(platform.log, isNot(contains(startsWith('dispose'))));
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump(platform.disposeTime);

        expect(platform.log, contains('dispose #1 end'));
        expect(captured, isEmpty);
        expect(controller.currentState, isA<Broken>());
        expect(platform.openCameras, 0);
        expect(unanswered, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });

      testWidgets('a stop that breaks still lets the camera go', (
        tester,
      ) async {
        final unanswered = <Object>[];
        platform.failStop = StateError('The stop broke.');
        final controller = await recordAndLose(tester, unanswered);
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);

        expect(
          platform.log,
          containsAllInOrder(['stop #1 failed', 'dispose #1 end']),
        );
        expect(captured, isEmpty);
        expect(platform.openCameras, 0);
        // The error is not swallowed: it stays the error of the release.
        expect(unanswered, [isA<StateError>()]);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });

      testWidgets('a close during the stop still lets the camera go', (
        tester,
      ) async {
        final unanswered = <Object>[];
        final controller = await recordAndLose(tester, unanswered);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(platform.stopTime ~/ 2);
        expect(platform.log, contains('stop #1 start'));
        final closed = controller.close();
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);
        await letCloseEnd(tester);
        await closed;

        expect(
          platform.log,
          containsAllInOrder(['record #1 end', 'dispose #1 end']),
        );
        expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
        expect(platform.openCameras, 0);
      });
    });

    group('a camera lost while a stop runs', () {
      testWidgets('the stop of the record button hands its video on', (
        tester,
      ) async {
        final controller = await openShown(tester);
        controller.startRecording();
        await tester.pump(platform.recordStartTime);
        controller.stopRecording();
        await tester.pump(platform.stopTime ~/ 2);
        await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);

        expect(
          platform.log,
          containsAllInOrder([
            'stop #1 start',
            'camera #1 error',
            'record #1 end',
            'dispose #1 end',
          ]),
        );
        expect(platform.log.where((l) => l == 'stop #1 start'), hasLength(1));
        expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
        expect(controller.currentState, isA<Broken>());
        expect(platform.openCameras, 0);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });

      testWidgets('the stop of an app that leaves hands its video on', (
        tester,
      ) async {
        final controller = await openShown(tester);
        controller.startRecording();
        await tester.pump(platform.recordStartTime);
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(platform.stopTime ~/ 2);
        await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
        await tester.pump(platform.stopTime);
        await tester.pump(platform.disposeTime);

        expect(
          platform.log,
          containsAllInOrder([
            'stop #1 start',
            'camera #1 error',
            'record #1 end',
          ]),
        );
        expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
        expect(platform.openCameras, 0);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });
    });

    testWidgets('an error of the camera after a switch shows', (tester) async {
      final controller = await openShown(tester);
      controller.switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      expect(platform.log, contains('initialize #2 end'));
      await fail(tester, 2, 'camera error');

      expect(controller.currentState, isA<Broken>());
      await tester.pump(platform.disposeTime);
      expect(platform.openCameras, 0);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a failed switch without a recording is a failure', (
      tester,
    ) async {
      final controller = await openShown(tester);
      // Without a recording the switch releases the camera, then opens the
      // next one, which fails.
      platform.failOpen = PlatformException(
        code: 'CameraError',
        message: 'The camera failed to open.',
      );
      controller.switchCamera();
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump(platform.disposeTime);

      expect(controller.currentState, isA<Broken>());
      expect(
        platform.log,
        containsAllInOrder([
          'dispose #1 end',
          'create front #2',
          'dispose #2 end',
        ]),
      );
      expect(platform.openCameras, 0);
      platform.failOpen = null;
      await tester.pump();
      await tester.tap(retry);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Ready>());
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a failed switch during a recording keeps the camera', (
      tester,
    ) async {
      final unanswered = <Object>[];
      platform.failSwitch = CameraException('switchFailed', 'It failed.');
      final controller = await openShown(tester, onUnanswered: unanswered.add);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      controller.switchCamera();
      await tester.pump(platform.switchTime);

      // The recording goes on from the camera it had, and the state says so.
      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isTrue),
      );
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      expect(unanswered, [isA<CameraException>()]);
      platform.failSwitch = null;
      controller.stopRecording();
      await tester.pump(platform.stopTime);
      expect(captured.map((file) => file.path), ['/fake/video-1.mp4']);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('retry opens again', (tester) async {
      final controller = await openShown(tester);
      await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
      await tester.tap(retry);
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Ready>());
      expect(
        platform.log,
        containsAllInOrder(['dispose #1 end', 'create back #2']),
      );
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('retry twice opens one camera', (tester) async {
      final controller = await openShown(tester);
      await fail(tester, 1, FakeCameraPlatform.takenOnAndroid);
      // The second tap comes before the frame that takes the button away.
      await tester.tap(retry);
      await tester.tap(retry);
      await tester.pump(platform.disposeTime);
      await tester.pump(platform.openTime);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Ready>());
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets("the Galaxy's closing events leave the camera ready", (
      tester,
    ) async {
      final controller = await openShown(tester);
      // On the Galaxy's rules the recording, the switch and the stop each
      // send a closing event, and the camera stays open.
      controller
        ..startRecording()
        ..switchCamera()
        ..stopRecording();
      await tester.pump(platform.recordStartTime);
      await tester.pump(platform.switchTime);
      await tester.pump(platform.stopTime);

      expect(captured, hasLength(1));
      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isFalse),
      );
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a failed opening shows the failure and lets go', (
      tester,
    ) async {
      platform.failOpen = PlatformException(
        code: 'CameraError',
        message: 'The camera failed to open.',
      );
      final controller = await openShown(tester);
      await tester.pump(platform.disposeTime);

      expect(
        controller.currentState,
        isA<Broken>().having(
          (s) => s.error,
          'error',
          isA<CameraException>().having((e) => e.code, 'code', 'CameraError'),
        ),
      );
      expect(retry, findsOneWidget);
      expect(platform.log, contains('dispose #1 end'));
      expect(platform.openCameras, 0);
      platform.failOpen = null;
      await tester.tap(retry);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Ready>());
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a failed stop shows the failure and lets go', (tester) async {
      platform.failStop = CameraException('stopFailed', 'The stop failed.');
      final controller = await openShown(tester);
      controller.startRecording();
      await tester.pump(platform.recordStartTime);
      controller.stopRecording();
      await tester.pump(platform.stopTime);
      await tester.pump(platform.disposeTime);

      expect(controller.currentState, isA<Broken>());
      expect(captured, isEmpty);
      expect(platform.log, contains('dispose #1 end'));
      expect(platform.openCameras, 0);
      platform.failStop = null;
      await tester.tap(retry);
      await tester.pump(platform.openTime);

      expect(
        controller.currentState,
        isA<Ready>().having((s) => s.recording, 'recording', isFalse),
      );
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a camera lost while the screen leaves is let go', (
      tester,
    ) async {
      final controller = await openShown(tester);
      await tester.pumpWidget(const SizedBox());
      controller.takePicture();
      // The screen leaves during the picture, and the camera is lost
      // before the picture ends. The next screen opens its camera once the
      // release is over, and the platform's release takes whatever camera
      // is open: the lost one has to be released by then.
      late final List<String> atRelease;
      final released = controller.release().then((_) {
        atRelease = [...platform.log];
      });
      platform.failFromOutside(1, FakeCameraPlatform.takenOnAndroid);
      await tester.pump(platform.captureTime);
      await tester.pump(platform.disposeTime);
      await letCloseEnd(tester);
      await released;

      expect(atRelease, contains('dispose #1 end'));
      expect(platform.openCameras, 0);
      expect(controller.currentState, isA<Closed>());
    });
  });

  group('a denied permission', () {
    final retry = find.byKey(const Key('retry'));

    /// The codes of a permission error the plugin's README lists.
    const deniedCodes = [
      'CameraAccessDenied',
      'CameraAccessDeniedWithoutPrompt',
      'CameraAccessRestricted',
      'AudioAccessDenied',
      'AudioAccessDeniedWithoutPrompt',
      'AudioAccessRestricted',
    ];

    for (final code in deniedCodes) {
      testWidgets('$code explains what to allow', (tester) async {
        // Both phones deny from `createCameraWithSettings`.
        platform.failCreate = CameraException(code, 'Denied.');
        final controller = await openShown(tester);
        await tester.pump();

        expect(
          controller.currentState,
          isA<Denied>().having((s) => s.code, 'code', code),
        );
        expect(
          find.textContaining(
            code.startsWith('Audio') ? 'microphone' : 'camera',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Settings'),
          code.endsWith('WithoutPrompt') ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining('policy'),
          code.endsWith('Restricted') ? findsOneWidget : findsNothing,
        );
        expect(retry, code.endsWith('Denied') ? findsOneWidget : findsNothing);
        // No camera was created, and none is released.
        expect(platform.log, isNot(contains(startsWith('dispose'))));
        expect(platform.openCameras, 0);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
        expect(platform.log, isNot(contains(startsWith('dispose'))));
      });
    }

    testWidgets('retry asks again, and the next answer shows (iPhone)', (
      tester,
    ) async {
      platform
        ..phone = FakePhone.iphone
        ..failCreate = FakeCameraPlatform.deniedOnIphone;
      final controller = await openShown(tester);
      await tester.pump();
      platform.failCreate = FakeCameraPlatform.deniedWithoutPromptOnIphone;
      await tester.tap(retry);
      await tester.pump();
      await tester.pump();

      expect(
        controller.currentState,
        isA<Denied>().having(
          (s) => s.code,
          'code',
          'CameraAccessDeniedWithoutPrompt',
        ),
      );
      expect(find.textContaining('Settings'), findsOneWidget);
      expect(retry, findsNothing);
      expect(platform.log, ['create back failed', 'create back failed']);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('retry after the permission is given opens the camera', (
      tester,
    ) async {
      platform.failCreate = FakeCameraPlatform.deniedOnAndroid;
      final controller = await openShown(tester);
      await tester.pump();
      platform.failCreate = null;
      await tester.tap(retry);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Ready>());
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });

    testWidgets('a failed create that is no denial is a failure, and '
        'nothing is let go', (tester) async {
      // The Galaxy's answer to a second opening while its dialog is up.
      platform.failCreate = CameraException(
        'CameraPermissionsRequestOngoing',
        'Another request is ongoing and multiple requests cannot be '
            'handled at once.',
      );
      final controller = await openShown(tester);
      await tester.pump(platform.disposeTime);

      expect(controller.currentState, isA<Broken>());
      expect(retry, findsOneWidget);
      expect(platform.log, isNot(contains(startsWith('dispose'))));
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });
  });

  group('the camera list fails', () {
    final retry = find.byKey(const Key('retry'));

    /// What `availableCameras` lets out of each plugin, by the type of the
    /// error.
    final failures = <String, Exception>{
      'CameraException': CameraException(
        'CameraError',
        'The camera service failed.',
      ),
      'PlatformException': PlatformException(
        code: 'error',
        message: 'Expected camera missing from device.',
      ),
    };

    for (final MapEntry(key: name, value: failure) in failures.entries) {
      testWidgets('a failed camera list shows Retry ($name)', (tester) async {
        platform.failList = failure;
        final controller = await openShown(tester);

        expect(
          controller.currentState,
          isA<Broken>().having((s) => s.error, 'error', same(failure)),
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(retry, findsOneWidget);
        expect(platform.log, ['list failed']);
        expect(platform.openCameras, 0);
        await tester.pumpWidget(const SizedBox());
        await finish(tester, controller);
      });
    }

    testWidgets('Retry after the platform recovered opens the camera', (
      tester,
    ) async {
      platform.failList = failures['CameraException'];
      final controller = await openShown(tester);
      platform.failList = null;
      await tester.tap(retry);
      await tester.pump(platform.openTime);

      expect(controller.currentState, isA<Ready>());
      expect(platform.log, [
        'list failed',
        'create back #1',
        'initialize #1 start',
        'initialize #1 end',
      ]);
      expect(platform.openCameras, 1);
      await tester.pumpWidget(const SizedBox());
      await finish(tester, controller);
    });
  });
}

/// Registers the cases that run the app, the home screen with a camera
/// screen over it, through its buttons, with [controller] picked on the
/// switch of the home screen: `solo` or `bloc`.
void appCases(String controller) {
  late FakeCameraPlatform platform;

  setUp(() {
    platform = FakeCameraPlatform();
    CameraPlatform.instance = platform;
  });

  /// Puts the app on the screen and picks [controller] on its switch.
  Future<void> startApp(WidgetTester tester) async {
    await tester.pumpWidget(const CameraApp());
    await tester.tap(find.byKey(Key('controller-$controller')));
    await tester.pumpAndSettle();
  }

  /// Pumps until [finder] finds a widget: a scope of scopo builds its ready
  /// branch some frames after its initialization ends, and a scope that
  /// waits on its `scopeKey` waits for the screen before it to close.
  Future<void> until(WidgetTester tester, Finder finder) async {
    for (var frame = 0; frame < 50 && finder.evaluate().isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await letCloseEnd(tester);
    }
    expect(finder, findsOneWidget);
  }

  /// Opens the camera screen from the home screen, on [controller].
  Future<void> openCamera(WidgetTester tester) async {
    await startApp(tester);
    await tester.tap(find.byKey(const Key('open-camera')));
    await tester.pumpAndSettle();
    expect(
      find.byType(controller == 'bloc' ? BlocCameraScreen : CameraScreen),
      findsOneWidget,
    );
  }

  /// Goes back to the home screen and lets the camera go.
  Future<void> goBack(WidgetTester tester) async {
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pump(platform.disposeTime);
  }

  testWidgets('the home screen shows the last shot', (tester) async {
    await openCamera(tester);
    await until(tester, find.byKey(const Key('shutter')));
    await tester.tap(find.byKey(const Key('shutter')));
    await tester.pump(platform.captureTime);
    await goBack(tester);

    expect(find.byKey(const Key('last-shot')), findsOneWidget);
    expect(platform.openCameras, 0);
  });

  testWidgets('the flash and the switch buttons reach the camera', (
    tester,
  ) async {
    await openCamera(tester);
    await until(tester, find.byIcon(Icons.flash_auto));
    await tester.tap(find.byKey(const Key('flash')));
    await tester.pump();

    expect(find.byIcon(Icons.flash_on), findsOneWidget);
    expect(platform.log, contains('flash #1 always'));
    await tester.tap(find.byKey(const Key('switch')));
    await tester.pump(platform.disposeTime);
    await tester.pump(platform.openTime);

    expect(
      platform.log,
      containsAllInOrder([
        'dispose #1 start',
        'dispose #1 end',
        'create front #2',
        'initialize #2 end',
      ]),
    );
    await goBack(tester);
    expect(platform.openCameras, 0);
  });

  testWidgets('the torch button reaches the camera', (tester) async {
    await openCamera(tester);
    await until(tester, find.byIcon(Icons.flashlight_off));
    await tester.tap(find.byKey(const Key('torch')));
    await tester.pump(platform.torchTime);
    await tester.pump();

    expect(find.byIcon(Icons.flashlight_on), findsOneWidget);
    expect(platform.torchOn(1), isTrue);
    await tester.tap(find.byKey(const Key('torch')));
    await tester.pump();

    expect(find.byIcon(Icons.flashlight_off), findsOneWidget);
    expect(platform.log.last, 'flash #1 auto');
    await goBack(tester);
    expect(platform.openCameras, 0);
  });

  testWidgets('the record button starts and stops a video', (tester) async {
    await openCamera(tester);
    await until(tester, find.byIcon(Icons.videocam));
    await tester.tap(find.byKey(const Key('record')));
    await tester.pump(platform.recordStartTime);
    await tester.pump();

    expect(find.byIcon(Icons.stop), findsOneWidget);
    await tester.tap(find.byKey(const Key('record')));
    await tester.pump(platform.stopTime);
    await tester.pump();

    expect(find.byIcon(Icons.videocam), findsOneWidget);
    await goBack(tester);

    expect(
      platform.log,
      containsAllInOrder(['record #1 start', 'stop #1 start', 'record #1 end']),
    );
    expect(find.byKey(const Key('last-shot')), findsOneWidget);
    expect(platform.openCameras, 0);
  });

  testWidgets('a shot started before leaving reaches home', (tester) async {
    // A picture on the Galaxy takes from 0.5 to 3.9 s, longer than the
    // pop of a route takes to remove the screen.
    platform.captureTime = const Duration(seconds: 1);
    await openCamera(tester);
    await until(tester, find.byKey(const Key('shutter')));
    await tester.tap(find.byKey(const Key('shutter')));
    await tester.pump();
    await goBack(tester);
    await tester.pump(platform.captureTime);
    await tester.pump(platform.disposeTime);

    expect(find.byKey(const Key('last-shot')), findsOneWidget);
    expect(
      platform.log,
      containsAllInOrder(['capture #1 end', 'dispose #1 start']),
    );
    expect(platform.openCameras, 0);
  });

  testWidgets('a recording under way when leaving reaches home', (
    tester,
  ) async {
    await openCamera(tester);
    await until(tester, find.byIcon(Icons.videocam));
    await tester.tap(find.byKey(const Key('record')));
    await tester.pump(platform.recordStartTime);
    await tester.pump();
    expect(find.byIcon(Icons.stop), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pump(platform.stopTime);
    await tester.pump(platform.disposeTime);

    expect(
      platform.log,
      containsAllInOrder([
        'stop #1 start',
        'record #1 end',
        'dispose #1 start',
      ]),
    );
    expect(find.byKey(const Key('last-shot')), findsOneWidget);
    expect(platform.openCameras, 0);
  });

  testWidgets('a new camera screen waits for the old one', (tester) async {
    await openCamera(tester);
    await until(tester, find.byKey(const Key('shutter')));
    await tester.pageBack();
    await tester.pump();
    await tester.tap(find.byKey(const Key('open-camera')));
    await tester.pumpAndSettle();
    await tester.pump(platform.disposeTime);
    await until(tester, find.byKey(const Key('shutter')));

    expect(
      platform.log,
      containsAllInOrder(['dispose #1 end', 'create back #2']),
    );
    expect(platform.openCameras, 1);
    expect(platform.hasPicture(2), isTrue);
    await goBack(tester);
    expect(platform.openCameras, 0);
  });

  testWidgets('leaving while the camera opens', (tester) async {
    // Longer than the pop of a route takes to remove the screen.
    platform.openTime = const Duration(seconds: 1);
    await startApp(tester);
    await tester.tap(find.byKey(const Key('open-camera')));
    await tester.pump();
    // The route is offstage on its first frame, its back button with it.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(platform.log.last, 'initialize #1 start');
    await tester.pump(platform.openTime);
    await tester.pump(platform.disposeTime);

    expect(
      platform.log,
      containsAllInOrder(['initialize #1 end', 'dispose #1 start']),
    );
    expect(platform.log.where((l) => l == 'dispose #1 start'), hasLength(1));
    expect(platform.openCameras, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a device without a camera says so', (tester) async {
    platform.cameras = const [];
    await openCamera(tester);
    await until(tester, find.textContaining('no camera'));

    expect(find.byKey(const Key('shutter')), findsNothing);
    await goBack(tester);
    expect(platform.openCameras, 0);
  });
}

/// What a case puts behind a stop that hangs.
enum _Behind { release, hide }
