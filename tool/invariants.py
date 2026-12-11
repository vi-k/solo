#!/usr/bin/env python3
"""Runs the invariant checks of stage one and their calibration.

Two tools, each in `tool/` of its package and compiled with `dart compile
exe`: the explorer of event orders on the core
(`packages/async_job/tool/explore.dart`) and the random chains of job bodies
on solo (`packages/solo/tool/chains.dart`). Every violation a tool reports is
tagged with its oracle, `[C4]` or `[S3]`.

    python3 tool/invariants.py push [--tool core|solo]
    python3 tool/invariants.py full [--tool core|solo]
    python3 tool/invariants.py mutations [--tool core|solo] [--only ID]...
        [--jobs N] [--check] [--allow-dirty-lib]

`push` and `full` run a tier of each tool and judge what it found against the
tool's `known.txt`: a known violation of a run of the tier is green, one that
is not known is red, and a known line of the tier that did not show is red as
well. `push` also checks that every row of the calibration tables still lands
on the code (`mutations --check`).

`mutations` puts each row of a tool's `mutations.txt` into a copy of the two
packages, builds the tool there and runs it: the row must be caught by its
oracle, or missed when it says `expect=miss`. A row that hangs or runs out of
memory is missed, never caught; one that does not build, or a tool that
crashes or exits 2 on it, is broken and red.

Formats. A row of `mutations.txt` is a header line and, for a text row, the
lines it replaces and the lines it puts in their place:

    K1 lib/src/job_base.dart run=A expect=C2
    -        : (_pendingCancel ?? outcome);
    +        : outcome;

`- ` and `+ ` lines are code, matched exactly; the `-` block must occur in the
file exactly once. A patch row names a patch, paths relative to the package:
`R112 patch=mutations/R112.patch run=HC expect=C23`. `run=` is a bound of the
explorer or `seeds=A..B` of the chains; several, separated by commas, are
tried in order until one catches. `expect=` is an oracle or `miss`, and a miss
says why: `why=` to the end of the line. A line of `known.txt` is `<run>
<oracle> <record>`: the run that shows the violation, its oracle, and the
record in docs/records/ with the question to the owner.

The dart command is INVARIANTS_DART, `dart` by default.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import dataclasses
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
CEILING_S = 300
CEILING_MB = 4000
PACKAGES = ("async_job", "solo")
VIOLATION = re.compile(r"^VIOLATION \[([CS]\d+)\] (?:bound (\S+)|seed (\d+))")


@dataclasses.dataclass(frozen=True)
class Tool:
    name: str
    package: str  # relative to the root
    entry: str  # relative to the package
    tables: str  # relative to the package

    def run_args(self, run: str) -> list[str]:
        if self.name == "core":
            return ["--bound", run, "--stop-first"]
        m = re.fullmatch(r"seeds=(\d+)\.\.(\d+)", run)
        if not m:
            raise ValueError(f"a run of the chains is seeds=A..B, not {run}")
        first, last = int(m[1]), int(m[2])
        return [
            "--seed-base",
            str(first),
            "--count",
            str(last - first + 1),
            "--stop-first",
        ]


TOOLS = {
    "core": Tool("core", "packages/async_job", "tool/explore.dart",
                 "tool/explore"),
    "solo": Tool("solo", "packages/solo", "tool/chains.dart", "tool/chains"),
}


def dart_command() -> str:
    return os.environ.get("INVARIANTS_DART", "dart")


# ------------------------------------------------------------------- tables


@dataclasses.dataclass
class Row:
    id: str
    file: str | None
    patch: str | None
    runs: list[str]
    expect: str
    why: str | None
    minus: list[str] = dataclasses.field(default_factory=list)
    plus: list[str] = dataclasses.field(default_factory=list)


def parse_rows(text: str) -> list[Row]:
    rows: list[Row] = []
    for n, line in enumerate(text.split("\n"), 1):
        if not line.strip() or line.startswith("#"):
            continue
        if line[:1] in "-+" and (len(line) == 1 or line[1] == " "):
            if not rows or rows[-1].patch is not None:
                raise ValueError(f"line {n}: code lines without a text row")
            (rows[-1].minus if line[0] == "-" else rows[-1].plus).append(
                line[2:]
            )
            continue
        head, _, why = line.partition(" why=")
        fields = head.split()
        row = Row(fields[0], None, None, [], "", why or None)
        for f in fields[1:]:
            key, eq, value = f.partition("=")
            if not eq:
                row.file = f
            elif key == "patch":
                row.patch = value
            elif key == "run":
                row.runs = value.split(",")
            elif key == "seeds":
                row.runs = [f"seeds={r}" for r in value.split(",")]
            elif key == "expect":
                row.expect = value
            else:
                raise ValueError(f"line {n}: unknown field {f}")
        if (row.file is None) == (row.patch is None):
            raise ValueError(f"line {n}: a row names a file or a patch")
        if not row.runs or not row.expect:
            raise ValueError(f"line {n}: a row needs run= and expect=")
        if row.expect == "miss" and not row.why:
            raise ValueError(f"line {n}: a miss says why=")
        rows.append(row)
    for row in rows:
        if row.file is not None and not row.minus:
            raise ValueError(f"{row.id}: a text row needs - lines")
    return rows


@dataclasses.dataclass(frozen=True)
class Known:
    run: str
    label: str
    record: str


def read_known(text: str) -> list[Known]:
    known = []
    for line in text.split("\n"):
        if not line.strip() or line.startswith("#"):
            continue
        run, label, record = line.split()
        known.append(Known(run, label, record))
    return known


def _block(lines: list[str]) -> str:
    return "\n".join(lines) + "\n"


def check_rows(
    rows: list[Row], repo: pathlib.Path, tool: Tool, known: list[Known]
) -> list[str]:
    """What keeps a row of the table from landing on the code of `repo`."""
    errors = []
    pkg = repo / tool.package
    for row in rows:
        # A seed of a known line counts inside a range `seeds=A..B` too.
        runs = TierRuns([run.removeprefix("seeds=") for run in row.runs])
        for k in known:
            if k.run in runs:
                errors.append(
                    f"{row.id}: run {k.run} has a known violation, "
                    "so a catch there tells nothing"
                )
        if row.file is not None:
            # A row puts back only lib/ of the copy after it.
            if not row.file.startswith("lib/"):
                errors.append(f"{row.id}: {row.file} is outside lib/")
                continue
            path = pkg / row.file
            if not path.exists():
                errors.append(f"{row.id}: no file {row.file}")
                continue
            n = path.read_text().count(_block(row.minus))
            if n != 1:
                errors.append(f"{row.id}: the - block occurs {n} times")
        else:
            patch = pkg / tool.tables / row.patch
            if not patch.exists():
                errors.append(f"{row.id}: no patch {row.patch}")
                continue
            # From the root, with the package as the directory: from inside
            # the package, `git apply --check` skips paths it does not know.
            r = subprocess.run(
                ["git", "apply", "--check", f"--directory={tool.package}",
                 str(patch)],
                cwd=repo,
                capture_output=True,
                text=True,
            )
            if r.returncode != 0:
                errors.append(f"{row.id}: the patch does not apply: "
                              f"{r.stderr.strip()}")
    return errors


# ------------------------------------------------------------------- copies


def make_copy(repo: pathlib.Path, dart: str) -> pathlib.Path:
    """The two packages of the working tree, in a directory of their own."""
    copy = pathlib.Path(tempfile.mkdtemp(prefix="invariants-"))
    for name in PACKAGES:
        shutil.copytree(
            repo / "packages" / name,
            copy / "packages" / name,
            ignore=shutil.ignore_patterns(".dart_tool", "build"),
        )
    for name in PACKAGES:
        r = subprocess.run(
            [dart, "pub", "get", "--offline"],
            cwd=copy / "packages" / name,
            capture_output=True,
            text=True,
        )
        if r.returncode != 0:
            remove_copy(copy)
            raise RuntimeError(f"pub get in the copy of {name}: {r.stderr}")
    return copy


def remove_copy(copy: pathlib.Path) -> None:
    # Only a directory this script made.
    if copy.name.startswith("invariants-"):
        shutil.rmtree(copy, ignore_errors=True)


# ------------------------------------------------------------------- runs


@dataclasses.dataclass
class Proc:
    code: int | None
    out: str
    why: str | None  # timeout or memory


def _group_rss_mb(pgid: int) -> float:
    r = subprocess.run(
        ["ps", "-A", "-o", "pgid=,rss="], capture_output=True, text=True
    )
    kb = 0
    for line in r.stdout.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0] == str(pgid):
            kb += int(parts[1])
    return kb / 1024


def run_watched(
    cmd: list[str], cwd: pathlib.Path, ceiling_s: float, ceiling_mb: float
) -> Proc:
    """Runs cmd in a group of its own, under a time and a memory ceiling."""
    with tempfile.TemporaryFile("w+") as out:
        p = subprocess.Popen(
            cmd, cwd=cwd, stdout=out, stderr=subprocess.STDOUT,
            start_new_session=True, text=True,
        )
        start = time.monotonic()
        why = None
        while p.poll() is None:
            if time.monotonic() - start > ceiling_s:
                why = f"timeout after {ceiling_s} s"
            elif _group_rss_mb(p.pid) > ceiling_mb:
                why = f"memory over {ceiling_mb} MB"
            if why:
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                p.wait()
                break
            time.sleep(0.2)
        out.seek(0)
        return Proc(None if why else p.returncode, out.read(), why)


def build(tool: Tool, base: pathlib.Path, dart: str, out: pathlib.Path) -> str | None:
    """Compiles the tool in `base`; returns the error, or None."""
    r = subprocess.run(
        [dart, "compile", "exe", tool.entry, "-o", str(out)],
        cwd=base / tool.package,
        capture_output=True,
        text=True,
    )
    return None if r.returncode == 0 else (r.stdout + r.stderr).strip()


def first_violation(out: str) -> tuple[str, str] | None:
    for line in out.splitlines():
        if m := VIOLATION.match(line):
            return m[1], m[2] or m[3]
    return None


@dataclasses.dataclass
class RowResult:
    row: Row
    status: str  # caught, wrong, missed, broken
    label: str | None = None
    run: str | None = None
    why: str | None = None

    @property
    def ok(self) -> bool:
        if self.row.expect == "miss":
            return self.status == "missed"
        return self.status == "caught"

    def __str__(self) -> str:
        mark = "ok " if self.ok else "RED"
        said = {
            "caught": f"caught by {self.label} on {self.run}",
            "wrong": f"caught by {self.label} on {self.run}, "
                     f"not by {self.row.expect}",
            "missed": "missed" + (f" ({self.why})" if self.why else ""),
            "broken": f"broken: {self.why}",
        }[self.status]
        want = (f"expect miss: {self.row.why}" if self.row.expect == "miss"
                else f"expect {self.row.expect}")
        return f"{mark} {self.row.id}: {said}; {want}"


def _apply(row: Row, pkg: pathlib.Path, tool: Tool) -> str | None:
    if row.file is not None:
        path = pkg / row.file
        text = path.read_text()
        old, new = _block(row.minus), _block(row.plus) if row.plus else ""
        if text.count(old) != 1:
            return f"the - block occurs {text.count(old)} times"
        path.write_text(text.replace(old, new))
        return None
    r = subprocess.run(
        ["git", "apply", f"--directory={tool.package}",
         str(pkg / tool.tables / row.patch)],
        cwd=pkg.parent.parent,
        capture_output=True,
        text=True,
    )
    return None if r.returncode == 0 else r.stderr.strip()


def run_row(
    row: Row,
    copy: pathlib.Path,
    tool: Tool,
    dart: str,
    ceiling_s: float = CEILING_S,
    ceiling_mb: float = CEILING_MB,
) -> RowResult:
    """Puts the row into the copy, runs the tool, and takes the row out."""
    pkg = copy / tool.package
    saved = {p: p.read_bytes() for p in (pkg / "lib").rglob("*") if p.is_file()}
    try:
        if err := _apply(row, pkg, tool):
            return RowResult(row, "broken", why=f"does not apply: {err}")
        exe = copy / f"{tool.name}-{row.id}"
        if err := build(tool, copy, dart, exe):
            return RowResult(row, "broken", why=f"does not build: {err[:300]}")
        why = None
        for run in row.runs:
            p = run_watched([str(exe), *tool.run_args(run)], pkg,
                            ceiling_s, ceiling_mb)
            if p.why:
                why = p.why
                continue
            if p.code == 0:
                continue
            found = first_violation(p.out)
            if p.code == 1 and found:
                label = found[0]
                status = ("caught" if label == row.expect
                          or row.expect == "miss" else "wrong")
                return RowResult(row, status, label=label, run=run)
            tail = p.out.strip().splitlines()[-3:]
            return RowResult(row, "broken", run=run,
                             why=f"exit {p.code}: {' | '.join(tail)}")
        return RowResult(row, "missed", why=why)
    finally:
        # Back to the code as it was: the next row starts from it.
        for p in (pkg / "lib").rglob("*"):
            if p.is_file() and p not in saved:
                p.unlink()
        for p, data in saved.items():
            p.write_bytes(data)


# ------------------------------------------------------------------- tiers


class TierRuns:
    """The runs of a tier as `--list-tier` prints them: a bound, a seed, or
    a range of seeds `A..B`, a line each."""

    def __init__(self, lines: list[str]) -> None:
        self.names: set[str] = set()
        self.ranges: list[tuple[int, int]] = []
        for line in lines:
            if m := re.fullmatch(r"(\d+)\.\.(\d+)", line):
                self.ranges.append((int(m[1]), int(m[2])))
            else:
                self.names.add(line)

    def add(self, run: str) -> None:
        self.names.add(run)

    def __contains__(self, run: object) -> bool:
        if run in self.names:
            return True
        if not isinstance(run, str) or not run.isdigit():
            return False
        return any(a <= int(run) <= b for a, b in self.ranges)


def judge(
    found: list[tuple[str, str]], known: list[Known], tier_runs
) -> list[str]:
    """What is red about the violations a tier found, against known.txt."""
    errors = []
    expected = {(k.run, k.label) for k in known if k.run in tier_runs}
    seen = set(found)
    for run, label in found:
        if (run, label) not in expected:
            errors.append(f"new violation [{label}] on {run}")
    for run, label in sorted(expected - seen):
        errors.append(f"known violation [{label}] on {run} did not show: "
                      "take its line out of known.txt")
    return errors


def dirty_refusal(
    command: str, check: bool, allow: bool, porcelain: str
) -> str | None:
    """Why a run refuses a tree whose lib/ has changes, or None.

    Only a full run of the mutations refuses: another session's edit would
    move the code under a mutant. push, full and mutations --check run on the
    tree as it is, which is how they are run before a commit.
    """
    if command == "mutations" and not check and not allow and porcelain:
        return ("lib/ of the packages has changes; commit them, or pass "
                "--allow-dirty-lib to measure the mutations on them")
    return None


def lib_status(repo: pathlib.Path) -> str:
    r = subprocess.run(
        ["git", "status", "--porcelain", "--",
         *(f"packages/{p}/lib" for p in PACKAGES)],
        cwd=repo,
        capture_output=True,
        text=True,
    )
    return r.stdout


def _tables(tool: Tool, repo: pathlib.Path) -> tuple[list[Row], list[Known]]:
    base = repo / tool.package / tool.tables
    rows_path, known_path = base / "mutations.txt", base / "known.txt"
    rows = parse_rows(rows_path.read_text()) if rows_path.exists() else []
    known = read_known(known_path.read_text()) if known_path.exists() else []
    return rows, known


# A tier is cut off well under the ceiling of its CI job, so the lines it
# printed, its seed-base among them, still reach the log. Both tools run in
# the one step of the gate, six minutes long.
TIER_CEILING_S = {"push": 150, "full": 3000}


def run_streamed(cmd: list[str], cwd: pathlib.Path, ceiling_s: float) -> Proc:
    """Runs cmd in a group of its own and prints its lines as they come,
    killing the group past ceiling_s."""
    p = subprocess.Popen(
        cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        start_new_session=True, text=True,
    )
    fired = threading.Event()

    def cut() -> None:
        fired.set()
        _kill_group(p.pid)

    timer = threading.Timer(ceiling_s, cut)
    timer.start()
    lines = []
    try:
        assert p.stdout is not None
        for line in p.stdout:
            print(line, end="", flush=True)
            lines.append(line)
        p.wait()
    except BaseException:
        # Ctrl-C does not reach a group of its own: take it down here.
        _kill_group(p.pid)
        p.wait()
        raise
    finally:
        timer.cancel()
    why = f"timeout after {ceiling_s} s" if fired.is_set() else None
    return Proc(None if why else p.returncode, "".join(lines), why)


def _kill_group(pid: int) -> None:
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def run_tier(
    tool: Tool,
    tier: str,
    repo: pathlib.Path,
    dart: str,
    ceiling_s: float | None = None,
) -> list[str]:
    errors = []
    with tempfile.TemporaryDirectory(prefix="invariants-tier-") as tmp:
        exe = pathlib.Path(tmp) / tool.name
        if err := build(tool, repo, dart, exe):
            return [f"{tool.name}: does not build: {err}"]
        pkg = repo / tool.package
        r = subprocess.run([str(exe), "--list-tier", tier], cwd=pkg,
                           capture_output=True, text=True)
        if r.returncode != 0:
            return [f"{tool.name}: --list-tier {tier} exit {r.returncode}: "
                    f"{r.stderr.strip()}"]
        tier_runs = TierRuns(r.stdout.split())
        start = time.monotonic()
        p = run_streamed([str(exe), "--tier", tier], pkg,
                         ceiling_s or TIER_CEILING_S[tier])
        print(f"{tool.name} {tier}: {time.monotonic() - start:.1f} s, "
              f"exit {p.code if p.why is None else p.why}")
        if p.why is not None:
            return [f"{tool.name}: {tier} {p.why}"]
        if p.code not in (0, 1):
            return [f"{tool.name}: exit {p.code}"]
        found = []
        for line in p.out.splitlines():
            if m := VIOLATION.match(line):
                found.append((m[2] or m[3], m[1]))
        if p.code == 1 and not found:
            errors.append(f"{tool.name}: exit 1 with no violation line")
        # The full tier of the chains runs seeds from the date: a known
        # violation it met is judged, one it did not meet is not.
        for run, _ in found:
            if tool.name == "solo" and tier == "full":
                tier_runs.add(run)
        _, known = _tables(tool, repo)
        errors += [f"{tool.name}: {e}" for e in judge(found, known, tier_runs)]
    return errors


def run_mutations(
    tool: Tool, repo: pathlib.Path, dart: str, only: list[str], jobs: int
) -> list[str]:
    rows, _ = _tables(tool, repo)
    if only:
        rows = [r for r in rows if r.id in only]
        missing = set(only) - {r.id for r in rows}
        if missing:
            return [f"{tool.name}: no rows {sorted(missing)}"]
    if not rows:
        return []
    copies: list[pathlib.Path] = []
    results = []
    try:
        for _ in range(min(jobs, len(rows))):
            copies.append(make_copy(repo, dart))
        free = list(copies)

        def one(row: Row) -> RowResult:
            copy = free.pop()
            try:
                return run_row(row, copy, tool, dart)
            finally:
                free.append(copy)

        pool = concurrent.futures.ThreadPoolExecutor(len(copies))
        try:
            for r in pool.map(one, rows):
                print(r, flush=True)
                results.append(r)
        finally:
            # Ctrl-C drops the rows not started yet instead of waiting for
            # every one of them.
            pool.shutdown(wait=True, cancel_futures=True)
    finally:
        for c in copies:
            remove_copy(c)
    return [f"{tool.name}: {r}" for r in results if not r.ok]


def check_tables(tool: Tool, repo: pathlib.Path) -> list[str]:
    rows, known = _tables(tool, repo)
    return [f"{tool.name}: {e}" for e in check_rows(rows, repo, tool, known)]


def missing_entries(tools: list[Tool], repo: pathlib.Path) -> list[str]:
    """A tool whose entry is gone: a rename must not pass as green."""
    return [f"{t.name}: no entry {t.package}/{t.entry}"
            for t in tools if not (repo / t.package / t.entry).exists()]


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("command", choices=["push", "full", "mutations"])
    ap.add_argument("--tool", choices=sorted(TOOLS))
    ap.add_argument("--only", action="append", default=[])
    ap.add_argument("--jobs", type=int, default=2)
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--allow-dirty-lib", action="store_true")
    a = ap.parse_args(argv)
    tools = [TOOLS[a.tool]] if a.tool else list(TOOLS.values())
    if missing := missing_entries(tools, ROOT):
        for e in missing:
            print("RED " + e, file=sys.stderr)
        print("invariants: red")
        return 1
    dart = dart_command()
    porcelain = lib_status(ROOT)
    print("lib/ of the packages: " + ("clean" if not porcelain else ""))
    if porcelain:
        print(porcelain, end="")
    if why := dirty_refusal(a.command, a.check, a.allow_dirty_lib, porcelain):
        print(why, file=sys.stderr)
        return 2
    errors: list[str] = []
    for tool in tools:
        if a.command in ("push", "full"):
            errors += run_tier(tool, a.command, ROOT, dart)
        if a.command == "push" or (a.command == "mutations" and a.check):
            errors += check_tables(tool, ROOT)
        if a.command == "mutations" and not a.check:
            errors += check_tables(tool, ROOT)
            if not errors:
                errors += run_mutations(tool, ROOT, dart, a.only, a.jobs)
    for e in errors:
        print("RED " + e, file=sys.stderr)
    print("invariants: " + ("red" if errors else "green"))
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
