"""Guards for tool/invariants.py: what the runner must never read as success.

Run from the repository root:

    python3 -m unittest tool/invariants_test.py

The tools run here are fakes. A fake `dart` (INVARIANTS_DART) "compiles" an
entry into a small script whose behaviour is written in `lib/mode.txt` of the
package it was compiled in, so a mutation of that file changes what the fake
tool does, as a mutation of the core changes what the explorer finds.
"""

import os
import pathlib
import re
import signal
import stat
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import invariants  # noqa: E402

FAKE_DART = r'''#!/usr/bin/env python3
import os, pathlib, sys
args = sys.argv[1:]
if args[:2] == ["pub", "get"]:
    sys.exit(0)
if args[:2] == ["compile", "exe"]:
    pkg = pathlib.Path.cwd()
    if (pkg / "lib" / "BROKEN").exists():
        print("compile error", file=sys.stderr)
        sys.exit(1)
    out = pathlib.Path(args[args.index("-o") + 1])
    out.write_text(TOOL.replace("@MODE@", str(pkg / "lib" / "mode.txt")))
    out.chmod(0o755)
    sys.exit(0)
sys.exit(64)
'''

FAKE_TOOL = r'''#!/usr/bin/env python3
import sys, time
rules = open("@MODE@").read().split("\n")
args = sys.argv[1:]
tiers = {"push": ["A", "B"], "full": ["A", "B", "C"]}
if args[:1] == ["--list-tier"]:
    if any(r.split()[:1] == ["listfail"] for r in rules):
        sys.exit(3)
    print("\n".join(tiers[args[1]]))
    sys.exit(0)
if args[:1] == ["--tier"]:
    bounds = tiers[args[1]]
else:
    bounds = [args[args.index("--bound") + 1]]
code = 0
for b in bounds:
    for rule in rules:
        parts = rule.split()
        if not parts:
            continue
        if parts[0] == "sleep":
            time.sleep(30)
        if parts[0] == "exit2":
            sys.exit(2)
        if parts[0] == "crash":
            print("Unhandled exception", file=sys.stderr)
            sys.exit(255)
        if parts[0] in (b, "*"):
            print(f"VIOLATION [{parts[1]}] bound {b} events<=1 path 0: bad")
            code = 1
            if "--stop-first" in args:
                sys.exit(1)
    print(f"bound {b}: paths 1, violations 0, 0.0 s")
sys.exit(code)
'''

SOURCE = textwrap.dedent('''\
    void a() {
      check();
      finish(outcome);
    }
    void b() {
      check();
    }
    ''')


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def git(repo, *args):
    subprocess.run(
        ["git", "-C", str(repo), *args],
        check=True,
        capture_output=True,
    )


class Fixture(unittest.TestCase):
    """A repository with the two packages, a fake dart and fake tools."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.tmp.name)
        self.repo = self.root / "repo"
        for pkg in ("async_job", "solo"):
            base = self.repo / "packages" / pkg
            write(base / "lib" / "mode.txt", "")
            write(base / "lib" / "src" / "x.dart", SOURCE)
            write(base / "tool" / "explore.dart", "// entry\n")
            write(base / "tool" / "chains.dart", "// entry\n")
        dart = self.root / "dart"
        dart.write_text(FAKE_DART.replace("TOOL", repr(FAKE_TOOL)))
        dart.chmod(dart.stat().st_mode | stat.S_IEXEC)
        self.dart = str(dart)
        git(self.repo, "init", "-q")
        git(self.repo, "add", ".")
        git(
            self.repo,
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@t",
            "commit",
            "-qm",
            "init",
        )
        self.tool = invariants.TOOLS["core"]

    def tearDown(self):
        self.tmp.cleanup()

    def mode(self, text):
        write(self.repo / "packages/async_job/lib/mode.txt", text)

    def row(self, text):
        (row,) = invariants.parse_rows(textwrap.dedent(text))
        return row

    def run_row(self, text, ceiling_s=20):
        copy = invariants.make_copy(self.repo, self.dart)
        try:
            return invariants.run_row(
                self.row(text),
                copy,
                self.tool,
                self.dart,
                ceiling_s=ceiling_s,
                ceiling_mb=4000,
            )
        finally:
            invariants.remove_copy(copy)


class ParsesRows(unittest.TestCase):
    def test_parse_text_row(self):
        (r,) = invariants.parse_rows(
            "# a comment\n"
            "K1 lib/src/x.dart run=A expect=C4\n"
            "-   finish(outcome);\n"
            "+   finish(other);\n"
        )
        self.assertEqual(r.id, "K1")
        self.assertEqual(r.file, "lib/src/x.dart")
        self.assertIsNone(r.patch)
        self.assertEqual(r.runs, ["A"])
        self.assertEqual(r.expect, "C4")
        self.assertEqual(r.minus, ["  finish(outcome);"])
        self.assertEqual(r.plus, ["  finish(other);"])

    def test_parse_multiline_row(self):
        (r,) = invariants.parse_rows(
            "K6 lib/src/x.dart run=A,B expect=C2\n"
            "- void b() {\n"
            "-   check();\n"
            "+ void b() {\n"
        )
        self.assertEqual(r.runs, ["A", "B"])
        self.assertEqual(r.minus, ["void b() {", "  check();"])
        self.assertEqual(r.plus, ["void b() {"])

    def test_parse_patch_row(self):
        (r,) = invariants.parse_rows(
            "R1 patch=mutations/R1.patch run=A expect=miss why=out of reach\n"
        )
        self.assertEqual(r.patch, "mutations/R1.patch")
        self.assertIsNone(r.file)
        self.assertEqual(r.expect, "miss")
        self.assertEqual(r.why, "out of reach")

    def test_miss_needs_why(self):
        with self.assertRaises(ValueError):
            invariants.parse_rows("R1 lib/x.dart run=A expect=miss\n- a\n+ b\n")


class ChecksRows(Fixture):
    def check(self, text, known=()):
        rows = invariants.parse_rows(textwrap.dedent(text))
        return invariants.check_rows(rows, self.repo, self.tool, list(known))

    def test_old_text_missing_is_red(self):
        errors = self.check(
            """\
            K1 lib/src/x.dart run=A expect=C4
            -   gone();
            +   other();
            """
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("K1", errors[0])

    def test_old_text_twice_is_red(self):
        errors = self.check(
            """\
            K6 lib/src/x.dart run=A expect=C4
            -   check();
            +   other();
            """
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("K6", errors[0])

    def test_unique_block_is_green(self):
        self.assertEqual(
            self.check(
                """\
                K6 lib/src/x.dart run=A expect=C4
                - void b() {
                -   check();
                + void b() {
                """
            ),
            [],
        )

    def test_patch_that_does_not_apply_is_red(self):
        write(
            self.repo / "packages/async_job/tool/explore/mutations/R1.patch",
            "--- a/lib/src/x.dart\n+++ b/lib/src/x.dart\n"
            "@@ -1,2 +1,2 @@\n void z() {\n-  nothing();\n+  else();\n",
        )
        errors = self.check("R1 patch=mutations/R1.patch run=A expect=C4\n")
        self.assertEqual(len(errors), 1)
        self.assertIn("R1", errors[0])

    def test_patch_checked_inside_a_subdirectory_is_red(self):
        # From inside packages/<pkg> of a repository, `git apply --check`
        # skips paths it does not know and exits 0; the runner must not.
        write(
            self.repo / "packages/async_job/tool/explore/mutations/R2.patch",
            "--- a/lib/src/nowhere.dart\n+++ b/lib/src/nowhere.dart\n"
            "@@ -1 +1 @@\n-a\n+b\n",
        )
        errors = self.check("R2 patch=mutations/R2.patch run=A expect=C4\n")
        self.assertEqual(len(errors), 1)

    def test_patch_that_applies_is_green(self):
        write(
            self.repo / "packages/async_job/tool/explore/mutations/R3.patch",
            "--- a/lib/src/x.dart\n+++ b/lib/src/x.dart\n"
            "@@ -1,4 +1,4 @@\n void a() {\n   check();\n"
            "-  finish(outcome);\n+  finish(other);\n }\n",
        )
        self.assertEqual(
            self.check("R3 patch=mutations/R3.patch run=A expect=C4\n"), []
        )

    def test_row_on_known_run_is_red(self):
        known = invariants.read_known("A C4 2026-12-11-x-report.md\n")
        errors = self.check(
            """\
            K1 lib/src/x.dart run=A expect=C4
            -   finish(outcome);
            +   finish(other);
            """,
            known,
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("known", errors[0])

    def test_row_on_a_range_holding_a_known_seed_is_red(self):
        # A seed of known.txt inside the range of a row: under --stop-first
        # the row would meet the known violation, not its own break.
        known = invariants.read_known("50 S4 2026-12-11-x-report.md\n")
        errors = self.check(
            """\
            S1 lib/src/x.dart seeds=0..99 expect=S1
            -   finish(outcome);
            +   finish(other);
            """,
            known,
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("known", errors[0])

    def test_row_outside_lib_is_red(self):
        # A row restores only lib/ of the copy: a break elsewhere would leak
        # into the rows after it.
        write(self.repo / "packages/async_job/pubspec.yaml", "name: x\n")
        errors = self.check(
            """\
            P1 pubspec.yaml run=A expect=C4
            - name: x
            + name: y
            """
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("lib/", errors[0])


class RunsTiers(Fixture):
    def test_list_tier_failure_is_red(self):
        self.mode("listfail\n")
        errors = invariants.run_tier(self.tool, "push", self.repo, self.dart)
        self.assertTrue(errors)
        self.assertIn("list-tier", errors[0])

    def test_hung_tier_is_killed_and_red(self):
        self.mode("sleep\n")
        errors = invariants.run_tier(
            self.tool, "push", self.repo, self.dart, ceiling_s=2
        )
        self.assertTrue(errors)
        self.assertIn("timeout", errors[0])

    def test_interrupted_tier_leaves_no_process(self):
        # The tier runs in a group of its own, out of reach of Ctrl-C: an
        # exception while its lines are read must take the group down.
        # The sleep is forked before the first line: a child forked while
        # the group is killed may miss the signal on macOS and outlive it.
        pidfile = self.root / "pid"
        def boom(*args, **kwargs):
            raise KeyboardInterrupt

        invariants.print = boom
        try:
            with self.assertRaises(KeyboardInterrupt):
                invariants.run_streamed(
                    ["sh", "-c", f"sleep 30 & echo $$ > {pidfile}; echo start; wait"],
                    self.root,
                    60,
                )
        finally:
            del invariants.print
        pid = int(pidfile.read_text())
        # A killed orphan of the group is reaped by init a moment later.
        for _ in range(20):
            try:
                os.killpg(pid, 0)
            # macOS answers EPERM for a group whose last member is exiting.
            except (ProcessLookupError, PermissionError):
                return
            time.sleep(0.1)
        os.killpg(pid, signal.SIGKILL)
        self.fail("the group of the tier outlived the exception")

    def test_push_ceiling_fits_the_gate_step(self):
        # Both tools run in the one step: the script must cut a hung tier
        # before Actions does, or the log says nothing about which.
        gate = (invariants.ROOT / ".github/workflows/gate.yml").read_text()
        step = re.search(
            r"name: The invariants hold\n\s+timeout-minutes: (\d+)", gate
        )
        self.assertIsNotNone(step)
        limit_s = int(step[1]) * 60
        self.assertLess(
            invariants.TIER_CEILING_S["push"] * len(invariants.TOOLS), limit_s
        )

    def test_missing_entry_is_red(self):
        (self.repo / "packages/solo/tool/chains.dart").unlink()
        errors = invariants.missing_entries(
            list(invariants.TOOLS.values()), self.repo
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("solo", errors[0])

    def test_failed_copy_leaves_no_copy_behind(self):
        made, removed = [], []
        real_make, real_remove = invariants.make_copy, invariants.remove_copy

        def make(repo, dart):
            if made:
                raise RuntimeError("no room")
            made.append(real_make(repo, dart))
            return made[-1]

        def remove(copy):
            removed.append(copy)
            real_remove(copy)

        invariants.make_copy, invariants.remove_copy = make, remove
        try:
            write(
                self.repo / "packages/async_job/tool/explore/mutations.txt",
                textwrap.dedent(ROW.format(runs="A", expect="C4"))
                + "\n"
                + textwrap.dedent(ROW.format(runs="B", expect="C4")).replace(
                    "K1", "K2"
                ),
            )
            with self.assertRaises(RuntimeError):
                invariants.run_mutations(
                    self.tool, self.repo, self.dart, [], jobs=2
                )
        finally:
            invariants.make_copy, invariants.remove_copy = real_make, real_remove
        self.assertEqual(removed, made)


ROW = """\
    K1 lib/src/x.dart run={runs} expect={expect}
    -   finish(outcome);
    +   finish(other);
    """


class RunsRows(Fixture):
    def run_mode(self, mode, runs="A", expect="C4", ceiling_s=20):
        # A text row whose mutation writes `mode` into mode.txt.
        self.mode("clean\n")
        text = (
            f"K1 lib/mode.txt run={runs} expect={expect}\n"
            f"- clean\n"
            + "".join(f"+ {line}\n" for line in mode.split("\n"))
        )
        return self.run_row(text, ceiling_s=ceiling_s)

    def test_caught(self):
        r = self.run_mode("A C4")
        self.assertTrue(r.ok, r)
        self.assertEqual(r.status, "caught")
        self.assertEqual(r.label, "C4")

    def test_hang_counts_as_missed(self):
        r = self.run_mode("sleep", ceiling_s=2)
        self.assertEqual(r.status, "missed")
        self.assertIn("timeout", r.why)
        self.assertFalse(r.ok)

    def test_build_failure_is_red(self):
        self.mode("clean\n")
        write(self.repo / "packages/async_job/lib/BROKEN", "")
        r = self.run_row(
            "K1 lib/mode.txt run=A expect=C4\n- clean\n+ clean\n"
        )
        self.assertEqual(r.status, "broken")
        self.assertFalse(r.ok)

    def test_exit_2_is_red(self):
        r = self.run_mode("exit2")
        self.assertEqual(r.status, "broken")
        self.assertFalse(r.ok)

    def test_crash_without_violation_is_red(self):
        r = self.run_mode("crash")
        self.assertEqual(r.status, "broken")
        self.assertFalse(r.ok)

    def test_wrong_oracle_is_red(self):
        r = self.run_mode("A C2")
        self.assertEqual(r.status, "wrong")
        self.assertEqual(r.label, "C2")
        self.assertFalse(r.ok)

    def test_caught_on_second_run(self):
        r = self.run_mode("B C4", runs="A,B")
        self.assertTrue(r.ok, r)
        self.assertEqual(r.run, "B")

    def test_missed_on_every_run(self):
        r = self.run_mode("clean", runs="A,B")
        self.assertEqual(r.status, "missed")
        self.assertFalse(r.ok)

    def test_miss_row_missed_is_green(self):
        self.mode("clean\n")
        r = self.run_row(
            "K1 lib/mode.txt run=A expect=miss why=out of reach\n"
            "- clean\n+ clean\n"
        )
        self.assertTrue(r.ok, r)

    def test_miss_row_caught_is_red(self):
        self.mode("clean\n")
        r = self.run_row(
            "K1 lib/mode.txt run=A expect=miss why=out of reach\n"
            "- clean\n+ A C4\n"
        )
        self.assertFalse(r.ok)

    def test_copy_leaves_tree_alone(self):
        before = sorted(p for p in self.repo.rglob("*") if ".git" not in p.parts)
        copy = invariants.make_copy(self.repo, self.dart)
        self.assertTrue(copy.exists())
        invariants.remove_copy(copy)
        self.assertFalse(copy.exists())
        after = sorted(p for p in self.repo.rglob("*") if ".git" not in p.parts)
        self.assertEqual(before, after)


class JudgesKnown(unittest.TestCase):
    KNOWN = invariants.read_known(
        "# comment\n"
        "A C4 2026-12-11-a-report.md\n"
        "C C7 2026-12-11-c-report.md\n"
    )

    def test_known_violation_is_green(self):
        self.assertEqual(
            invariants.judge([("A", "C4")], self.KNOWN, {"A", "B"}), []
        )

    def test_unknown_violation_is_red(self):
        errors = invariants.judge(
            [("A", "C4"), ("B", "C1")], self.KNOWN, {"A", "B"}
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("B", errors[0])

    def test_known_violation_with_another_label_is_red(self):
        errors = invariants.judge([("A", "C5")], self.KNOWN, {"A", "B"})
        self.assertEqual(len(errors), 2)

    def test_known_line_not_reproduced_is_red(self):
        errors = invariants.judge([], self.KNOWN, {"A", "B"})
        self.assertEqual(len(errors), 1)
        self.assertIn("A", errors[0])

    def test_known_line_of_other_tier_is_not_judged(self):
        # C is outside this tier: its known line is neither expected nor red.
        self.assertEqual(
            invariants.judge([("A", "C4")], self.KNOWN, {"A", "B"}), []
        )


class ReadsTierRuns(unittest.TestCase):
    # `--list-tier` prints the runs of a tier, a line each: a bound, a seed,
    # or a range of seeds `A..B`.
    RUNS = invariants.TierRuns(["A", "0..9", "42"])

    def test_names_and_seeds_are_in(self):
        for run in ("A", "0", "9", "42"):
            self.assertIn(run, self.RUNS)

    def test_others_are_out(self):
        for run in ("B", "10", "41", "-1"):
            self.assertNotIn(run, self.RUNS)

    def test_a_known_seed_of_a_range_is_judged(self):
        known = invariants.read_known("7 S3 2026-12-11-s-report.md\n")
        errors = invariants.judge([], known, self.RUNS)
        self.assertEqual(len(errors), 1)
        self.assertIn("7", errors[0])


class GuardsDirtyLib(unittest.TestCase):
    DIRTY = " M packages/async_job/lib/src/job_base.dart\n"

    def test_dirty_lib_refused_by_mutations(self):
        self.assertIsNotNone(
            invariants.dirty_refusal("mutations", False, False, self.DIRTY)
        )

    def test_dirty_lib_allowed_with_flag(self):
        self.assertIsNone(
            invariants.dirty_refusal("mutations", False, True, self.DIRTY)
        )

    def test_dirty_lib_runs_push_full_and_check(self):
        for command, check in (("push", False), ("full", False),
                               ("mutations", True)):
            self.assertIsNone(
                invariants.dirty_refusal(command, check, False, self.DIRTY)
            )

    def test_clean_lib_runs_mutations(self):
        self.assertIsNone(invariants.dirty_refusal("mutations", False, False, ""))


if __name__ == "__main__":
    unittest.main()
