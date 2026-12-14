# AGENTS.md

Entry point for coding agents and contributors in this repository.

@.tracker/AGENTS.md

If `.tracker/AGENTS.md` exists, read it whole before anything else: it holds
the maintainer's full rules, and where it and this file disagree, it wins.
Without it, this file is all you need to change the code and check it.

## What is here

A monorepo of Dart packages in `packages/`:

- `async_job` — the core: a `Job` that runs a body, its cancellation, children,
  cleanup and outcomes. No Flutter.
- `solo` — queues, policies, lanes and pools of jobs, built on `async_job`. No
  Flutter.
- `flutter_solo` — widgets and mixins for `solo`, with the example app
  `packages/flutter_solo/camera_example/` on the `camera` plugin.
- `async_job_lints` and `solo_lints` — analyzer plugins for both.

`async_job` is the main package: each package has its own pages, and the core
never needs `solo` to be understood. How the packages are built is in
`docs/architecture.md`, the conventions for code, tests and documents in
`docs/conventions.md`. `docs/settled.md` lists decisions that close review
questions; a review finding that argues with one needs a new argument and says
“repeat of decision N”. `docs/review-bar.md` says what counts as a defect.

## Language

Everything in the repository is in English — code, comments, dartdoc,
documents, commit messages, error texts — except the Russian translations of
the public documents: `README.ru.md` next to a package README, and
`docs/ru/<package>/` for the pages under `doc/` and for `CHANGELOG.md`. The
English original is the source of truth; any change to it changes the
translation in the same commit, and `python3 tool/check_translations.py` checks
they agree. Russian never reaches pub.dev.

## Checks

Before a commit, in every package you touched, from its folder:

- `dart format --output=none --set-exit-if-changed .`;
- `dart analyze --fatal-infos` with no issues;
- `dart test` green (`flutter test` for `packages/flutter_solo`).

Examples with their own `pubspec.yaml` are checked the same way from their
folders. For `camera_example`: `dart format` on `lib test integration_test`,
`flutter analyze`, `dart analyze --fatal-infos`, `flutter test`;
`integration_test/` runs on a phone only. Run `flutter pub get` in
`camera_example` before `flutter analyze` of `flutter_solo`.

After a change to `packages/async_job/lib/` or `packages/solo/lib/src/`, run
`python3 tool/invariants.py push`; after a change to the `solo` pump or
`model/solo/`, also `python3 tool/model_check.py trace push`. After a change to
`packages/async_job_lints/lib/` or `packages/solo_lints/lib/`, run
`python3 tool/plugin_probe.py`: the tests run on the analyzer of the lock file,
and the analysis server builds the plugins on the latest one it allows.

Documents: `python3 tool/reflow.py --check`, `python3 tool/check_line_width.py`
and `python3 tool/check_links.py` from the root. Markdown is at most 79
columns, filled greedily; `tool/reflow.py` refills paragraphs and changes
nothing but line breaks.

CI (`.github/workflows/gate.yml`) runs the same checks and more: the published
archive on the SDK floor, the document benches, the TLA+ model of the `solo`
queue, the trace check and the invariant checks. `model-full.yml` runs the long
tiers weekly, and the plugins on the beta SDK.

## Overrides

Packages depend on each other by version from pub.dev. Between releases the
tree keeps `pubspec_overrides.yaml` files that point the upper packages at the
lower ones in the tree, so their checks see unreleased changes. A change to a
lower package needs them in place; they come off when a release is prepared.

## Releases

Only the maintainer publishes. Do not tag, push or run `dart pub publish`.
