import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// What a plugin built on top of async_job_lints tells the core rules about
/// the package it knows.
///
/// The core rules know async_job alone. Where an answer takes the knowledge
/// of another package, they ask here, and each answer of this class is the
/// one the core rules give by themselves. A plugin extends the class,
/// overrides what it knows better and hands an instance to
/// `registerAsyncJobLints`.
base class PluginOnTop {
  /// Creates the answers of the core rules themselves.
  const PluginOnTop();

  /// Whether the core rules keep quiet on the wait for [waited] in a job
  /// body.
  ///
  /// `bare_await` asks about each awaited expression, and about each future
  /// waited for together with others; `discarded_outcome` asks about a
  /// dropped `done`, with [awaited] `false` when nothing awaits it.
  bool silencesWait(Expression waited, {required bool awaited}) => false;

  /// Whether [member] of a context typed [context] throws the job's
  /// `Cancelled` once the job has accepted one, as `check` and `join` of
  /// `JobContext` do.
  ///
  /// `ctx_in_cleanup` and `catch_without_check` ask about a method called on
  /// a context and about a getter read on it, declared in any package, an
  /// extension included; never about a method torn off. The checkpoints of
  /// `JobContext` itself they know.
  bool isCheckpoint(Element member, DartType context) => false;

  /// Whether the job that [made] makes runs only once something starts it,
  /// so that it cannot fail before; `null` leaves the answer to the type of
  /// [made], where a `ChildJob` of async_job does.
  ///
  /// `outcome_after_await` asks about the call that makes the job.
  bool? startsLater(Expression made) => null;
}
