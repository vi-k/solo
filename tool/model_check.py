#!/usr/bin/env python3
"""Runs TLC on one configuration of the TLA+ model of the solo queue.

Run from the repository root:

    python3 tool/model_check.py run NAME [--workers N|auto] [--heap MB]
    python3 tool/model_check.py mutations [--shard K/N] [--tier push|full]
        [--kind inv|live] [--only NAME ...] [--jobs J] [--heap MB]
    python3 tool/model_check.py tier push [--shard K/N] [--jobs J] [--heap MB]
    python3 tool/model_check.py tier full --item ITEM [--jobs J] [--heap MB]
    python3 tool/model_check.py trace check FILE... [--mut NAME] [--jobs J]
        [--heap MB]
    python3 tool/model_check.py trace fixtures [--jobs J] [--heap MB]
    python3 tool/model_check.py trace fresh [--size push|full] [--seeds LIST]
        [--jobs J] [--heap MB]
    python3 tool/model_check.py trace push|full [--jobs J] [--heap MB]
    python3 tool/model_check.py trace mutations [--only NAME ...] [--measure]
        [--jobs J] [--heap MB]
    python3 tool/model_check.py trace update-reference [--jobs J] [--heap MB]

NAME is a file in `model/solo/` without `.cfg`: `queue`, `small`, `livefix`.
The exit code of `run` is 0 only when TLC said "No error has been found".

`mutations` runs the rows of `model/solo/mutations.txt`, one TLC thread each,
J rows at once (by default the number of cores), HEAP megabytes each (by
default three quarters of the machine's memory, shared by J). The exit code is
0 only when every row is caught by its own invariant or property and, for an
invariant, by a trace of the length in the table. A part left empty by
`--shard` is green; a filter that leaves no row at all is an error.

`tier` is what CI runs. `tier push` is the job `model` of `gate.yml`: `queue`
in part 1 (or with no shard), then the push rows of the table in part K of N.
`tier full` is one job of `model-full.yml`: ITEM is `small`, `lane`, `two`,
`pool`, `both`, `livefix` or `frames`, `mutations` for the full rows of the
table, or `trace` for `trace full`.
A configuration of a tier runs on J threads, by default on every core.
`livep` is in no tier: it is run by hand.

`trace` checks logs of the real code against the model, J logs at once (by
default the cores, up to six), one TLC thread each; `tool/model_trace.py`
says how.

TLC is the one pinned file, `tla2tools.jar` v1.7.4. `TLA2TOOLS` names a copy
of it; without that the runner keeps one in `~/.cache/solo-model/`, fetching
it from `TLA2TOOLS_URL` (by default the GitHub release) when it is missing.
A file whose SHA-256 differs from the pinned one is never run and never
deleted. `MODEL_LOG_DIR` names the directory for the full TLC output, one
`<name>.txt` for each run (`<name>-<kind>.txt` for a mutation); without it the
output goes to a fresh temporary directory.

Only the standard library is used. Java 11 or newer is required.
"""

import argparse
import concurrent.futures
import dataclasses
import hashlib
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODEL_DIR = ROOT / "model" / "solo"
SPEC = "SoloQueue.tla"
DOWNLOAD_TIMEOUT = 60
FULL_ITEMS = (
    "small", "lane", "two", "pool", "both", "livefix", "frames",
    "mutations", "trace",
)

JAR_SHA256 = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"
JAR_URL = (
    "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/"
    "tla2tools.jar"
)


@dataclasses.dataclass(frozen=True)
class Verdict:
    # One of: ok, invariant, temporal, deadlock, parse_error,
    # out_of_memory, unknown.
    kind: str
    invariant: str | None = None
    steps: int | None = None
    generated: int | None = None
    distinct: int | None = None
    depth: int | None = None


def _int(pattern: str, text: str) -> int | None:
    m = re.search(pattern, text, re.M)
    return int(m.group(1)) if m else None


def parse_tlc_output(text: str) -> Verdict:
    """Reads the output of TLC. Anything unrecognised is `unknown`."""
    counts = dict(
        generated=_int(r"^(\d+) states generated", text),
        distinct=_int(r"^\d+ states generated, (\d+) distinct states", text),
        depth=_int(r"^The depth of the complete state graph search is (\d+)",
                   text),
    )
    states = re.findall(r"^State (\d+): (.*)$", text, re.M)
    steps = sum(
        1 for _, rest in states
        if not rest.startswith(("Stuttering", "Back to state"))
    )
    if re.search(r"OutOfMemoryError|Java ran out of memory|Out Of Memory",
                 text):
        return Verdict("out_of_memory")
    if re.search(r"Parse Error|Semantic errors|semantic analysis failed",
                 text):
        return Verdict("parse_error")
    m = re.search(r"^Error: Invariant (\S+) is violated", text, re.M)
    if m:
        return Verdict("invariant", m.group(1), steps, **counts)
    if re.search(r"^Error: Temporal properties were violated", text, re.M):
        return Verdict("temporal", None, steps, **counts)
    if re.search(r"^Error: Deadlock reached", text, re.M):
        return Verdict("deadlock", None, steps, **counts)
    if (
        re.search(r"^Model checking completed\. No error has been found",
                  text, re.M)
        and None not in counts.values()
    ):
        return Verdict("ok", **counts)
    return Verdict("unknown")


def _section(text: str, pattern: str) -> bool:
    return any(
        re.match(pattern, line)
        for line in text.splitlines()
        if not line.lstrip().startswith("\\*")
    )


def has_properties(text: str) -> bool:
    return _section(text, r"\s*PROPERT(Y|IES)\b")


def check_config(text: str) -> None:
    """Refuses SYMMETRY together with PROPERTIES: TLC would miss violations."""
    if _section(text, r"\s*SYMMETRY\b") and has_properties(text):
        raise ValueError(
            "SYMMETRY and PROPERTIES in one configuration: TLC does not "
            "check liveness soundly under symmetry"
        )


def java_binary() -> str:
    """`$JAVA_HOME/bin/java` when JAVA_HOME is set, else `java` from PATH."""
    home = os.environ.get("JAVA_HOME")
    return str(pathlib.Path(home) / "bin" / "java") if home else "java"


def java_major(version_text: str) -> int:
    """The major version from the output of `java -version`."""
    m = re.search(r'version "(\d+)(?:\.(\d+))?', version_text)
    if not m:
        raise ValueError(f"no Java version in: {version_text!r}")
    first = int(m.group(1))
    if first == 1 and m.group(2) is not None:
        return int(m.group(2))
    return first


def cache_dir() -> pathlib.Path:
    return pathlib.Path.home() / ".cache" / "solo-model"


def _sha256(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _verify(path: pathlib.Path) -> pathlib.Path:
    if not path.is_file():
        raise RuntimeError(f"tla2tools.jar not found: {path}")
    actual = _sha256(path)
    if actual != JAR_SHA256:
        raise RuntimeError(
            f"{path} has SHA-256 {actual}, expected {JAR_SHA256}: "
            "refusing to run another TLC"
        )
    return path


def tlc_jar() -> pathlib.Path:
    """The pinned `tla2tools.jar`, checked against its SHA-256."""
    given = os.environ.get("TLA2TOOLS")
    if given:
        return _verify(pathlib.Path(given))
    cache = cache_dir()
    target = cache / f"tla2tools-{JAR_SHA256}.jar"
    if target.exists():
        return _verify(target)
    cache.mkdir(parents=True, exist_ok=True)
    url = os.environ.get("TLA2TOOLS_URL") or JAR_URL
    fd, tmp_name = tempfile.mkstemp(dir=cache, prefix=".download-")
    tmp = pathlib.Path(tmp_name)
    try:
        try:
            with os.fdopen(fd, "wb") as out, urllib.request.urlopen(
                url, timeout=DOWNLOAD_TIMEOUT
            ) as src:
                shutil.copyfileobj(src, out)
        except OSError as e:
            raise RuntimeError(f"cannot download {url}: {e}") from e
        _verify(tmp)
        os.replace(tmp, target)
    finally:
        tmp.unlink(missing_ok=True)
    return target


def default_heap_mb(jobs: int = 1) -> int:
    """Three quarters of the machine's memory, shared by `jobs` runs."""
    total = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    return max(512, int(total * 3 / 4 / jobs / (1 << 20)))


def tlc_command(
    cfg: pathlib.Path,
    *,
    workers: int | str,
    heap_mb: int,
    final_liveness: bool,
    metadir: pathlib.Path,
    tmpdir: pathlib.Path,
    spec: str = SPEC,
) -> list[str]:
    """The whole java command line for one TLC run, to run where `spec` is
    (MODEL_DIR for the model's own configurations)."""
    cmd = [
        java_binary(),
        "-XX:+UseParallelGC",
        f"-Xmx{heap_mb}m",
        # Each run unpacks the standard modules into its own directory:
        # several TLC starting at once race on a shared one.
        f"-Djava.io.tmpdir={tmpdir}",
        "-cp",
        str(tlc_jar()),
        "tlc2.TLC",
        "-deadlock",
        "-workers",
        str(workers),
        "-metadir",
        str(metadir),
    ]
    if final_liveness:
        cmd += ["-lncheck", "final"]
    # The spec is named relative to the directory the command runs in:
    # given by an absolute path, TLC fails to find the configuration file.
    cmd += ["-config", str(cfg), spec]
    return cmd


def run_tlc(
    cfg_text: str,
    *,
    name: str,
    workers: int | str,
    heap_mb: int,
    final_liveness: bool,
    spec: str = SPEC,
    cwd: pathlib.Path = MODEL_DIR,
    log_dir: pathlib.Path | None = None,
) -> tuple[Verdict, pathlib.Path]:
    """Runs TLC on a configuration of `spec` in `cwd`; returns the verdict
    and the full output, written to `log_dir` when it is given."""
    check_config(cfg_text)
    tlc_jar()
    log_root = os.environ.get("MODEL_LOG_DIR")
    if log_dir is not None:
        log_dir.mkdir(parents=True, exist_ok=True)
    elif log_root:
        log_dir = pathlib.Path(log_root)
        log_dir.mkdir(parents=True, exist_ok=True)
    else:
        log_dir = pathlib.Path(tempfile.mkdtemp(prefix="solo-model-log-"))
    log = log_dir / f"{name}.txt"
    work = pathlib.Path(tempfile.mkdtemp(prefix="solo-model-"))
    try:
        cfg = work / f"{name}.cfg"
        cfg.write_text(cfg_text)
        tmpdir = work / "jtmp"
        tmpdir.mkdir()
        cmd = tlc_command(
            cfg,
            workers=workers,
            heap_mb=heap_mb,
            final_liveness=final_liveness,
            metadir=work / "states",
            tmpdir=tmpdir,
            spec=spec,
        )
        with log.open("w") as out:
            proc = subprocess.run(
                cmd, stdout=out, stderr=subprocess.STDOUT, cwd=cwd
            )
    finally:
        shutil.rmtree(work, ignore_errors=True)
    verdict = parse_tlc_output(log.read_text(errors="replace"))
    if verdict.kind == "ok" and proc.returncode != 0:
        verdict = Verdict("unknown")
    return verdict, log


ACCS_FORM = re.compile(
    r"(none|debounce|throttle|late)/(join|replace|adjacent)(/cn)?"
)


@dataclasses.dataclass(frozen=True)
class Mutation:
    name: str
    kind: str  # "inv" or "live"
    base: str  # a configuration of MODEL_DIR, without ".cfg"
    setup: str  # the value of SETUP
    accs: str  # "all", "none", "TIMING/POLICY" or "TIMING/POLICY/cn"
    expected: str  # the invariant or the property that catches it
    steps: int | None  # the states of the trace; None for "live"
    tier: str  # "push" or "full"

    @property
    def key(self) -> str:
        return f"{self.name}-{self.kind}"


def _parse_row(fields: list[str]) -> Mutation:
    if len(fields) != 8:
        raise ValueError(f"{len(fields)} fields instead of 8")
    name, kind, base, setup, accs, expected, steps, tier = fields
    if kind not in ("inv", "live"):
        raise ValueError(f"unknown kind {kind!r}")
    if setup not in ("pool", "lane", "both"):
        raise ValueError(f"unknown setup {setup!r}")
    if accs not in ("all", "none") and not ACCS_FORM.fullmatch(accs):
        raise ValueError(f"unknown accs {accs!r}")
    if tier not in ("push", "full"):
        raise ValueError(f"unknown tier {tier!r}")
    if kind == "live":
        if steps != "-":
            raise ValueError("a live row has '-' for steps")
        count = None
    elif steps.isdigit():
        count = int(steps)
    else:
        raise ValueError(f"steps {steps!r} is not a number")
    return Mutation(name, kind, base, setup, accs, expected, count, tier)


def load_mutations(path: pathlib.Path) -> list[Mutation]:
    """Reads the table; a bad row is a `ValueError` with its line number."""
    rows: list[Mutation] = []
    seen: set[str] = set()
    for number, line in enumerate(path.read_text().splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        try:
            row = _parse_row(line.split())
            if row.key in seen:
                raise ValueError(f"{row.key} is already in the table")
        except ValueError as e:
            raise ValueError(f"{path.name}, line {number}: {e}") from None
        seen.add(row.key)
        rows.append(row)
    return rows


def _set_line(text: str, key: str, value: str) -> str:
    """Replaces `KEY = ...`; a missing line is an error, not a no-op."""
    text, count = re.subn(
        rf"^([ \t]*){key}[ \t]*=.*$",
        lambda m: f"{m.group(1)}{key} = {value}",
        text,
        flags=re.M,
    )
    if count == 0:
        raise ValueError(f"no {key} line in the base configuration")
    return text


def mutation_config(base_text: str, m: Mutation) -> str:
    """The base configuration with the mutation, its setup and accumulator."""
    text = _set_line(base_text, "MUT", f'"{m.name}"')
    text = _set_line(text, "SETUP", f'"{m.setup}"')
    if m.accs == "none":
        text = _set_line(text, "ACCS", "{}")
    elif m.accs != "all":
        timing, policy, *cn = m.accs.split("/")
        text = _set_line(text, "ATIMES", f'{{"{timing}"}}')
        text = _set_line(text, "APOLS", f'{{"{policy}"}}')
        if cn:
            text = _set_line(text, "ACNS", "{TRUE}")
    if m.kind == "live":
        text, count = re.subn(
            r"^PROPERTIES[ \t]*\n(?:[ \t]+\S.*(?:\n|\Z))*",
            lambda _: f"PROPERTIES\n  {m.expected}\n",
            text,
            flags=re.M,
        )
        if count == 0:
            raise ValueError("no PROPERTIES line in the base configuration")
    return text


def shard(items: list, k: int, n: int) -> list:
    """Part `k` of `n` (counting from 1): item `i` goes to part `i % n + 1`."""
    return [x for i, x in enumerate(items) if i % n + 1 == k]


def run_mutation(
    m: Mutation, *, heap_mb: int
) -> tuple[Verdict, pathlib.Path]:
    """One TLC thread; no final liveness check, TLC finds the cycle early."""
    base_text = (MODEL_DIR / f"{m.base}.cfg").read_text()
    return run_tlc(
        mutation_config(base_text, m),
        name=m.key,
        workers=1,
        heap_mb=heap_mb,
        final_liveness=False,
    )


def caught(m: Mutation, v: Verdict) -> bool:
    """Caught by its own invariant with its own trace, or by a property."""
    if m.kind == "live":
        return v.kind == "temporal"
    return (
        v.kind == "invariant"
        and v.invariant == m.expected
        and v.steps == m.steps
    )


def _select(args: argparse.Namespace) -> list[Mutation]:
    rows = load_mutations(MODEL_DIR / "mutations.txt")
    if args.tier:
        rows = [m for m in rows if m.tier == args.tier]
    if args.kind:
        rows = [m for m in rows if m.kind == args.kind]
    if args.only:
        unknown = set(args.only) - {m.name for m in rows}
        if unknown:
            raise ValueError(f"not in the table: {sorted(unknown)}")
        rows = [m for m in rows if m.name in args.only]
    if not rows:
        raise ValueError("no rows selected")
    if args.shard:
        # More parts than rows leaves some parts empty, and that is fine.
        rows = shard(rows, *_shard_arg(args.shard))
    return rows


def _shard_arg(text: str) -> tuple[int, int]:
    k, _, n = text.partition("/")
    if not (k.isdigit() and n.isdigit() and 1 <= int(k) <= int(n)):
        raise ValueError("--shard is K/N with 1 <= K <= N")
    return int(k), int(n)


def _mutations_command(args: argparse.Namespace) -> int:
    rows = _select(args)
    if not rows:
        print("0 of 0 caught")
        return 0
    jobs = max(1, min(args.jobs or os.cpu_count() or 1, len(rows)))
    heap = args.heap if args.heap is not None else default_heap_mb(jobs)
    # Once, before the pool: on an empty cache the threads would race to
    # download the same file.
    tlc_jar()

    def one(m: Mutation) -> tuple[Mutation, Verdict, pathlib.Path, float]:
        started = time.monotonic()
        verdict, log = run_mutation(m, heap_mb=heap)
        return m, verdict, log, time.monotonic() - started

    failed = 0
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=jobs)
    try:
        futures = [pool.submit(one, m) for m in rows]
        for future in futures:
            m, v, log, seconds = future.result()
            ok = caught(m, v)
            failed += not ok
            got = f"{v.invariant or v.kind} ({v.steps} states)"
            want = f"{m.expected} ({m.steps or '-'} states)"
            print(
                f"{'caught' if ok else 'MISSED':6} {m.name:20} {m.kind:4} "
                f"want {want}, got {got}, {seconds:.0f}s  {log}",
                flush=True,
            )
    except BaseException:
        # The rows not started yet are dropped, and the error is reported
        # now rather than after the TLC runs already under way.
        pool.shutdown(wait=False, cancel_futures=True)
        raise
    pool.shutdown()
    print(f"{len(rows) - failed} of {len(rows)} caught")
    return 1 if failed else 0


def _run_config(name: str, *, workers: int | str, heap: int | None) -> int:
    """`run NAME`: 0 when TLC found no error, 1 when it did, 2 on refusal."""
    cfg_path = MODEL_DIR / f"{name}.cfg"
    if not cfg_path.is_file():
        print(f"model_check: no such configuration: {cfg_path}",
              file=sys.stderr)
        return 2
    text = cfg_path.read_text()
    try:
        verdict, log = run_tlc(
            text,
            name=name,
            workers=workers,
            heap_mb=heap if heap is not None else default_heap_mb(),
            final_liveness=has_properties(text),
        )
    except (RuntimeError, ValueError) as e:
        print(f"model_check: {e}", file=sys.stderr)
        return 2
    print(f"{name}: {verdict}", flush=True)
    print(f"output: {log}", flush=True)
    return 0 if verdict.kind == "ok" else 1


def _guarded_mutations(args: argparse.Namespace) -> int:
    try:
        return _mutations_command(args)
    except (RuntimeError, ValueError) as e:
        print(f"model_check: {e}", file=sys.stderr)
        return 2


def _tier_command(args: argparse.Namespace) -> int:
    """`tier push` and `tier full`: what a CI job runs."""
    rest = dict(kind=None, only=None, jobs=args.jobs, heap=args.heap)
    # J caps the threads of a configuration as it caps the rows at once.
    workers: int | str = args.jobs or "auto"
    if args.tier == "full":
        if args.item == "trace":
            # Imported here: model_trace imports this module.
            import model_trace

            return model_trace.COMMANDS["full"](
                argparse.Namespace(jobs=args.jobs, heap=args.heap)
            )
        if args.item != "mutations":
            return _run_config(args.item, workers=workers, heap=args.heap)
        return _guarded_mutations(
            argparse.Namespace(tier="full", shard=None, **rest)
        )
    codes = []
    if args.shard is None or _shard_arg(args.shard)[0] == 1:
        codes.append(_run_config("queue", workers=workers, heap=args.heap))
    codes.append(
        _guarded_mutations(
            argparse.Namespace(tier="push", shard=args.shard, **rest)
        )
    )
    return max(codes)


def _java_ok() -> bool:
    try:
        proc = subprocess.run(
            [java_binary(), "-version"], capture_output=True, text=True
        )
        major = java_major(proc.stderr + proc.stdout)
    except (OSError, ValueError) as e:
        print(f"model_check: cannot run java: {e}", file=sys.stderr)
        return False
    if major < 11:
        print(f"model_check: Java {major} found, 11 or newer needed",
              file=sys.stderr)
        return False
    return True


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    run = sub.add_parser("run", help="run TLC on model/solo/NAME.cfg")
    run.add_argument("name")
    run.add_argument(
        "--workers",
        default="auto",
        help="TLC -workers: a number or auto (default: auto)",
    )
    run.add_argument("--heap", type=int, default=None, help="-Xmx in MB")
    muts = sub.add_parser("mutations", help="run the rows of mutations.txt")
    muts.add_argument("--shard", metavar="K/N")
    muts.add_argument("--tier", choices=["push", "full"])
    muts.add_argument("--kind", choices=["inv", "live"])
    muts.add_argument("--only", nargs="+", metavar="NAME")
    muts.add_argument("--jobs", type=int, default=None)
    muts.add_argument("--heap", type=int, default=None,
                      help="-Xmx in MB for each run")
    tier = sub.add_parser("tier", help="run what a CI job runs")
    tiers = tier.add_subparsers(dest="tier", required=True)
    push = tiers.add_parser("push", help="the job model of gate.yml")
    push.add_argument("--shard", metavar="K/N")
    full = tiers.add_parser("full", help="one job of model-full.yml")
    full.add_argument("--item", required=True, choices=FULL_ITEMS)
    for each in (push, full):
        each.add_argument("--jobs", type=int, default=None)
        each.add_argument("--heap", type=int, default=None,
                          help="-Xmx in MB for each run")
    trace = sub.add_parser("trace", help="check logs of the code")
    traces = trace.add_subparsers(dest="trace", required=True)
    check = traces.add_parser("check", help="check the logs FILE...")
    check.add_argument("files", nargs="+", metavar="FILE")
    check.add_argument("--mut", default="none",
                       help="a mutation of the model (default: none)")
    fixtures = traces.add_parser(
        "fixtures", help="check model/solo/trace/fixtures/"
    )
    fresh = traces.add_parser("fresh", help="check a fresh corpus")
    fresh.add_argument("--size", choices=["push", "full"], default="push")
    fresh.add_argument("--seeds", metavar="LIST",
                       help="seeds such as 1..40,45 instead of the corpus")
    trace_push = traces.add_parser(
        "push", help="fixtures, fresh, pinned and reference corpora"
    )
    trace_full = traces.add_parser(
        "full", help="the fresh corpus of size full, then mutations"
    )
    trace_muts = traces.add_parser(
        "mutations", help="the reference corpus against the mutations"
    )
    trace_muts.add_argument("--only", nargs="+", metavar="NAME")
    trace_muts.add_argument(
        "--measure", action="store_true",
        help="print the rows of the table instead of checking them",
    )
    update = traces.add_parser(
        "update-reference", help="write the reference corpus anew"
    )
    for each in (check, fixtures, fresh, trace_push, trace_full, trace_muts,
                 update):
        each.add_argument("--jobs", type=int, default=None,
                          help="TLC runs at once (default: cores, up to 6)")
        each.add_argument("--heap", type=int, default=None,
                          help="-Xmx in MB for each run")
    args = parser.parse_args(argv)

    if args.command == "trace":
        # Imported here: model_trace imports this module.
        import model_trace

        if not _java_ok():
            return 2
        try:
            return model_trace.COMMANDS[args.trace](args)
        except (RuntimeError, ValueError) as e:
            print(f"model_check: {e}", file=sys.stderr)
            return 2

    if args.command == "tier":
        if args.tier == "push" and args.shard:
            try:
                _shard_arg(args.shard)
            except ValueError as e:
                print(f"model_check: {e}", file=sys.stderr)
                return 2
        if not _java_ok():
            return 2
        return _tier_command(args)

    if args.command == "mutations":
        if not _java_ok():
            return 2
        return _guarded_mutations(args)

    if not (MODEL_DIR / f"{args.name}.cfg").is_file():
        # Says which file is missing, before asking for Java.
        return _run_config(args.name, workers=1, heap=args.heap)
    if not _java_ok():
        return 2
    workers: int | str = (
        int(args.workers) if args.workers.isdigit() else args.workers
    )
    return _run_config(args.name, workers=workers, heap=args.heap)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
