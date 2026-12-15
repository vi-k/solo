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
  /// `bare_await` asks about each awaited expression. Of a group written
  /// where it is awaited, `Future.wait([a, b])` or `[a, b].wait`, it asks
  /// about the futures one by one, until an answer is `true`. A group or a
  /// list held in a variable, and a `Future.wait` whose `eagerError` is
  /// anything but the literal `false`, it asks about as the expression that
  /// stands there. It does not ask about an element `?a` of a list.
  ///
  /// `discarded_outcome` asks about a `done` that is a statement of its own,
  /// with [awaited] `false` when nothing awaits it. It does not ask about a
  /// `done` the function returns, `async => await job.done` included, nor in
  /// a body whose context is named `_`: those it reports.
  bool silencesWait(Expression waited, {required bool awaited}) => false;

  /// Whether [member] of a context typed [context] throws the job's
  /// `Cancelled` once the job has accepted one, as `check` and `join` of
  /// `JobContext` do.
  ///
  /// Those of `JobContext` itself the rules know.
  ///
  /// `ctx_in_cleanup` and `catch_without_check` ask about a method called on
  /// the name of a context and about a getter read on it. The member comes
  /// from any package or from an extension, but `Desk(ctx).level`, an
  /// extension applied by its name, is not asked about, and neither is a
  /// method torn off. A getter of the context's own class is asked about
  /// where its property is written too, `ctx.level++` or `ctx.level = 1`; one
  /// of an extension is not.
  ///
  /// In a `try` block `catch_without_check` asks about a getter read as
  /// `ctx.level` alone, not as `ctx..level` or `ctx?.level`. Of the statement
  /// a catch begins with it asks about a getter that is the whole expression
  /// or the value of a variable, not about one inside `ctx.level++` or
  /// `ctx.level = 1`.
  ///
  /// [context] is the type the context has where the member is named,
  /// narrowed by an `is` before it. For a method `catch_without_check` gives
  /// the type the context is declared with instead.
  ///
  /// The answer adds checkpoints, not cleanups: in a function passed to an
  /// `onDispose` that neither async_job nor solo declares, `ctx_in_cleanup`
  /// asks about nothing.
  bool isCheckpoint(Element member, DartType context) => false;

  /// Whether the job that [made] makes runs only once something starts it,
  /// so that it cannot fail before; `null` leaves the answer to the type of
  /// [made], where a `ChildJob` of async_job does.
  ///
  /// `outcome_after_await` asks about the call that makes the job, when the
  /// type of the call is a `Job` or a subtype. A type parameter bounded by
  /// `Job` is not asked about.
  bool? startsLater(Expression made) => null;
}
