import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_solo_camera_example/camera_bloc.dart';
import 'package:flutter_solo_camera_example/camera_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/camera_cases.dart';
import 'support/fake_camera_platform.dart';

/// Drives a [CameraBloc] through the cases of the camera screen.
final class BlocDriver implements CameraDriver {
  BlocDriver(
    void Function(XFile file) onCaptured, {
    void Function(Object error)? onUnanswered,
  }) : bloc = onUnanswered == null
           ? CameraBloc(onCaptured: onCaptured)
           // The handlers run in the zone the bloc is made in, and an error
           // of a handler goes on to that zone.
           : runZonedGuarded(
               () => CameraBloc(onCaptured: onCaptured),
               (error, stackTrace) => onUnanswered(error),
             )!;

  final CameraBloc bloc;

  @override
  CameraState get currentState => bloc.state;

  @override
  Widget get view =>
      BlocProvider.value(value: bloc, child: const BlocCameraView());

  @override
  void open() => bloc.add(const OpenCamera());

  @override
  void takePicture() => bloc.add(const TakePicture());

  @override
  void cycleFlash() => bloc.add(const CycleFlash());

  @override
  void toggleTorch() => bloc.add(const ToggleTorch());

  @override
  void switchCamera() => bloc.add(const SwitchCamera());

  @override
  void startRecording() => bloc.add(const StartRecording());

  @override
  void stopRecording() => bloc.add(const StopRecording());

  @override
  Future<void> release() async {
    await bloc.release();
    await bloc.close();
  }

  @override
  Future<void> close() => bloc.close();

  /// The bloc runs the event of the release to its end before it closes.
  @override
  Matcher get releaseCutByClose => isNull;

  /// The close waits for the handler of the opening: `sequential()` holds
  /// the stream of events paused while a handler runs, and the close of
  /// the bloc waits for that stream to close. The camera the handler
  /// opened is in the state.
  @override
  Matcher get closeDuringOpening => isA<Ready>();
}

void main() {
  group('the camera screen', () => controllerCases(BlocDriver.new));
  group('the app', () => appCases('bloc'));

  testWidgets('an event after close changes nothing', (tester) async {
    final platform = FakeCameraPlatform();
    CameraPlatform.instance = platform;
    final bloc = CameraBloc(onCaptured: (file) {})..add(const OpenCamera());
    await tester.pump(platform.openTime);
    // Closed without a release, as after a release that failed: the camera
    // is still there, and the state the bloc stops at stays.
    unawaited(bloc.close());
    await tester.pump();
    platform.failFromOutside(1, 'camera error');
    await tester.pump();
    await tester.pump();

    expect(bloc.state, isA<Ready>());
    expect(tester.takeException(), isNull);
    final camera = (bloc.state as Ready).camera;
    final released = camera.dispose();
    await tester.pump(platform.disposeTime);
    await released;
  });

  for (final (name, during) in [
    ('the opening', <CameraCommand>[const OpenCamera()]),
    (
      'a resume',
      <CameraCommand>[const OpenCamera(), const Suspend(), const Resume()],
    ),
  ]) {
    testWidgets(
      'a camera error after a close during $name reaches neither the zone nor the bloc',
      (tester) async {
        final platform = FakeCameraPlatform();
        CameraPlatform.instance = platform;
        final errors = <Object>[];
        final bloc = runZonedGuarded(
          () => CameraBloc(onCaptured: (file) {}),
          (error, stackTrace) => errors.add(error),
        )!;
        for (final event in during.take(during.length - 1)) {
          bloc.add(event);
          await tester.pump(platform.openTime);
          await tester.pump(platform.disposeTime);
        }
        bloc.add(during.last);
        await tester.pump(platform.openTime ~/ 2);
        // Closed without a release, as after a release that failed: the
        // handler under way still opens the camera.
        final closed = bloc.close();
        await tester.pump(platform.openTime);
        await letCloseEnd(tester);
        await closed;
        expect(bloc.state, isA<Ready>());
        final camera = (bloc.state as Ready).camera;
        platform.failFromOutside(camera.cameraId, 'camera error');
        await tester.pump();
        await tester.pump();

        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);
        final released = camera.dispose();
        await tester.pump(platform.disposeTime);
        await released;
      },
    );
  }

  testWidgets('a loss in the queue at close leaves the camera to the owner', (
    tester,
  ) async {
    final platform = FakeCameraPlatform();
    CameraPlatform.instance = platform;
    final errors = <Object>[];
    final bloc = runZonedGuarded(
      () => CameraBloc(onCaptured: (file) {}),
      (error, stackTrace) => errors.add(error),
    )!..add(const OpenCamera());
    await tester.pump(platform.openTime);
    // The platform's error is in the queue of the bloc when the owner closes
    // it without a release, as after a release that failed.
    bloc.add(const CameraLost('camera error'));
    final closed = bloc.close();
    await tester.pump();
    await letCloseEnd(tester);
    await closed;

    expect(errors, isEmpty);
    expect(bloc.state, isA<Ready>());
    final camera = (bloc.state as Ready).camera;
    final released = camera.dispose();
    await tester.pump(platform.disposeTime);
    await released;
  });
}
