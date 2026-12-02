import 'package:async_job/async_job.dart';
import 'package:meta/meta.dart';

import 'solo.dart' show SoloLaneId;

/// What a job the controller is waiting for is doing, as far as the
/// engine knows.
enum SoloPhase {
  /// The body has not come back yet, whatever it is waiting on: a checkpoint of
  /// its context, a bare `await`, an external call.
  ///
  /// The engine knows the body is still out, not what holds it.
  body,

  /// The body is over and the job is waiting for its children.
  children,

  /// The body and its children are over: the job is releasing what the
  /// body opened, and then it ends.
  cleanup,
}

/// What is holding the controller right now: a snapshot for whoever is
/// looking at a `close` that has not come back, taken by `pending`.
///
/// One of four, and a `switch` over them is exhaustive:
///
/// * [SoloPendingJob] — a job the controller is waiting for: its body,
///   its children or its cleanup;
/// * [SoloPendingQueue] — queued jobs that hold the controller: what a
///   drain has still to run, or the jobs of a pool that wait for a place;
/// * [SoloPendingLanes] — those two for each busy lane and pool;
/// * [SoloPendingStream] — the engine has closed, and the stream of
///   `SoloStream` waits for a subscription to take its done event.
///
/// ```dart
/// final line = switch (controller.pending) {
///   SoloPendingJob(:final job, :final phase) => '${job.key} in $phase',
///   SoloPendingQueue(:final jobs) => '${jobs.length} queued',
///   SoloPendingLanes(:final lanes) => '${lanes.length} lanes',
///   SoloPendingStream() => 'a subscriber',
///   null => 'nothing',
/// };
/// ```
///
/// Every one of them prints as `SoloPending(...)`: a log line is read by
/// eye, and the name of the variant adds nothing to it. Printing never
/// throws: a key whose `toString` throws, a `describe` that does, or a
/// cancellation whose reason does, is printed as a mark,
/// `[<key threw StateError>]`, the way a job prints itself, and the error
/// goes nowhere — the snapshot is read where something already went wrong,
/// and the line must not take its place.
@immutable
sealed class SoloPending {
  /// Lets the variants be constant.
  const SoloPending();
}

/// A job the controller is waiting for, and what it is doing as far as the
/// engine knows.
///
/// It says what the engine knows and stops there. A long cancellation
/// does not prove a forgotten `JobContext.abandonable`: the same wait happens
/// while a resource is being released or inside a section the body asked
/// not to be interrupted in, and it happens for reasons outside the
/// engine altogether.
final class SoloPendingJob extends SoloPending {
  /// The job the controller is waiting for.
  final Job<Object?> job;

  /// What that job is doing.
  final SoloPhase phase;

  /// The cancellation the job is marked with, or `null` — either nobody
  /// asked, or an open section is holding one back; see
  /// [heldCancellation].
  final Cancelled? cancellation;

  /// The cancellation an open `JobContext.uncancellable` section is holding
  /// back, or `null`.
  ///
  /// The job is not marked with it until the section closes, so
  /// [cancellation] is `null` meanwhile. A rule of the job is not held: it
  /// marks the job at once, and the cancellation held until then is dropped,
  /// so this goes back to `null`.
  final Cancelled? heldCancellation;

  /// How many children the job is still waiting for.
  final int children;

  /// Whether a `JobContext.uncancellable` section is open.
  ///
  /// A cancellation that arrives now is held until it closes; an open section
  /// alone does not mean one has, and [heldCancellation] is what says so.
  final bool inUncancellableSection;

  /// Whether the job accepts a cancellation it may refuse, as it was
  /// created.
  ///
  /// One created with `cancellable: false` turns every such cancellation
  /// down.
  final bool cancellable;

  /// Whether `close` has been called on the controller.
  final bool closing;

  /// Whether that `close` is a drain: the job is not asked to stop, it
  /// runs to its end by the usual rules, and the queue behind it runs
  /// next.
  ///
  /// [closing] is true as well.
  final bool draining;

  /// The jobs queued behind this one, in queue order, within its lane for a
  /// `SoloLanes` and within its key for a pool: none of them starts before
  /// this one is over.
  ///
  /// Taken when the snapshot is: the queue moving on does not change it.
  ///
  /// A body that calls a method of its own controller, or of its own lane,
  /// and awaits the job that comes back waits for one of these: that job
  /// waits for the slot the body is holding, and neither moves until `close`
  /// or `cancelAll` cancels both; a drain waits for them for good. The
  /// snapshot names them side by side.
  ///
  /// In a pool the jobs of other keys and those with none are not here: they
  /// wait for a place rather than for this job, and a [SoloPendingQueue] of
  /// the pool names them when they hold the controller.
  final List<Job<Object?>> queued;

  /// Creates a snapshot; the engine makes these, a domain reads them.
  const SoloPendingJob({
    required this.job,
    required this.phase,
    required this.cancellation,
    required this.heldCancellation,
    required this.children,
    required this.inUncancellableSection,
    required this.cancellable,
    required this.closing,
    required this.draining,
    this.queued = const [],
  });

  /// Whether a cancellation is on this job and waiting to land: it is
  /// marked with [cancellation], or an open section holds
  /// [heldCancellation].
  ///
  /// Not the same as "somebody asked". A job created with `cancellable: false`
  /// turns a rejectable cancellation down instead of keeping it, so nothing is
  /// pending on it however many times it was asked — [cancellable] is the half
  /// of that story the engine can tell.
  bool get cancellationPending =>
      cancellation != null || heldCancellation != null;

  @override
  String toString() {
    final what = switch (phase) {
      SoloPhase.body => 'in its body',
      SoloPhase.children => 'waiting for $children children',
      SoloPhase.cleanup => 'in its cleanup',
    };
    final notes = [
      if (draining) 'draining' else if (closing) 'closing',
      if (cancellation case final cancellation?)
        'cancelled by ${_part('cancellation', () => '$cancellation')}',
      if (heldCancellation case final held?)
        'holding ${_part('cancellation', () => '$held')} back'
      else if (inUncancellableSection)
        'in an uncancellable section',
      if (!cancellable) 'created cancellable: false',
      if (queued.isNotEmpty)
        '${queued.length} queued: ${queued.map(_name).join(', ')}',
    ];

    return 'SoloPending(${_name(job)} $what${notes.isEmpty ? '' : ', '
              '${notes.join(', ')}'})';
  }
}

/// Queued jobs that hold the controller: what a drain has still to run, the
/// jobs of a pool that wait for a place, or those a cancelling close waits
/// for while another call ends them.
///
/// A drain makes one in a `Solo` and in a lane, once no job runs: the queue
/// it has still to run holds the `close`. Without `close` a queued
/// group waiting for its window holds nothing — the controller is idle, and
/// `Solo.pending` is `null` — and a plain `close` drops the queue at once.
///
/// A pool of a `SoloLanes` makes one without a drain as well, when
/// every place is taken: its [jobs] wait for a place, and it prints as
/// `SoloPending(waiting for a place, ...)`. In a drain a pool makes one
/// beside its running jobs, for the queued jobs whose key none of them
/// holds.
///
/// A cancelling close makes one too, once no job runs, of the queued jobs it
/// took while another call was ending them: a `close` from the finish handler
/// of a job `cancelAll` removes finds the rest of the queue `cancelAll`'s.
/// That call ends them, the close waits for it, and this prints as
/// `SoloPending(closing, 1 queued, ended by another call: ...)`.
///
/// Once a microtask has passed with no job running, every job in [jobs] is
/// a group of `collect` or `accumulate` its timing still holds back: the
/// engine goes past such a group to a ready job behind it, and starts that
/// one. In a pool of a `SoloLanes` the order of a key holds instead: a group
/// waiting for its window keeps the jobs of its own key behind it. A ready
/// job is seen here only synchronously — right after
/// `close(mode: SoloCloseMode.drain)`, or from a hook before the engine
/// comes back to the queue. In a pool whose every place is taken, the jobs
/// here wait for a place as well, ready or not.
final class SoloPendingQueue extends SoloPending {
  /// The jobs a drain has still to run, those of a pool that wait for a
  /// place, or those a cancelling close waits for, in queue order.
  ///
  /// Taken when the snapshot is: the queue moving on does not change it.
  ///
  /// A job whose start rules are being asked right now is first: it is off
  /// the queue and not started yet, so a rule that closes the controller
  /// with a drain and reads this finds its own job. A job its rules have
  /// ended, turned down or cancelled, is not in here: the drain will never
  /// run it.
  final List<Job<Object?>> jobs;

  /// Creates a snapshot; the engine makes these, a domain reads them.
  const SoloPendingQueue(this.jobs);

  @override
  String toString() =>
      'SoloPending(draining, ${jobs.length} queued: '
      '${jobs.map(_name).join(', ')})';
}

/// The queued jobs of a pool whose every place is taken, with no drain:
/// a [SoloPendingQueue] that does not say "draining".
final class _SoloPendingPlaces extends SoloPendingQueue {
  const _SoloPendingPlaces(super.jobs);

  @override
  String toString() =>
      'SoloPending(waiting for a place, ${jobs.length} queued: '
      '${jobs.map(_name).join(', ')})';
}

/// The queued jobs of a pool whose every place is taken, outside a drain;
/// the engine makes these, and the library does not export it.
@internal
SoloPendingQueue soloPendingPlaces(List<Job<Object?>> jobs) =>
    _SoloPendingPlaces(jobs);

/// The queued jobs a cancelling close took while another call had them, and
/// waits for: a [SoloPendingQueue] that does not say "draining".
final class _SoloPendingHeld extends SoloPendingQueue {
  const _SoloPendingHeld(super.jobs);

  @override
  String toString() =>
      'SoloPending(closing, ${jobs.length} queued, ended by another call: '
      '${jobs.map(_name).join(', ')})';
}

/// The queued jobs a cancelling close waits for while another call ends
/// them; the engine makes these, and the library does not export it.
@internal
SoloPendingQueue soloPendingHeld(List<Job<Object?>> jobs) =>
    _SoloPendingHeld(jobs);

/// What is holding a `SoloLanes`: the snapshot of each lane and pool that
/// holds it.
///
/// A lane says what a `Solo` would: [SoloPendingJob] for its running job,
/// [SoloPendingQueue] for what a drain has still to run in it. A pool has
/// as many entries as it has running jobs, a [SoloPendingJob] each in the
/// order they started, and one [SoloPendingQueue] after them for its queued
/// jobs whose key none of them holds, in a drain or while every place is
/// taken. Only the lanes and pools that hold the controller are listed, so
/// one busy lane of three is still this, with one entry, and no busy lane
/// is `null`, not an empty list.
///
/// A job whose start rules are being asked is off the queue and not started
/// yet, and it comes first in the [SoloPendingQueue] of its lane or pool, as
/// [SoloPendingQueue.jobs] says.
///
/// It prints as the others do, `SoloPending(...)`, with the name and the
/// snapshot of each lane inside: `SoloPending(a: SoloPending(...), ...)`.
final class SoloPendingLanes extends SoloPending {
  /// Each lane that holds the controller and its snapshot, in the order the
  /// lanes were declared.
  ///
  /// A pool stands where it was declared, with as many entries of its `id`
  /// as it has running jobs, and one more when its queue holds the
  /// controller: several entries may name one pool.
  ///
  /// Taken when the snapshot is: the lanes moving on do not change it.
  final List<SoloPendingLane> lanes;

  /// Creates a snapshot; the engine makes these, a domain reads them.
  const SoloPendingLanes(this.lanes);

  @override
  String toString() => 'SoloPending(${lanes.join(', ')})';
}

/// One lane of a [SoloPendingLanes]: the lane and what holds it.
///
/// A class and not a record, so that a later release can tell more about
/// a lane without breaking the code that reads this.
@immutable
final class SoloPendingLane {
  /// The lane or pool that holds the controller.
  final SoloLaneId lane;

  /// What holds the lane: a [SoloPendingJob] for its running job, or a
  /// [SoloPendingQueue] for what a drain has still to run in it, and
  /// nothing else.
  ///
  /// A pool gives one entry for each of its running jobs, a
  /// [SoloPendingJob], and one for its queue, a [SoloPendingQueue] of the
  /// jobs that wait for a place or for the drain; each of these names the
  /// pool.
  ///
  /// The type is the wider [SoloPending], so a `switch` over it that names
  /// only those two needs a `_` branch for the rest, which never comes.
  final SoloPending pending;

  /// Creates an entry; the engine makes these, a domain reads them.
  const SoloPendingLane(this.lane, this.pending);

  @override
  String toString() => '${lane.name}: $pending';
}

/// The engine has closed, and the stream of `SoloStream` waits for a
/// subscription to take its done event: one left paused holds `close`
/// until it is resumed or cancelled.
///
/// A broadcast stream says neither how many subscriptions it has nor which
/// of them is paused, so this says only that the stream is waiting.
final class SoloPendingStream extends SoloPending {
  /// Creates the snapshot; the engine makes it, a domain reads it.
  const SoloPendingStream();

  @override
  String toString() =>
      'SoloPending(stream: a subscription has not taken its done event)';
}

String _name(Job<Object?> job) {
  // `[null]` read as a broken line exactly where the snapshot is read: a
  // close that hangs on a job made without a key.
  final key = _part('key', () => job.key == null ? 'no key' : '${job.key}');
  final description = _part('describe', job.describe);
  return description.isEmpty ? '[$key]' : '[$key: $description]';
}

/// What [print] prints, or a mark when it throws.
String _part(String what, String Function() print) {
  try {
    return print();
  } on Object catch (error) {
    return '<$what threw ${_typeOf(error)}>';
  }
}

/// The type of [error] for a mark, or a word when even that throws: a
/// `runtimeType` is a getter like any other.
String _typeOf(Object error) {
  try {
    return '${error.runtimeType}';
  } on Object {
    return 'an error';
  }
}
