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
  /// where the nearest context around is named and the body does not assign to
  /// it, with [awaited] `false` when nothing awaits it; everywhere else it asks
  /// [silencesOutcome], which lists the places.
  bool silencesWait(Expression waited, {required bool awaited}) => false;

  /// Whether `discarded_outcome` keeps quiet on the `done` [waited] that a
  /// function drops or returns, because the plugin reports the wait itself.
  ///
  /// The rule asks about every `done` it would report, where it stands:
  ///
  /// - a statement of its own in a body that names its context: it asks
  ///   [silencesWait], with [awaited] whether it is awaited;
  /// - a statement of its own in a body whose context is `_` or that assigns
  ///   to its context, `ctx = parent;`, or out of any body: it asks this, with
  ///   [awaited] whether it is awaited;
  /// - returned by a function, a body, a cleanup, an action or any other
  ///   function, given by its name or written right there, in a body or out
  ///   of any: it asks this, with [awaited] `true`.
  ///
  /// In a local function without a context of its own, the context of the
  /// body around counts. The job awaits what its body returns and what a
  /// cleanup returns, `ctx.onDispose(() => job.done)`, and a waiting call
  /// what its action returns, `ctx.join(() => job.done)`; through an action
  /// written right there the rule asks also where the outcome the call
  /// hands back is dropped or returned, through nested waiting calls too.
  /// Another function, and a statement out of any body, is asked about so
  /// that a plugin that knows where the function runs can name the wait; one
  /// that does not answers `false` there. By default the answer is
  /// [silencesWait]'s.
  bool silencesOutcome(Expression waited, {required bool awaited}) =>
      silencesWait(waited, awaited: awaited);

  /// Whether a wait for [dropped], a future of an outcome, never ends where
  /// it stands, or may never end: a job that waits there for its own queue or
  /// its own pool, say.
  ///
  /// `discarded_outcome` asks about each outcome it reports, one nothing
  /// awaits as a rule, to leave the wait out of its advice: `true` makes it
  /// advise to leave `done` unread or to call `ignoreFailure()`. Of a future
  /// made from another, `job.done.whenComplete(...)`, it asks about both,
  /// until an answer is `true`.
  bool waitNeverEnds(Expression dropped) => false;

  /// Whether the plugin reports `ignoreFailure()` called on the job whose
  /// outcome [dropped] is, a future of it: on a job that names the errors it
  /// expects, say, where the call hides its bugs too.
  ///
  /// `discarded_outcome` asks about each outcome it reports, after
  /// [waitNeverEnds], to leave `ignoreFailure()` out of its advice: `true`
  /// makes it advise to read the outcome or to leave `done` unread. [units]
  /// are the units of the library under analysis, the parts included.
  ///
  /// Until an answer is `true`, it asks also about the future a future is
  /// made from, `job.done` of `job.done.whenComplete(...)`; about the one
  /// value each action a waiting call may run returns, `job.done` of
  /// `ctx.join(() => job.done)`, `await` taken off: an action written right
  /// there, given by the name of a local function or of a method or a
  /// function of [units], or a branch of a `?:` that picks one; and about
  /// both branches of a `?:`. Each expression is asked about once.
  bool reportsIgnoreFailure(
    Expression dropped,
    Iterable<CompilationUnit> units,
  ) => false;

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
