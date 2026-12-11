// The zone of a run: its microtasks and timers, played one at a time.

import 'dart:async';
import 'dart:collection';

import 'scenario.dart';

final class NoTimer implements Timer {
  @override
  void cancel() {}
  @override
  bool get isActive => false;
  @override
  int get tick => 0;
}

/// A timer of the run: it never runs by itself, only when the path chooses to
/// make it run out.
final class FakeTimer implements Timer {
  FakeTimer(this.id, this.f);
  final int id;
  final void Function() f;
  Rec? owner;
  bool active = true;
  bool fired = false;
  // It ran out on a job that was still running and not finished by hand.
  bool firedLive = false;
  @override
  void cancel() => active = false;
  @override
  bool get isActive => active;
  @override
  int get tick => fired ? 1 : 0;
  @override
  String toString() => 'deadline of ${owner ?? 't$id'}';
}

final class Sched {
  final queue = ListQueue<void Function()>();
  final zoneErrors = <Object>[];
  final timers = <FakeTimer>[];
  int periodic = 0;
  int ran = 0;

  late final Zone zone = Zone.current.fork(
    specification: ZoneSpecification(
      scheduleMicrotask: (self, parent, zone, f) {
        queue.add(() => zone.runGuarded(f));
      },
      createTimer: (self, parent, zone, duration, f) {
        final t = FakeTimer(timers.length, f);
        timers.add(t);
        return t;
      },
      createPeriodicTimer: (self, parent, zone, duration, f) {
        periodic++;
        return NoTimer();
      },
      handleUncaughtError: (self, parent, zone, error, stackTrace) {
        zoneErrors.add(error);
      },
    ),
  );

  void step() {
    ran++;
    queue.removeFirst()();
  }
}
