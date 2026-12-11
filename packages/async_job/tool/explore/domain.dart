// The domain of the explorer: a job and a context the way an engine makes
// them.

import 'dart:async';

import 'package:async_job/engine.dart';

/// A job of the core the way an engine makes one, with a deadline if asked.
final class XJob extends JobBase<Object?> implements ChildJob<Object?> {
  XJob(
    this._body,
    this._onStarted,
    this._rule, {
    super.observer,
    super.timeout,
  });
  final Future<Object?> Function(JobContext ctx) _body;
  final void Function() _onStarted;
  final void Function() _rule;

  @override
  void started() => _onStarted();

  void launch() => start();

  void drop(Outcome<Object?> outcome) => finish(outcome);

  @override
  JobContextBase createContext() => XContext(this, _rule);

  @override
  Future<Object?> execute(covariant XContext ctx) => _body(ctx);
}

/// The context of a domain with one rule: once the scenario closes it, every
/// checkpoint refuses.
final class XContext extends JobContextBase {
  XContext(super.owner, this._rule);
  final void Function() _rule;

  @override
  void check() {
    super.check();
    _rule();
  }
}
