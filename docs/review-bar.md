# Review bar

What counts as a defect and when it is fixed — for the judge of review findings
and for anyone deciding whether to fix a finding before a release. The classes
are the owner's word; a class the bar is silent about is asked of the owner as
“Is it a defect when …?” and added here as an item with its date.

“Leave as is” and “won't do” decisions live in `docs/settled.md`: a finding
against one of them is raised only with a new argument and marked “repeat of
decision N”.

## A defect

- A guard of the tests that turns red now and then while the code it guards is
  sound — a scale guard under the load of a busy machine, say — is a defect of
  the guard, Minor, and is fixed (2026-12-14). The user of the package sees
  nothing, but the maintainer gets a red check or gate without a fault and
  spends a run and a look on it.
- A design decision of a lint that misses a warning the agreed requirements
  promise, gives a false one, or offers a quick fix that does not compile, is a
  defect of the design (2026-12-16): the user loses a warning or gets a wrong
  one, as from the same fault in the code.
- An example of code in a design decision that does not compile or does not
  show the change it claims is a defect, Minor (2026-12-16): the project shows
  the user's code and its output, and a wrong example misleads.
- An analysis whose work grows exponentially on short, valid source, while it
  reports no more than it should, is a defect, Important, once the growth is
  confirmed by a measure (2026-12-16): a count of steps or a time against the
  depth of the code. A walk of the whole file without a measured harm stays as
  decisions 118 and 125 leave it.
- A public dartdoc that says wrongly when a rule asks the plugin on top, while
  the rule itself behaves right, is a defect, Minor (2026-12-16): the author of
  another plugin builds the answers on that text.
- A test the requirements call for that does not catch a break of the branch it
  checks, while the code itself is right, is a defect of the test, Minor
  (2026-12-16): a regression of that branch would reach a release with the
  tests green.
- The advice of a rule — its correction message — that offers a way which, at
  that place in the code, is forbidden and reported by another rule, is a
  defect, Minor (2026-12-16): the user follows the advice and trades one
  warning for another, or for a deadlock.
- A README of a package that says a rule keeps quiet where it reports, or
  reports where it keeps quiet, while the rule itself behaves right, is a
  defect, Minor (2026-12-17): the README is the contract of the rule with its
  user, as the dartdoc is with the author of a plugin.

## Not a defect

- A command that fails while the screen keeps what it had — the camera and its
  preview stay, the command works again once the platform recovers — and whose
  error goes to the zone with no sign on the screen (2026-12-13). The user
  loses a hint, not a thing they had.
- A design decision that sets the result right, so that a test can check it,
  but does not say how the code reaches it — the branch of the analysis, the
  place of the report (2026-12-16). The choice is left to the implementation,
  and the tests hold the result.
- A design decision that could be simpler — less public API, no second
  recognizer of the same thing — while the form it has harms neither
  compatibility nor behavior (2026-12-16). It is an improvement of the design,
  not a broken requirement; a useful simplification is taken anyway.
- A false report of a rule enabled by default only on code that another rule
  enabled by default already reports as an error at run time (2026-12-16). The
  code does not run as written, and once the first error is fixed the report is
  right.
- A false report of a rule only on code that a lint of the recommended set of
  `package:lints` already flags, such as `control_flow_in_finally` for a
  `return` in `finally` that overrides the one in `try` (2026-12-16). Such code
  is wrong already, and the rules do not follow which `return` wins.
- A false report of `await_own_queue` on a cleanup the body itself always takes
  back before it could run, `remove()` in a `finally` over the whole body
  (2026-12-17). Such a registration does nothing, and silence at any `remove()`
  would lose the deadlock of a cleanup taken back only on success.
- Silence of `await_own_queue` on a `Future<Never>` of a job of its queue that
  a variable or a declared type widens to `Future<X>`, so that the static type
  hides that an `async` body of a future value waits for it (2026-12-18). The
  rule takes a returned `Future<X>` for the value by its static type, and
  telling the widened one would take following names past decision 198 or a
  report at every returned future.
- Work of a rule that grows exponentially only on source where the analyzer
  without the rule grows as fast, and the rule takes a few percent of the
  analysis, such as `Map<D, D>` nested deep (2026-12-18). Turning the rule off
  would not make the analysis faster for the user.
