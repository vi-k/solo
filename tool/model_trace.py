#!/usr/bin/env python3
"""Checks a log of the real solo queue against its TLA+ model.

Run from the repository root, through the runner:

    python3 tool/model_check.py trace check FILE... [--mut NAME] [--jobs N]
        [--heap MB]
    python3 tool/model_check.py trace fixtures [--jobs N] [--heap MB]

A log is a JSON file: the cores, jobs, keys and accumulators of a scenario
and the events the code went through, with a snapshot of what the code
showed after each call. `load_log` checks its format and grammar. The log
becomes the module `TraceLog`, and TLC runs `model/solo/TraceSoloQueue.tla`
on it with one worker, in a directory of its own. The log is passed only
when TLC breaks the invariant `Unfinished`: the model explained the last
event. "No error has been found" means the model could not explain an event:
the first one past the farthest it reached. Anything else from TLC is an
error, never a verdict on the log.

`trace check` prints a line for each log: `NAME: passed`, `NAME: rejected
at N (DO)` with the event and the snapshot of the code there, or `NAME:
error`; its exit code is 0 only when every log is passed. `trace fixtures`
runs `model/solo/trace/fixtures/`: every log of `pass/` must be passed and
every log of `forged/` rejected at the event its `expect.rejected_at` names.

The full TLC output of a log goes to `MODEL_LOG_DIR/<name>.txt`, or to a
fresh temporary directory the command names.

Only the standard library is used.
"""

import argparse
import concurrent.futures
import dataclasses
import json
import os
import pathlib
import re
import shutil
import tempfile

import model_check

SPEC = "TraceSoloQueue.tla"
FIXTURES = model_check.MODEL_DIR / "trace" / "fixtures"
DEFAULT_HEAP_MB = 1024

NAME = re.compile(r"[A-Za-z][A-Za-z0-9_]*")
# Values with a meaning of their own in the model: no job, key or
# accumulator may take them.
RESERVED = {"none", "nokey"}

KINDS = {
    # do: (required fields, optional fields, snapshot, may be nested)
    "enqueue": ({"job", "core", "key", "pol", "cn", "first", "ret"}, set(),
                True, True),
    "add": ({"job", "acc", "got"}, {"group"}, True, True),
    "cancel": ({"job"}, set(), True, True),
    "keep": ({"jobs"}, {"job", "acc"}, True, True),
    "end": ({"job"}, set(), False, True),
    "cancelAll": ({"force"}, set(), True, True),
    "close": ({"mode"}, set(), True, True),
    "flush": (set(), set(), False, False),
    "elapse": ({"ms"}, set(), False, False),
    "quiet": (set(), set(), True, False),
    "window": ({"job", "core", "answer", "done"}, set(), False, False),
    "start": ({"job"}, set(), False, False),
    "said": ({"core", "checked"}, {"done"}, False, False),
    "error": ({"message"}, set(), False, False),
}
POLS = {"seq", "drop", "keep", "restart"}
TIMES = {"none", "debounce", "throttle", "late"}
APOLS = {"join", "replace", "adjacent"}
CL = {"open", "draining", "cancelling", "closed"}
STAGES = {"queued", "window", "running", "done"}
OUTS = {"none", "done", "cancelled"}
WHYS = {"rules", "closed", "dup", "replaced", "manual"}


class LogError(ValueError):
    """A log that breaks the format or the grammar of a log."""


def _need(ok: bool, message: str) -> None:
    if not ok:
        raise LogError(message)


def _is_int(v: object) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _names(v: object, what: str) -> list[str]:
    _need(isinstance(v, list), f"{what} is not a list")
    for x in v:
        _need(isinstance(x, str) and NAME.fullmatch(x) is not None
              and x not in RESERVED, f"{what}: {x!r} is not a name")
    _need(len(set(v)) == len(v), f"{what} names one twice")
    return v


def _header(log: dict) -> None:
    _need(isinstance(log, dict), "a log is an object")
    known = {"name", "cores", "jobs", "keys", "accs", "events", "expect"}
    for key in ("name", "cores", "jobs", "keys", "accs", "events"):
        _need(key in log, f"no {key}")
    extra = set(log) - known
    _need(not extra, f"unknown fields {sorted(extra)}")
    _need(isinstance(log["name"], str) and log["name"] != "",
          "name is not a string")
    cores = log["cores"]
    _need(isinstance(cores, list) and 1 <= len(cores) <= 2,
          "cores: one lane, one pool or both")
    for core in cores:
        _need(isinstance(core, dict), "cores: a core is an object")
        if core.get("id") == "L":
            _need(core == {"id": "L", "kind": "lane"},
                  "cores: the lane is {id: L, kind: lane}")
        else:
            _need(set(core) == {"id", "kind", "cap"} and core["id"] == "P"
                  and core["kind"] == "pool" and _is_int(core["cap"])
                  and core["cap"] >= 1,
                  "cores: the pool is {id: P, kind: pool, cap: N}")
    ids = [c["id"] for c in cores]
    _need(ids in (["L"], ["P"], ["L", "P"]),
          "cores: no more than one lane and one pool, the lane first")
    _names(log["jobs"], "jobs")
    _names(log["keys"], "keys")
    accs = log["accs"]
    _need(isinstance(accs, dict), "accs is not an object")
    for name, acc in accs.items():
        _names([name], "accs")
        _need(isinstance(acc, dict)
              and set(acc) == {"core", "key", "time", "pol", "cn"},
              f"accs: {name} has core, key, time, pol and cn")
        _need(acc["core"] in ids, f"accs: {name} names no core of the log")
        _need(acc["key"] == "nokey" or acc["key"] in log["keys"],
              f"accs: {name} names an unknown key")
        _need(acc["time"] in TIMES, f"accs: {name} has an unknown time")
        _need(acc["pol"] in APOLS, f"accs: {name} has an unknown pol")
        _need(isinstance(acc["cn"], bool), f"accs: {name}: cn is a bool")
    _need(isinstance(log["events"], list) and log["events"],
          "a log has at least one event")
    if "expect" in log:
        expect = log["expect"]
        _need(isinstance(expect, dict) and set(expect) == {"rejected_at"}
              and _is_int(expect["rejected_at"])
              and 1 <= expect["rejected_at"] <= len(log["events"]),
              "expect is {rejected_at: N} with N an event of the log")


def _snapshot(s: object, log: dict) -> None:
    _need(isinstance(s, dict) and set(s) == {"cl", "queues", "jobs"},
          "a snapshot has cl, queues and jobs")
    _need(s["cl"] in CL, f"snapshot: unknown cl {s['cl']!r}")
    queues = s["queues"]
    ids = [c["id"] for c in log["cores"]]
    _need(isinstance(queues, dict) and sorted(queues) == sorted(ids),
          "snapshot: a queue for every core of the log")
    seen: list[str] = []
    for queue in queues.values():
        _need(isinstance(queue, list), "snapshot: a queue is a list")
        for j in queue:
            _need(j in log["jobs"], f"snapshot: unknown job {j!r}")
        seen += queue
    _need(len(seen) == len(set(seen)), "snapshot: a job queued twice")
    jobs = s["jobs"]
    _need(isinstance(jobs, dict), "snapshot: jobs is an object")
    for j, r in jobs.items():
        _need(j in log["jobs"], f"snapshot: unknown job {j!r}")
        _need(isinstance(r, dict)
              and set(r) == {"st", "out", "why", "started", "taken"},
              f"snapshot: {j} has st, out, why, started and taken")
        _need(r["st"] in STAGES, f"snapshot: {j} has an unknown st")
        _need(r["out"] in OUTS, f"snapshot: {j} has an unknown out")
        if r["out"] == "cancelled":
            _need(r["why"] in WHYS, f"snapshot: {j} has an unknown why")
            _need(isinstance(r["started"], bool),
                  f"snapshot: {j}: started is a bool")
        else:
            _need(r["why"] is None and r["started"] is None,
                  f"snapshot: {j}: why and started only when cancelled")
        _need(isinstance(r["taken"], bool), f"snapshot: {j}: taken is a bool")
        _need(r["st"] == "running" or r["taken"] is False,
              f"snapshot: {j}: taken only when running")


def _fields(e: dict, log: dict, started: set[str],
            ended: list[str]) -> None:
    """The fields of one event; `started` and `ended` as before it."""
    do = e["do"]
    jobs, keys = log["jobs"], log["keys"]
    cores = [c["id"] for c in log["cores"]]

    def job(field: str) -> str:
        _need(e[field] in jobs, f"{field}: unknown job {e[field]!r}")
        return e[field]

    def flag(field: str) -> None:
        _need(isinstance(e[field], bool), f"{field} is not a bool")

    def core() -> None:
        _need(e["core"] in cores, f"unknown core {e['core']!r}")

    def done() -> None:
        _names(e["done"], "done")
        for j in e["done"]:
            _need(j in ended, f"done: {j} has had no end")

    if do == "enqueue":
        job("job")
        job("ret")
        core()
        _need(e["key"] == "nokey" or e["key"] in keys,
              f"unknown key {e['key']!r}")
        _need(e["pol"] in POLS, f"unknown pol {e['pol']!r}")
        flag("cn")
        flag("first")
    elif do == "add":
        _need(e["acc"] in log["accs"], f"unknown acc {e['acc']!r}")
        _need(e["got"] in ("new", "merge", "refused"),
              f"unknown got {e['got']!r}")
        if e["got"] == "merge":
            _need(e["job"] is None, "a merge returns no job of its own")
            _need("group" in e, "a merge names its group")
            job("group")
        else:
            _need("group" not in e, "only a merge names a group")
            job("job")
    elif do in ("cancel", "start"):
        job("job")
    elif do == "keep":
        _need(("job" in e) != ("acc" in e), "keep names a job or an acc")
        _names(e["jobs"], "keep: jobs")
        for j in e["jobs"]:
            _need(j in jobs, f"keep: unknown job {j!r}")
        if "job" in e:
            job("job")
            _need(e["jobs"] == [e["job"]], "keep of a job names only it")
        else:
            _need(e["acc"] in log["accs"], f"unknown acc {e['acc']!r}")
    elif do == "end":
        j = job("job")
        _need(j in started, f"end of {j} before its start")
        _need(j not in ended, f"a second end of {j}")
    elif do == "cancelAll":
        flag("force")
    elif do == "close":
        _need(e["mode"] in ("cancel", "drain"), f"unknown mode {e['mode']!r}")
    elif do == "elapse":
        _need(_is_int(e["ms"]) and e["ms"] > 0, "ms is a positive number")
    elif do == "window":
        job("job")
        core()
        flag("answer")
        done()
    elif do == "said":
        core()
        flag("checked")
        _need(("done" in e) == e["checked"],
              "said names done exactly when checked")
        if e["checked"]:
            done()
    elif do == "error":
        _need(isinstance(e["message"], str), "message is not a string")


def validate(log: dict) -> dict:
    """Checks the format and the grammar of a log; returns the log.

    A broken log is a `LogError` that names its event, counted from 1.
    """
    _header(log)
    phase = "call"  # "call", "flush" or "elapse"
    callback = None  # the callback a nested call may come from
    started: set[str] = set()
    ended: list[str] = []
    events = log["events"]
    for n, e in enumerate(events, 1):
        try:
            _need(isinstance(e, dict) and e.get("do") in KINDS,
                  f"unknown do {e.get('do') if isinstance(e, dict) else e!r}")
            do = e["do"]
            required, optional, snapped, nestable = KINDS[do]
            allowed = required | optional | {"do"}
            if snapped:
                allowed |= {"snap"}
            if nestable:
                allowed |= {"in"}
            missing = required - set(e)
            _need(not missing, f"{do} without {sorted(missing)}")
            _need(not snapped or "snap" in e, f"{do} without its snapshot")
            extra = set(e) - allowed
            _need(not extra, f"{do} with {sorted(extra)}")
            _fields(e, log, started, ended)
            if snapped:
                _snapshot(e["snap"], log)
            if do == "error":
                _need(n == len(events), "error is the last event")
            elif "in" in e:
                _need(e["in"] in ("window", "said") and phase != "call"
                      and callback == e["in"],
                      f"a call in {e['in']!r} with no such callback open")
            elif nestable or do in ("flush", "elapse"):
                _need(phase == "call", f"{do} inside a {phase}")
                if do in ("flush", "elapse"):
                    phase = do
            else:
                _need(phase != "call", f"{do} outside a flush or elapse")
                if do == "window":
                    callback = "window"
                elif do == "start":
                    callback = None
                    started.add(e["job"])
                elif do == "said":
                    callback = "said" if e["checked"] else None
                else:  # quiet
                    callback = None
                    phase = "call"
            if do == "end":
                ended.append(e["job"])
        except LogError as error:
            raise LogError(f"event {n}: {error}") from None
    last = events[-1]["do"]
    _need(phase == "call" or last == "error",
          f"the log ends inside a {phase} with no quiet")
    return log


def load_log(path: pathlib.Path) -> dict:
    """Reads a log and checks it, as `validate` does."""
    try:
        log = json.loads(path.read_text())
    except (OSError, ValueError) as e:
        raise LogError(f"{path.name}: {e}") from None
    try:
        return validate(log)
    except LogError as e:
        raise LogError(f"{path.name}: {e}") from None


def _string(s: str) -> str:
    out = []
    for ch in s:
        if ch in '"\\':
            out.append("\\" + ch)
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        elif " " <= ch <= "~":
            out.append(ch)
        else:
            out.append("?")
    return '"' + "".join(out) + '"'


def tla_value(v: object) -> str:
    """A JSON value as TLA+: `null` is the string "none"."""
    if v is None:
        return '"none"'
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if _is_int(v):
        return str(v)
    if isinstance(v, str):
        return _string(v)
    if isinstance(v, list):
        return "<<" + ", ".join(tla_value(x) for x in v) + ">>"
    if isinstance(v, dict):
        if not v:
            return '[x \\in {} |-> "none"]'
        for key in v:
            if not NAME.fullmatch(key):
                raise ValueError(f"{key!r} is not a field name")
        return "[" + ", ".join(
            f"{key} |-> {tla_value(x)}" for key, x in v.items()
        ) + "]"
    raise ValueError(f"no TLA+ value for {v!r}")


def log_module(log: dict) -> str:
    """The module TraceLog: `Log`, the events, and `LogAccs`."""
    events = ",\n".join("  " + tla_value(e) for e in log["events"])
    return (
        "------------------------------ MODULE TraceLog "
        "------------------------------\n"
        "\\* Written by tool/model_trace.py from a log of the code.\n"
        f"Log == <<\n{events}\n>>\n"
        f"LogAccs == {tla_value(log['accs'])}\n"
        "======================================================="
        "======================\n"
    )


def _set(xs: list[str]) -> str:
    return "{" + ", ".join(_string(x) for x in xs) + "}"


def log_config(log: dict, mut: str = "none") -> str:
    """The configuration of TLC for a log, with the mutation MUT."""
    if not NAME.fullmatch(mut):
        raise ValueError(f"{mut!r} is not a mutation")
    ids = [c["id"] for c in log["cores"]]
    setup = {("L",): "lane", ("P",): "pool"}.get(tuple(ids), "both")
    cap = next((c["cap"] for c in log["cores"] if c["id"] == "P"), 1)
    return (
        "CONSTANTS\n"
        f"  JOBS = {_set(log['jobs'])}\n"
        f"  KEYS = {_set(log['keys'])}\n"
        '  NOKEY = "nokey"\n'
        f'  SETUP = "{setup}"\n'
        f"  PCAP = {cap}\n"
        '  POLS = {"seq", "drop", "keep", "restart"}\n'
        f"  ACCS = {_set(list(log['accs']))}\n"
        '  ATIMES = {"none", "debounce", "throttle", "late"}\n'
        '  APOLS = {"join", "replace", "adjacent"}\n'
        "  ACNS = {TRUE, FALSE}\n"
        "  MERGES = 0\n"
        f'  MUT = "{mut}"\n'
        "INIT TraceInit\n"
        "NEXT TraceNext\n"
        "INVARIANT Unfinished\n"
        "CONSTRAINT Reach\n"
    )


@dataclasses.dataclass(frozen=True)
class TraceVerdict:
    kind: str  # "passed", "rejected" or "error"
    reached: int | None  # the events the model explained
    total: int  # the events of the log
    output: pathlib.Path | None  # the full TLC output, when kept

    @property
    def rejected_at(self) -> int | None:
        """The first event the model could not explain, counted from 1."""
        if self.kind != "rejected" or self.reached is None:
            return None
        return self.reached + 1


REACHED = re.compile(r'^<<"reached", (\d+)>>$', re.M)


def parse_trace_output(text: str, total: int) -> TraceVerdict:
    """Reads the output of TLC on a log of `total` events."""
    reached = max((int(n) for n in REACHED.findall(text)), default=0)
    v = model_check.parse_tlc_output(text)
    errors = [
        line for line in text.splitlines()
        if line.startswith("Error:")
        and not line.startswith("Error: The behavior up to this point is:")
    ]
    if (
        v.kind == "invariant" and v.invariant == "Unfinished"
        and len(errors) == 1 and reached <= total
    ):
        # The last print comes before the violation or not at all: the
        # broken invariant alone says the last event was explained.
        return TraceVerdict("passed", total, total, None)
    if v.kind == "ok" and not errors and reached < total:
        return TraceVerdict("rejected", reached, total, None)
    return TraceVerdict("error", None, total, None)


def check_log(
    log: dict,
    *,
    name: str,
    mut: str = "none",
    heap_mb: int,
    out_dir: pathlib.Path | None = None,
) -> TraceVerdict:
    """Runs TLC on one log, one worker, in a directory of its own.

    The output is kept as `out_dir/<name>.txt` when `out_dir` is given.
    """
    work = pathlib.Path(tempfile.mkdtemp(prefix="solo-trace-"))
    try:
        model = work / "model"
        model.mkdir()
        for spec in (model_check.SPEC, SPEC):
            shutil.copyfile(model_check.MODEL_DIR / spec, model / spec)
        (model / "TraceLog.tla").write_text(log_module(log))
        verdict, out = model_check.run_tlc(
            log_config(log, mut),
            name=name,
            workers=1,
            heap_mb=heap_mb,
            final_liveness=False,
            spec=SPEC,
            cwd=model,
            log_dir=out_dir if out_dir is not None else work / "out",
        )
        text = out.read_text(errors="replace")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    v = parse_trace_output(text, total=len(log["events"]))
    if v.kind == "rejected" and verdict.kind != "ok":
        # "No error has been found" with a failed exit is not a verdict.
        v = TraceVerdict("error", None, v.total, None)
    return dataclasses.replace(v, output=out if out_dir is not None else None)


# The commands of tool/model_check.py.

def _log_dir() -> pathlib.Path:
    root = os.environ.get("MODEL_LOG_DIR")
    if root:
        path = pathlib.Path(root)
        path.mkdir(parents=True, exist_ok=True)
        return path
    return pathlib.Path(tempfile.mkdtemp(prefix="solo-trace-log-"))


def _snapshot_at(log: dict, at: int) -> tuple[int, dict] | None:
    """The snapshot of event `at` or, without one, of the last before it."""
    for n in range(at, 0, -1):
        snap = log["events"][n - 1].get("snap")
        if snap is not None:
            return n, snap
    return None


def _describe(name: str, log: dict | None, v: TraceVerdict,
              problem: str = "") -> str:
    if v.kind == "passed":
        return f"{name}: passed"
    if v.kind == "error" or log is None:
        line = f"{name}: error" + (f" ({problem})" if problem else "")
        if v.output:
            line += f"\n  output: {v.output}"
        return line
    at = v.rejected_at
    event = log["events"][at - 1]
    shown = {k: x for k, x in event.items() if k != "snap"}
    lines = [f"{name}: rejected at {at} ({event['do']})",
             f"  event {at}: {json.dumps(shown)}"]
    snap = _snapshot_at(log, at)
    if snap:
        lines.append(f"  snapshot of event {snap[0]}: {json.dumps(snap[1])}")
    if v.output:
        lines.append(f"  output: {v.output}")
    return "\n".join(lines)


def _run_logs(paths: list[pathlib.Path], *, mut: str, jobs: int | None,
              heap: int | None):
    """Yields (name, log or None, verdict, problem) in the order of paths."""
    out_dir = _log_dir()
    jobs = max(1, min(jobs or os.cpu_count() or 1, len(paths)))
    heap_mb = heap or min(DEFAULT_HEAP_MB, model_check.default_heap_mb(jobs))
    model_check.tlc_jar()

    def one(path: pathlib.Path):
        name = path.stem
        try:
            log = load_log(path)
        except LogError as e:
            return name, None, TraceVerdict("error", None, 0, None), str(e)
        v = check_log(log, name=name, mut=mut, heap_mb=heap_mb,
                      out_dir=out_dir)
        return name, log, v, ""

    pool = concurrent.futures.ThreadPoolExecutor(max_workers=jobs)
    try:
        for future in [pool.submit(one, p) for p in paths]:
            yield future.result()
    except BaseException:
        pool.shutdown(wait=False, cancel_futures=True)
        raise
    pool.shutdown()


def check_command(args: argparse.Namespace) -> int:
    """`trace check FILE...`: 0 only when every log is passed."""
    paths = [pathlib.Path(p) for p in args.files]
    failed = 0
    for name, log, v, problem in _run_logs(
        paths, mut=args.mut, jobs=args.jobs, heap=args.heap
    ):
        failed += v.kind != "passed"
        print(_describe(name, log, v, problem), flush=True)
    print(f"{len(paths) - failed} of {len(paths)} passed")
    return 1 if failed else 0


def fixtures_command(args: argparse.Namespace) -> int:
    """`trace fixtures`: pass/ passed, forged/ rejected where they say."""
    passing = sorted((FIXTURES / "pass").glob("*.json"))
    forged = sorted((FIXTURES / "forged").glob("*.json"))
    if not passing or not forged:
        print(f"model_check: no fixtures in {FIXTURES}")
        return 1
    failed = 0
    for name, log, v, problem in _run_logs(
        passing + forged, mut="none", jobs=args.jobs, heap=args.heap
    ):
        if log is not None and "expect" in log:
            want = log["expect"]["rejected_at"]
            ok = v.kind == "rejected" and v.rejected_at == want
            expected = f"rejected at {want}"
        else:
            ok = v.kind == "passed" and log is not None
            expected = "passed"
        failed += not ok
        verdict = _describe(name, log, v, problem)
        print(f"{'ok' if ok else 'FAIL':4} {verdict}"
              + ("" if ok else f"\n  want {expected}"), flush=True)
    total = len(passing) + len(forged)
    print(f"{total - failed} of {total} fixtures as expected")
    return 1 if failed else 0
