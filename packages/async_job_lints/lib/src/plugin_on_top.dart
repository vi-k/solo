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
  /// `bare_await` asks about each awaited expression. Of a group,
  /// `Future.wait([a, b])` or `[a, b].wait`, written where it is awaited or
  /// held in a final variable of the body as `waitedTogether` takes it, it
  /// asks about the futures one by one, until an answer is `true`; of an
  /// element `?a` of a list it asks about `a`. A `Future.wait` whose
  /// `eagerError` is anything but `false`, the literal or a constant, and a
  /// group `waitedTogether` does not take apart, it asks about as the
  /// expression that stands there.
  ///
  /// `discarded_outcome` asks about a `done` that is a statement of its own
  /// where the nearest context around is named, with [awaited] `false` when
  /// nothing awaits it; where that context is `_`, and for a `done` a body
  /// returns, it asks [silencesOutcome].
  bool silencesWait(Expression waited, {required bool awaited}) => false;

  /// Whether `discarded_outcome` keeps quiet on the `done` [waited] that a
  /// job body drops where the body does not name its context, or that a
  /// body, a cleanup or an action written right in a waiting call returns,
  /// because the plugin reports the wait itself.
  ///
  /// The rule asks about a `done` that is a statement of its own where the
  /// nearest context around is `_`, with [awaited] `false` when nothing awaits
  /// it: in a local function without a context of its own, the context of the
  /// body around counts.
  ///
  /// It asks too about a `done` a body returns, `async => job.done` or
  /// `async => await job.done`, with [awaited] `true`: the job awaits what its
  /// body returns and what a cleanup written right there returns,
  /// `ctx.onDispose(() => job.done)`, and so about a `done` the action of a
  /// waiting call written right there returns, `ctx.join(() => job.done)`,
  /// also where the outcome the call hands back is dropped or returned,
  /// through nested waiting calls too. A `done` that another function
  /// returns, a local one in a body or an action given by its name included,
  /// is not asked about. By default the answer is [silencesWait]'s.
  bool silencesOutcome(Expression waited, {required bool awaited}) =>
      silencesWait(waited, awaited: awaited);

  /// Whether [member] of a context typed [context] throws the job's
  /// `Cancelled` once the job has accepted one, as `check` and `join` of
  /// `JobContext` do, which the rules know.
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
  /// `ctx.level`, `ctx..level` or `ctx?.level`, but not about a property a
  /// cascade or `?.` only writes, `ctx..level = 1`. Of the statement a catch
  /// begins with it asks about a getter that is the whole expression or the
  /// value of a variable, and one the statement reads to write it,
  /// `ctx.level++` or `ctx.level += 1`; not about one only written,
  /// `ctx.level = 1`, nor about a read to write in the value of a `late`
  /// variable.
  ///
  /// [context] is the type the context has where the member is named,
  /// narrowed by an `is` before it. For a method `catch_without_check` gives
  /// the type the context is declared with instead.
  ///
  /// The answer adds checkpoints, not cleanups: a cleanup is a function
  /// passed to a cleanup member of `JobContext`, such as `onDispose`, also
  /// one a context of the user's own declares again, and nothing else.
  bool isCheckpoint(Element member, DartType context) => false;

  /// Whether the job that [made] makes runs only once something starts it,
  /// so that it cannot fail before; `null` leaves the answer to the type of
  /// [made], where a `ChildJob` of async_job does.
  ///
  /// `outcome_after_await` asks about the call that makes the job, when the
  /// type of the call is a `Job` or a subtype, or a type parameter whose
  /// bound is one: the static type of [made] is then the parameter, and the
  /// answer reads its bound.
  bool? startsLater(Expression made) => null;
}
