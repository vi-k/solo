/// The API for an analyzer plugin built on top of async_job_lints.
///
/// A plugin that wants the rules of async_job_lints under its own name calls
/// [registerAsyncJobLints] from its `register`, tells the rules what it knows
/// of its package by a [PluginOnTop], and may reuse the recognizers exported
/// here for rules of its own. This library is not meant for the code
/// a plugin checks. It follows semver with the package.
library;

import 'package:analysis_server_plugin/registry.dart';

import 'src/fixes/add_check.dart';
import 'src/fixes/release_on_the_call.dart';
import 'src/plugin_on_top.dart';
import 'src/rules/async_on_cancel.dart';
import 'src/rules/bare_await.dart';
import 'src/rules/catch_without_check.dart';
import 'src/rules/ctx_in_cleanup.dart';
import 'src/rules/discarded_outcome.dart';
import 'src/rules/outcome_after_await.dart';
import 'src/rules/release_on_the_call.dart';
import 'src/rules/sync_fake_async.dart';

export 'src/context.dart'
    show
        bodyContextAround,
        callsOn,
        cleanupContext,
        contextNamed,
        finalLocalValue,
        firstPositional,
        functionOf,
        isDartCoreClass,
        isFromJobPackages,
        isJobContext,
        isTypeFrom,
        jobContextOf,
        jobContextOfMethod,
        namedValue,
        returnedValues,
        waitedTogether,
        waitingContext;
export 'src/plugin_on_top.dart' show PluginOnTop;

/// Registers the rules of async_job_lints and their quick fixes in
/// [registry].
///
/// [onTop] answers the rules where an answer takes the knowledge of the
/// package the calling plugin is written for; without it the rules know
/// async_job alone.
void registerAsyncJobLints(
  PluginRegistry registry, {
  PluginOnTop onTop = const PluginOnTop(),
}) {
  registry
    ..registerWarningRule(CtxInCleanup(onTop: onTop))
    ..registerWarningRule(DiscardedOutcome(onTop: onTop))
    ..registerWarningRule(OutcomeAfterAwait(onTop: onTop))
    ..registerWarningRule(ReleaseOnTheCall())
    ..registerFixForRule(ReleaseOnTheCall.code, PassReleaseToCall.new)
    ..registerWarningRule(SyncFakeAsync())
    ..registerLintRule(AsyncOnCancel())
    ..registerLintRule(CatchWithoutCheck(onTop: onTop))
    ..registerFixForRule(CatchWithoutCheck.code, AddCheck.new)
    ..registerLintRule(BareAwait(onTop: onTop));
}
