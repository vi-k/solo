# Conventions

## Language

- Everything in the repository is in English, `AGENTS.md` and `docs/*.md`
  included; only the translations below are in Russian. The maintainer talks to
  the owner in Russian.
- In English: `README.md`, `CHANGELOG.md`, commit messages, error texts and
  `assert` messages.
- All code is in English, including any comments: both dartdoc and internal
  ones, in `lib/`, `test/`, `example/`, `tool/` and files like `.gitignore`.
- Russian translations: `README.ru.md` next to the original in each package,
  the rest in `docs/ru/<package>/` (`docs/ru/solo/vs-bloc.md`), and the
  translation of a package's `CHANGELOG.md` in the same place under its own
  name. The source of truth is the original; an edit to it, including comments
  in code fragments, goes together with the edit to the translation in one
  commit. Comments in fragments are translated: `check_translations.py`
  compares the code without them. Russian text does not get into publication:
  `README.ru.md` is excluded by the package's `.pubignore`, the other
  translations live outside the packages, and the English documents do not link
  to the translations.
- A name from code stays in Russian text as it is in code, and takes its
  grammatical gender from the word it is called by aloud: `future` is feminine,
  “ошибка этой future”, “`Future`, которая завершается”, not “этого future”.
  The word “фьюча” itself is not written in documents. `Job` is called “джоба”
  aloud, and it is feminine too: “`Job` приняла отмену”, “дочерняя `Job<void>`,
  которой принадлежит подписка”. The word “джоба” is not written in documents
  either: a story about the work uses “задача”, and `Job` stands where the
  class is meant.
- `leaf` about a class at the bottom of an inheritance chain is not “лист” in
  Russian: the translation names the thing itself, “контроллер приложения,
  который наследуется от базы”, and after that “контроллер приложения” or the
  class name from the example. “Лист” about a class is unclear to the reader.
- In the translation of `CHANGELOG.md`, `Unreleased` is “Не выпущено”,
  `Breaking:` is “Ломающее:”, and migration is “миграция”, not “переход”:
  “переход” is taken in the translations for `SoloTransition`. The changelog of
  another package is called “список изменений `async_job`” and linked with a
  relative link, `../async_job/CHANGELOG.md`. A README section name that the
  original writes as a code span (`Quick start`) stands in the translation as a
  Russian heading in quotes. The translation does not get into the pub.dev
  archive, like `README.ru.md`, but it is on the site: a package's changelog is
  a site page in both languages.

## Code

- Dart SDK: the constraint is in `pubspec.yaml`, the latest stable is installed
  locally. No dependencies on Flutter in the core.
- Layout: a monorepo, packages in `packages/`. The root holds only `AGENTS.md`,
  `docs/`, `tool/`, `LICENSE` and a short `README.md`.
- Lints: `analysis_options.yaml` in each package's folder (pub.dev analyzes a
  package without the repository root), on top of `package:lints/recommended`
  with the strict modes `strict-casts`, `strict-inference`, `strict-raw-types`
  and a set of style rules: lines up to 80 characters, single quotes, trailing
  commas, `prefer_final_locals`, `package_api_docs`. `dart analyze` must be
  free of warnings and infos before a commit. The gate runs it with
  `--fatal-infos`: without the flag the exit code on infos is zero.
  `flutter analyze` turns red on infos even without the flag.
- The examples of `solo` and `flutter_solo` enable the `solo_lints` plugin from
  pub.dev in their `analysis_options.yaml`, with warnings and all four lints:
  the example shows code that the rules let through. The plugin itself is not
  in `pubspec.yaml`; the analysis server downloads it. `flutter analyze` does
  not show the plugin's diagnostics starting with Flutter 3.44, so the gate
  also checks the `flutter_solo` example with `dart analyze --fatal-infos`. The
  packages themselves do not enable the plugin: bare awaits stand in their
  tests on purpose, the measurement is `2026-10-29-bare-await-design.md`.
- The READMEs of `async_job`, `solo` and `flutter_solo` name the plugin in the
  “Install” section with a `yaml` block with the version, and so do the
  translations: the core README names `async_job_lints`, the READMEs of `solo`
  and `flutter_solo` name `solo_lints`. For `solo` and `flutter_solo` the
  README guard checks the block's version against the `analysis_options.yaml`
  of their example; for `async_job` there is nothing to check against: the
  guard holds only the block's form. Therefore a `solo_lints` release with a
  new minor version edits the version in the examples, in the two READMEs and
  their translations in one commit, and the same kind of `async_job_lints`
  release edits the core README and its translation.
- Markdown is wrapped to a width of **79 characters**, like all text in
  `docs/`. What cannot be wrapped is not wrapped: a line overflowed by one
  unbreakable word (a long URL, a link of the form `[текст](адрес)` or a code
  span), a table row, a heading and a line inside a code block: code has its
  own width, 80, held by `dart format`. An unbreakable word here is the same as
  in `reflow.py`, otherwise the fill and the check diverge. Two blank lines in
  a row outside a code block are also an error: on the site they merge into
  one, and they can be noticed only in the source. The check for both is
  `python3 tool/check_line_width.py` from the root, the guard is
  `tool/check_line_width_test.py`.
- A class's fields are declared above the constructor: the reader immediately
  sees what the class works with. The rule applies both in code and in
  fragments in the documentation, including fragments on other packages.
- Public API is documented with dartdoc in English: what it does, when it
  throws, what it returns on cancellation. Examples in dartdoc are minimal and
  compilable.
- Errors: `StateError` for a lifecycle violation (a repeated `enqueueJob` of a
  job), `ArgumentError` for an invalid argument (a policy without a key).
  Checks that must work in release are done with `throw`, not `assert`.
- Class modifiers. Types the user gets from the engine (`Job`, `SoloJob`,
  `JobContext`, `SoloContext`, `SoloQueue`, `SoloAccumulator`, `SoloLane`) are
  `abstract interface class`, the implementations are private; they can be
  implemented (mocks, fakes) but not extended. Outcome hierarchies are
  `sealed class` with `final class` subclasses; so is `SoloPending` with its
  variants, among them `SoloPendingLanes`. `SoloLaneId` is a `final class` with
  a private constructor: only a lane makes a lane's identity, and a fake cannot
  pass itself off as a lane. Cancel reasons: the open abstract `CancelReason`
  and `SoloCancelReason`, built-in subclasses `final`; custom reasons can carry
  any data. The check is by type, `name` is only for the log, there is no
  equality by name. Base classes and mixins that the user extends or mixes in
  (`Solo`, `SoloLanes`, `SoloStream`, `SoloListenable`, `SoloObserver`,
  `JobObserver`, and also the core foundations `JobBase` and `JobContextBase`)
  are without `base` and `final`: otherwise subclasses are forced to put
  `base`/`final`, and `Mock implements MyController` stops compiling. The
  common base of controllers, `SoloController`, is an `abstract class` with a
  private generative constructor `SoloController._`: only classes of the
  `solo.dart` library and its parts extend it, and `implements` stays available
  for fakes. `sealed` and `final` do not fit: `SoloStream` from a separate
  `solo` library and `SoloListenable` from `flutter_solo` are declared
  `on SoloController<S>`, and a mixin from another library cannot be applied on
  a sealed or final type.
- Naming: a job is `job`, the handle is `Job<T>`, the context is `ctx`, the
  controller is `Solo<S>` or `SoloLanes<S>`. Job factories inside a controller
  are private methods with the suffix `Job`: `_closeCameraJob()`.

## Tests

- `dart test` from `packages/async_job`, from `packages/solo`, from
  `packages/async_job_lints` and from `packages/solo_lints`. The example's
  tests are `dart test` from `packages/solo/example/`. The Flutter package's
  tests are `flutter test` from `packages/flutter_solo`, its example's are
  `flutter test` from `packages/flutter_solo/example/`.
- If you change how the plugins register rules, run
  `python3 tool/plugin_probe.py` on the floor too:
  `PATH=~/fvm/versions/3.38.1/bin:$PATH`. The gate runs the probe only on the
  latest stable.
- Asynchrony is tested with `FakeAsync` (`package:fake_async`), time is
  advanced explicitly. The exception is the `async_job` tests on real
  milliseconds: they stay under decision 82 of `docs/settled.md` and move to
  `fakeAsync` as they are edited where order matters.
- The order of events is checked by a log: the test controller collects an
  ordered list of strings through the observer and hooks, the test compares the
  whole list. This catches ordering errors that checks of the final state do
  not catch.
- One scenario is one `test`, the name describes the situation, not the
  expectation: `'close after 150 ms while child is running'`.
- The test hierarchy of states with combined interfaces (`InitialAndPreparing`,
  `PreparingAndWorking`) is reused for all `solo` tests.

## Project documentation

- `docs/review-bar.md` is the bar for findings: what counts as a defect; the
  judge of review findings reads it. The owner's wishes are tasks of the
  maintainer's tracker.
- `docs/architecture.md` is the rarely changing structure.
- `docs/settled.md` holds the “leave” and “won't do” decisions that a reviewer
  would raise again without them; the full review brief tells the reviewer to
  read it.
- `docs/ru/<package>/` holds the Russian translations of a package's public
  documents, the `doc/` pages and `CHANGELOG.md`, except the README: that one
  lives next to the original and is excluded by `.pubignore`.
- A `CHANGELOG.md` entry is one sentence about what changed: “`ctx.wait` is
  renamed to `ctx.abandonable`.” The reader infers the rest from the code. A
  second sentence stands only where without it the change cannot be seen or
  survived: the code compiles but behaves differently, or the replacement does
  not come down to a rename. A migration is not written for a single rename,
  and there is no `Migrating.` label in entries. Why it was done this way, how
  it was before and how it works do not go into the list: that is the business
  of the `doc/` pages, and the entry leads to the right section with a “See …”
  link. A fix of something that was not in the previous release does not get
  into the list: the reader upgrades from a release, not from the tree. A
  package does not retell the changes of the package below it: one sentence at
  the beginning of the section leads to its list, and only renames that will
  affect any user's code are repeated as lines. List items stand tight, without
  blank lines. Sections of released versions stay as released.
- Versions of `async_job`, `solo` and `flutter_solo` since 1.0.0 are strict
  semver, as the “Versions” section of their READMEs promises. A fix that does
  not touch the public API comes out as a patch; a new class, member or
  optional parameter as a minor; a removal, rename, change of signature or of
  documented behavior only as a major, as does a new value of a public enum or
  a new subclass of a sealed class (`Outcome`, `SoloPending`): the user's
  exhaustive `switch` stops compiling. `CancelReason` is open, a new reason is
  a minor. The release number is chosen by the “Unreleased” section: if there
  are “Breaking changes” or “Changes you will see on upgrade”, a major; if
  there are “Added”, “Deprecated” or “Engine protocol”, a minor; otherwise a
  patch. A member that is leaving first gets `@Deprecated` with the name of the
  replacement in a minor, and is removed in the next major. A new member of a
  class or mixin that users extend (`Solo`, observers, `SoloListenable`) breaks
  their member of the same name, and a new member of `Job`, `JobContext` or
  `SoloContext` breaks a fake that implements the interface by hand: such a
  minor names the new members in `CHANGELOG.md`. The public API is what the
  libraries in `lib/` outside `lib/src/` export, except the engine protocol;
  the text of errors and debug output is not part of it. The engine protocol is
  what `package:async_job/engine.dart` adds: `JobBase`, `JobContextBase`,
  `JobStatus` and their protected members. An edit to it, even a breaking one,
  is a minor with an “Engine protocol” section in the core's `CHANGELOG.md`; an
  edit to a type from `async_job.dart` that the engine must answer is repeated
  there too, such as a member of `JobContext` that the engine overrides; the
  engines `solo` and scopo keep `async_job` within a minor (`>=1.0.0 <1.1.0`)
  and come out with every minor of the core; a `solo` release for a core minor
  is a `solo` minor. A major of `async_job` pulls a major of `solo` and
  `flutter_solo`, a major of `solo` pulls a major of `flutter_solo`: the upper
  packages re-export the lower ones. `async_job_lints` and `solo_lints` do not
  fall under the rule while they are 0.x: a minor of `async_job_lints` is
  breaking for `solo_lints`, and `solo_lints` comes out for it with its own
  release.
- The history of the work — designs, plans, reports and reviews — is kept by
  the maintainer outside the repository; public documents do not link to it.
- Review: the verdict at the end of each finding as a separate paragraph, no
  more than one, the prose is not touched.
- `tool/check_translations.py` checks translations against the originals: the
  order of headings, the number of code blocks, the code inside blocks without
  comments, and the shape of the prose around them: under each heading as many
  paragraphs, list items and table rows as in the original, and in the same
  places. It also makes sure the dash in a translation is long: the dash is
  placed by the rules of punctuation, in prose and in fragment comments, and
  the script turns red on a short dash outside a number range and on a hyphen
  between spaces in prose. Run it from the root after any edit to a public
  document; the list of pairs is set in the script itself, in `PAIRS`: the
  README and `CHANGELOG.md` of four packages and the `doc/` pages of the three
  that have them.
- `tool/check_doc_shape.py` enforces the rule “a section starts with code”:
  after a heading, within ten lines of prose there must be a code block or a
  table. Exempt are the page heading, a container section (a deeper heading
  follows) and a section shorter than ten lines: that is an index, not an
  explanation. Only the English side is checked: the translation repeats the
  shape of the original, and `check_translations.py` watches over that. The
  structure of public documents is in
  `2026-09-11[16]-docs-structure-design.md`. The second rule of the same script
  is the attempt marker: the first `dart` block under the heading
  `The first attempt` opens with the line `// The first attempt: ` and what
  breaks in this code, and under `Первая попытка` with the line
  `// Первая попытка: `. The attempt's code is wrong on purpose, and a reader
  who lands on the block from a search or a link learns this before the code,
  not after. This rule is checked on both sides: `check_translations.py`
  compares code without comments. Page tests (`page_code.dart`) do not see the
  marker, just as they do not see `// ignore:` in a test, and the benches over
  documents address a block without a declared name by its first line, that is,
  by the marker.
- `tool/check_dartdoc.py` checks the shape of the public dartdoc of four
  packages, decision 103 of `docs/settled.md`: the first paragraph is one
  sentence, a prose paragraph is no longer than ten lines, the whole block
  together with code is no longer than thirty. A `///` block counts as public
  at column zero or two spaces inside a top-level declaration, if neither the
  member's nor the declaration's name starts with `_`; `example/` and `test/`
  are not checked. The thresholds are `PARAGRAPH` and `BLOCK` in the script
  itself, the guard is `tool/check_dartdoc_test.py`. Without thresholds nothing
  holds the length.
- `tool/check_page_code.py` checks that the five copies of
  `test/support/page_code.dart` (`async_job`, `solo`, the `solo` example,
  `flutter_solo`, the app `flutter_solo/camera_example`) match the first byte
  for byte, except the header: each copy has its own comment naming the others.
  The packages do not share test code, and an edit that reached four copies
  would leave the fifth package checking pages by the old rule, green.
- The `solo` page of common mistakes, `doc/mistakes.md`, shows in each section
  first the wrong code, then the right one. Above the wrong block is the line
  “Don't do this:”, and the block opens with the line `// Wrong: ` and what
  breaks in this code; above the right one is the line “Do this:”. In the
  translation they are “Так не делайте:”, `// Неверно: ` and “Делайте так:”.
  The wrong block quotes verbatim the attempt from the section the section's
  first link leads to, the right one the answer from the same place. A section
  can have more than one pair: the first shows a wait both in the body and in
  the cleanup, both pairs from one attempt and one answer. This is held by
  `mistakes_page_test.dart`, the labels and the marker on both sides; the
  number of pairs in each section is recorded in it, and the pairs must stand
  in the same order as their excerpts in the attempt and in the answer. Without
  comments the wrong block cannot be an excerpt of the answer, nor the right
  one an excerpt of the attempt: the attempt and the answer have their own
  comments, and a block that lost the edit itself would otherwise differ from
  the other side by a single comment. `page_code.dart` does not know the
  `// Wrong:` marker; the guard itself strips it; it also removes blank lines
  from the block so that `page_code.dart` searches for the block whole, as one
  run of lines, not in pieces.
- A link in a public document is complete: it leads to what the sentence speaks
  about (to a section by anchor, and to a whole page only when the whole page
  is meant) and names that place by its heading as written, not by a shortened
  page name. A section of another page is named together with the page: “раздел
  `[«Почему задачу отменили»](outcomes.md#почему-задачу-отменили)` страницы
  об исходах”. With a link to a whole page, the needed place has to be searched
  for across the whole page. An English page links to another package by a
  GitHub address, because pub.dev shows a package without its neighbors; a
  Russian page links with a relative link to the Russian page,
  `../async_job/cleanup.md`.
- Links between packages go down, in the direction of dependencies: `solo` is
  built on `async_job`, `flutter_solo` on `solo`. A `doc/` page explains its
  package to a reader who may not have the package above it at all, so it does
  not lead into the documents of the package above itself. It may name that
  package as an example (“`solo`, built on this core, …”), but the page keeps
  the explanation of its own subject with itself. The README is the face of the
  package and introduces the family: it recommends the package above itself to
  whoever needs it, and may lead into its README, as the `solo` README leads to
  `flutter_solo` for `SoloSelector`.
- `tool/check_links.py` checks that links lead where something exists: the file
  exists, and the anchor matches a heading of the target page. The anchor is
  slugged as on GitHub, a repeated heading gets the suffix `-1`, `-2`. External
  links and links inside code blocks are not checked. A link to the repository
  itself on GitHub (`https://github.com/vi-k/solo/blob/main/…`) is not external
  but absolute, and is checked as a relative one: the file and section behind
  it live in this tree. It also catches a `doc/` page or its translation that
  leads into a document of the package above its own; which package is above
  which, the script reads from `dependencies` in `pubspec.yaml`; it does not
  check READMEs. The guard is `tool/check_links_test.py`, a step in the `docs`
  job of the gate.
- `tool/build_site.py` builds the site pages from the packages' README,
  `CHANGELOG.md` and `doc/`, and the Russian ones from `README.ru.md` and
  `docs/ru/<package>/`, into `site/src/content/docs/`. The changelog is the
  page `<package>/changelog/` in both languages and the last item of its group
  in the sidebar. It has no `#` heading, so the page name, “Changelog” and
  “Список изменений”, is given by the script; a link to `CHANGELOG.md`,
  relative or by a GitHub address, leads to this page. These pages are
  generated and not under git: the source of truth is the packages themselves.
  The script moves the `#` heading into the frontmatter, which Starlight needs,
  and rewrites links between files into links between pages. A relative link is
  read from its own file, as GitHub reads it, and the repository's GitHub
  address becomes a site page together with the anchor. A prose paragraph that
  links only to the very page it stands on (“Also on the documentation site” in
  the README) does not get onto the site. The guard is
  `tool/build_site_test.py`, a step in the `docs` job of the gate. The settings
  are `site/site.json`; both the script and the Astro config read them. Details
  are in `site/README.md`.
- `tool/archive_floor.py` is the gate, repeated from the archives and on the
  floor: `stage` lays out what `dart pub publish` would upload, `run` runs the
  layout on the SDK from PATH and requires it to be the floor from
  `pubspec.yaml`. It is the `floor` job of the gate; the order and boundaries
  are in the “Checks” section of `AGENTS.md`. The guard of the parsing is
  `tool/archive_floor_test.py`, a step in the `docs` job. Run it before a
  release and after an edit to dependencies or the floor.
- `tool/doc_snippets.py` is the benches for the fragments of `doc/vs-bloc.md`:
  it cuts code straight from the markdown and builds runnable files against
  bloc and against the local `solo`. Run it after any edit to fragments or
  traces in this document and in its translation. The drivers run on virtual
  time: the script itself gives each one its `main`, and it runs the driver's
  scenario under `FakeAsync`. What is quoted in prose is held by the `QUOTED`
  list: the build fails if such a code span is not on the page or in the
  translation, and the driver fails if its run did not print it. A number named
  in prose in words is held by the `SAID` list together with the driver's
  guard. A page block that no driver took also fails the build.
- `tool/adapter_snippets.py` is the bench for the core's
  `doc/riverpod-and-bloc.md`: it builds the fragments against the path
  `async_job` and the latest riverpod 3 no lower than 3.5, bloc 9, http and
  dio, the `snippets` job of the gate. Run it after any edit to the page's code
  or traces. The sections on riverpod and bloc run on virtual time with the
  runner from `tool/doc_snippets.py`, the section on the request on real time,
  with a server on a raw socket. What is said in prose is held by the drivers'
  guards, including on variants of a block with a line removed; a page block
  that no driver took fails the build.
- `tool/flutter_snippets.py` is the bench for the README of the `flutter_solo`
  package and its `packages/flutter_solo/doc/mixins.md` and
  `packages/flutter_solo/doc/testing.md`, and along the way for the quick start
  of the `solo` README: it builds their fragments into widget tests, the
  `flutter` job of the gate. Run it after any edit to code in these documents.
  A block of the `flutter_solo` README, `mixins.md` or `testing.md` that no
  driver took fails the build; from the `solo` README the bench takes only the
  two quick start blocks. The README driver adds no imports beyond those shown
  on the page, except `flutter_test`.

## Git

- Branch `main`, no PRs. Merge straight into `main`.
- Conventional Commits, in English: `feat:`, `fix:`, `docs:`, `test:`,
  `refactor:`, `chore:`, `build:`. A scope in parentheses is optional:
  `feat(queue): ...`.
- One commit is one logical change together with its tests and documents.
- Do not commit other people's changes in the tree. Files like `.DS_Store` are
  ignored through `.gitignore`.
- Publishing to pub.dev only under the rules of `AGENTS.md`.
