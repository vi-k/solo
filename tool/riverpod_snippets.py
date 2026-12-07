#!/usr/bin/env python3
"""Builds runnable scenarios from packages/solo/doc/riverpod.md.

Every snippet is copied byte-identical out of the markdown and wrapped in a
runnable file: fakes above it, a driver below it. The page says what a solo
controller does under a riverpod provider, and what riverpod does around
it; the drivers hold both with `require`, so a riverpod that starts doing
otherwise turns the run red instead of printing something else.

Usage, from the repository root:

    python3 tool/riverpod_snippets.py [workdir]
    python3 tool/riverpod_snippets.py --list

The default workdir is /tmp/riverpod-check. A workdir used before keeps
only the drivers of this run: the script removes the ones its last run
wrote, by the list in bin/v/.written, and stops on a driver it did not
write. It creates one package,
riverpod_check, with a path dependency on packages/solo and an override
on packages/async_job. Then:

    dart pub get
    dart analyze --fatal-infos bin/v
    dart run bin/v/bridge.dart   # and so on

The drivers run on virtual time, under the runner of
tool/adapter_snippets.py and for the reason tool/doc_snippets.py gives.

Blocks are addressed by `subsection_blocks` of tool/doc_blocks.py: section,
`###` subsection and the name a block declares. A first attempt and its
answer declare the same provider, and the subsection tells them apart.

Every `dart` block of the page is built: the script stops if one of them
went into no driver.
"""
import os
import sys

import doc_blocks

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = sys.argv[1] if len(sys.argv) > 1 else '/tmp/riverpod-check'
DOC = os.path.join(REPO, 'packages', 'solo', 'doc', 'riverpod.md')

# The version the page names, resolved at its newest on the SDK of the job.
# solo comes from the tree, and so does the async_job under it: solo in the
# tree can depend on an async_job that is not released yet.
PUBSPEC = """name: riverpod_check
publish_to: none

environment:
  sdk: ^3.10.0

dependencies:
  fake_async: ^1.3.1
  riverpod: ^3.5.0
  solo:
    path: {solo}

dev_dependencies:
  lints: ^5.1.1

dependency_overrides:
  async_job:
    path: {async_job}
""".format(
    solo=os.path.join(REPO, 'packages', 'solo'),
    async_job=os.path.join(REPO, 'packages', 'async_job'),
)

snips = doc_blocks.Blocks(doc_blocks.subsection_blocks(open(DOC).read()))
if ROOT == '--list':
    for key in snips:
        poisoned = dict.__getitem__(snips, key) is doc_blocks.POISONED
        print(key, '(declared twice)' if poisoned else '')
    sys.exit(0)


def replaced(source, old, new, count=1):
    """source with old replaced, failing if old is not there count times."""
    assert source.count(old) == count, f'expected {count}x: {old!r}'
    return source.replace(old, new)


CONTROLLER = 'a-controller-under-a-provider'

HEAD = """import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:riverpod/riverpod.dart';
import 'package:solo/solo.dart';
"""

# The drivers of a controller alone, without riverpod.
SOLO_HEAD = HEAD.replace("import 'package:riverpod/riverpod.dart';\n", '')

# The device of the page: opening it takes 50 ms, closing it is at once.
# `alive` holds the devices opened and not closed, `log` what happened to
# each. The drivers act between those marks, never on one: two events on
# the same millisecond of virtual time run in an order real time would not
# keep. What reaches the zone of a screen is in `zone`.
DEVICE = '''
final alive = <int>{};
final log = <String>[];
final zone = <Object>[];
var _opened = 0;

final class Device {
  Device._(this.id);

  final int id;

  static Future<Device> open() async {
    final device = Device._(++_opened);
    log.add('open ${device.id} start');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    alive.add(device.id);
    log.add('open ${device.id} done');
    return device;
  }

  Future<void> close() async {
    alive.remove(id);
    log.add('close $id');
  }
}

Future<void> delay(int milliseconds) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

/// Runs [screen] in a zone of its own, with a fresh device log. The zone is
/// not awaited -- a guarded body that fails never completes -- and the
/// driver waits on a completer the body completes in `finally`.
Future<void> guarded(Future<void> Function() screen) {
  log.clear();
  _opened = 0;
  final ended = Completer<void>();
  runZonedGuarded(() async {
    try {
      await screen();
    } finally {
      ended.complete();
    }
  }, (error, _) => zone.add(error));
  return ended.future;
}
'''

# The `main` of every driver; the driver itself is `scenario`. The same
# runner as in tool/adapter_snippets.py, which says why the clock is
# elapsed from outside the fake zone.
RUNNER = '''
Future<void> main() async {
  Object? failure;
  StackTrace? failureTrace;
  var ended = false;
  final clock = FakeAsync()
    ..run((clock) {
      Future<void>.sync(scenario).then<void>(
        (_) {
          ended = true;
        },
        onError: (Object error, StackTrace stackTrace) {
          failure = error;
          failureTrace = stackTrace;
          ended = true;
        },
      );
    });
  while (!ended) {
    clock.flushMicrotasks();
    await Future<void>.delayed(Duration.zero);
    if (ended || clock.microtaskCount > 0) {
      continue;
    }
    if (clock.elapsed > const Duration(minutes: 10)) {
      throw StateError('the scenario did not end in ten of its minutes');
    }
    clock.elapse(const Duration(milliseconds: 1));
  }
  if (failure != null) {
    Error.throwWithStackTrace(failure!, failureTrace!);
  }
}
'''

# A screen that opens the camera and leaves `milliseconds` in, watching
# the state the way the page says. It prints the outcome of the opening,
# the states the screen saw and the device log.
SCREEN = '''
String shown(CameraState state) => switch (state) {
  Ready(:final device) => 'Ready(${device.id})',
  _ => '${state.runtimeType}',
};

int rebuilds = 0;
// The devices open when the screen leaves, and after the provider is gone
// but before the container is.
Set<int> aliveAtLeave = {};
Set<int> aliveBeforeDispose = {};

Future<Outcome<void>?> leave(int milliseconds) async {
  final seen = <String>[];
  Job<void>? opened;
  rebuilds = 0;
  await guarded(() async {
    final container = ProviderContainer();
    final screen = container.listen(
      camera.select((camera) => camera.currentState),
      (_, state) => seen.add(shown(state)),
      fireImmediately: true,
    );
    // A widget that takes the controller to build from it with SoloBuilder,
    // the way the page says.
    final builder = container.listen(
      camera.select((camera) => camera),
      (_, _) => rebuilds++,
    );
    opened = container.read(camera).open();
    await delay(milliseconds);
    print('screen left at $milliseconds ms');
    aliveAtLeave = {...alive};
    builder.close();
    screen.close();
    await delay(200);
    aliveBeforeDispose = {...alive};
    container.dispose();
  });
  print('outcome: ${opened?.outcome}');
  print('states: ${seen.join(', ')}');
  print('device: ${log.join(', ')}');
  return opened?.outcome;
}
'''

STATES = snips[f'{CONTROLLER}/CameraState']
assert STATES is snips[f'{CONTROLLER}/Ready']
CAMERA = snips[f'{CONTROLLER}/Camera']

ANSWER = snips[f'{CONTROLLER}/removing-the-listener/'
               'final-camera-provider-autodisp']

FILES = {}

# ------------------------------------------------------------- controller
# The screen leaves 10 ms in, while the device opens. Without removeListener
# the controller publishes Closed to a provider already disposed.
FILES['bridge_first'] = (
    HEAD + STATES + CAMERA
    + snips[f'{CONTROLLER}/the-first-attempt/'
            'the-first-attempt-the-controll']
    + DEVICE + SCREEN + '''
Future<void> scenario() async {
  await leave(10);
  require(zone.length == 1, 'one error reaches the zone: $zone');
  final error = '${zone.single}';
  require(
    error.startsWith('Cannot use the Ref of'),
    'the listener calls a disposed Ref: $error',
  );
  // The first sentence, without the provider's hash: it changes per run.
  final sentence = error.substring(0, error.indexOf('.') + 1);
  print('zone: ${sentence.replaceFirst(RegExp('#[0-9a-f]+'), '')}');
}
''' + RUNNER)

FILES['bridge'] = (
    HEAD + STATES + CAMERA + ANSWER + DEVICE + SCREEN + '''
Future<void> scenario() async {
  final outcome = await leave(10);
  require(zone.isEmpty, 'nothing reaches the zone: $zone');
  print('zone: nothing');
  require(outcome is Cancelled, 'the closing cancels the opening: $outcome');
  require(alive.isEmpty, 'the device opened late is closed: $alive');
  require(rebuilds == 0, 'the widget with SoloBuilder is not rebuilt: '
      '$rebuilds');
  final late = await leave(80);
  require(late is Done, 'the opening was over: $late');
  require(
    aliveAtLeave.length == 1,
    'the device in Ready is open while the screen shows it: $aliveAtLeave',
  );
  require(
    aliveBeforeDispose.isEmpty,
    'the provider going closes the device: $aliveBeforeDispose',
  );
  require(alive.isEmpty, 'onClose closes the open device: $alive');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');
}
''' + RUNNER)

# ------------------------------------------------------- what you take on
# What the page says of `ctx.join` in the camera: it waits for the opening
# even when the job is cancelled meanwhile. A `close()` 10 ms in returns
# with the device opened and closed again; under `ctx.abandonable` it would
# return at once and the device would open after it.
JOIN = '''
Future<void> scenario() async {
  var closed = '';
  Job<void>? opened;
  await guarded(() async {
    final controller = Camera();
    opened = controller.open();
    await delay(10);
    await controller.close();
    closed = log.join(', ');
  });
  require(
    closed == 'open 1 start, open 1 done, close 1',
    'close() waits for the opening: $closed',
  );
  require(opened?.outcome is Cancelled, 'the closing cancels the opening');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');

  // A second open() on a camera already open: the device in Ready must not
  // be lost to it.
  log.clear();
  Job<void>? again;
  await guarded(() async {
    final controller = Camera();
    await controller.open().done;
    again = controller.open();
    await again!.done;
    await controller.close();
  });
  require(
    again?.outcome is Cancelled,
    'an open camera is not opened again: ${again?.outcome}',
  );
  require(alive.isEmpty, 'no device is left open: $alive, $log');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');
}
'''

FILES['camera_join'] = (
    SOLO_HEAD + STATES + CAMERA + DEVICE + JOIN + RUNNER)

# The camera with onClose under its provider, as the page leaves it.
CLOSING = HEAD + STATES + CAMERA + ANSWER

# A read with no listener: the provider makes the controller and disposes
# of it before the opening is over, and the opening ends cancelled.
FILES['cost_read'] = CLOSING + DEVICE + '''
Future<void> scenario() async {
  Job<void>? opened;
  await guarded(() async {
    final container = ProviderContainer();
    opened = container.read(camera).open();
    await delay(200);
    container.dispose();
  });
  final outcome = opened?.outcome;
  print('read without a listener');
  print('outcome: $outcome');
  print('device: ${log.join(', ')}');
  require(outcome is Cancelled, 'the controller closed at once: $outcome');
  require(alive.isEmpty, 'the device opened late is closed: $alive');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');

  // The disposal waits for the event loop: a listener that comes in the
  // same turn as the read keeps the controller, and the opening ends Done.
  Job<void>? kept;
  await guarded(() async {
    final container = ProviderContainer();
    kept = container.read(camera).open();
    final screen = container.listen(camera, (_, _) {});
    await delay(200);
    screen.close();
    await delay(200);
    container.dispose();
  });
  require(
    kept?.outcome is Done,
    'a listener in the same turn keeps the controller: ${kept?.outcome}',
  );
  require(alive.isEmpty, 'onClose closes the device: $alive');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');
}
''' + RUNNER

# The screen stays; the camera is open, and the provider is invalidated.
FILES['cost_invalidate'] = CLOSING + DEVICE + '''
String shown(CameraState state) => switch (state) {
  Ready(:final device) => 'Ready(${device.id})',
  _ => '${state.runtimeType}',
};

Future<void> scenario() async {
  final seen = <String>[];
  late Camera first;
  late Camera second;
  await guarded(() async {
    final container = ProviderContainer();
    final screen = container.listen(
      camera.select((camera) => camera.currentState),
      (_, state) => seen.add(shown(state)),
      fireImmediately: true,
    );
    first = container.read(camera);
    unawaited(first.open().done);
    await delay(80);
    print('camera invalidated');
    container.invalidate(camera);
    await delay(200);
    second = container.read(camera);
    screen.close();
    await delay(200);
    container.dispose();
  });
  print('states: ${seen.join(', ')}');
  print('device: ${log.join(', ')}');
  print('the first controller finished: ${first.isFinished}');
  require(first.isFinished, 'invalidate closes the controller');
  require(!identical(first, second), 'the provider made a new controller');
  require(seen.last == 'Closed', 'the screen sees the new one: $seen');
  require(alive.isEmpty, 'onClose closes the device: $alive');
  require(zone.isEmpty, 'nothing reaches the zone: $zone');
}
''' + RUNNER

unbuilt = snips.unbuilt()
assert not unbuilt, f'blocks of the page no driver builds: {unbuilt}'

d = f'{ROOT}/riverpod_check/bin/v'
os.makedirs(d, exist_ok=True)
# A driver the page no longer has would still run from a workdir used
# before. The script removes the drivers its last run wrote, by the list it
# kept, and refuses a driver it did not write: that one is not its to delete.
written = f'{d}/.written'
before = open(written).read().split() if os.path.exists(written) else []
for name in before:
    if name not in FILES and os.path.exists(f'{d}/{name}.dart'):
        os.remove(f'{d}/{name}.dart')
strangers = sorted(
    name for name in os.listdir(d)
    if name.endswith('.dart') and name[:-len('.dart')] not in FILES)
if strangers:
    sys.exit(f'{d} holds drivers this script did not write: {strangers}; '
             'give it an empty workdir')
for key, body in FILES.items():
    open(f'{d}/{key}.dart', 'w').write(body)
open(written, 'w').write('\n'.join(FILES) + '\n')

open(f'{ROOT}/riverpod_check/pubspec.yaml', 'w').write(PUBSPEC)
# The rules of solo itself: a fragment that passes here would pass inside
# the package.
with open(os.path.join(REPO, 'packages', 'solo',
                       'analysis_options.yaml')) as rules:
    open(f'{ROOT}/riverpod_check/analysis_options.yaml', 'w').write(
        rules.read())
print('wrote', len(FILES), 'files under', ROOT)
