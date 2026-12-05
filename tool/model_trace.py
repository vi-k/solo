#!/usr/bin/env python3
"""Checks a log of the real solo queue against its TLA+ model.

Run from the repository root, through the runner:

    python3 tool/model_check.py trace check FILE... [--mut NAME] [--jobs N]
        [--heap MB]
    python3 tool/model_check.py trace fixtures [--jobs N] [--heap MB]
    python3 tool/model_check.py trace fresh [--size push|full] [--seeds LIST]
        [--jobs N] [--heap MB]
    python3 tool/model_check.py trace push [--jobs N] [--heap MB]
    python3 tool/model_check.py trace full [--jobs N] [--heap MB]
    python3 tool/model_check.py trace mutations [--only NAME...] [--measure]
        [--jobs N] [--heap MB]
    python3 tool/model_check.py trace update-reference [--jobs N] [--heap MB]

A log is a JSON file: the cores, jobs, keys and accumulators of a scenario
and the events the code went through, with a snapshot of what the code
showed after each call. `load_log` checks its format and grammar. The log
becomes the module `TraceLog`, and TLC runs `model/solo/TraceSoloQueue.tla`
on it with one worker, in a directory of its own. The log is passed only
when TLC breaks the invariant `Unfinished`: the model explained the last
event. "No error has been found" means the model could not explain an event:
the first one past the farthest it reached. Anything else from TLC is an
error, never a verdict on the log, and so is a log that ends with the event
`error`: the code failed there.

`trace check` prints a line for each log: `NAME: passed`, `NAME: rejected
at N (DO)` with the event and the snapshot of the code there, or `NAME:
error`; its exit code is 0 only when every log is passed. NAME of `--mut`
is a mutation of `model/solo/mutations.txt`. `trace fixtures` runs
`model/solo/trace/fixtures/`: every log of `pass/` must be passed, and every
log of `forged/` must say where it breaks in `expect.rejected_at` and be
rejected there.

The corpora are written by the generator of `model/solo/trace/`. `fresh`
writes one from its seeds (PUSH_SEEDS or FULL_SEEDS by size), checks it
against the known discrepancies of `model/solo/trace/known.txt` and counts
its nested calls against NESTED_MIN and the windows of its calls against
WINDOW_MIN, which `--seeds` skips: the minima are set for the corpora of the
sizes. `push` is what the gate runs: before
any TLC it reads the table `model/solo/trace/mutations.txt`, `known.txt`
(whose seeds its corpora must still have) and the reference corpus
`model/solo/trace/reference/`, whose files beyond its seeds are exactly the
targeted scenarios of the generator; then the fixtures, the fresh corpus of
size push, the targeted scenarios written anew (each must pass, as a fresh
log does), the seeds `pinned` of `known.txt` (each rejected at its event),
the reference corpus on the clean model and every targeted log of it under
the mutation it is written for, which must reject it. `full` is the fresh
corpus of size full and then `mutations`: the reference corpus against
every mutation of the model, each caught or missed as the table says;
`--measure` prints the rows instead. `update-reference` writes the
reference corpus anew and replaces the old one only when the clean model
passes every log. A known log rejected at its event is green, a known log
that passes is red.

The commands run N checks at once, by default the cores up to six. The full
TLC output of a log and the log go to `MODEL_LOG_DIR/<corpus>/<mutation>/`,
or to a fresh temporary directory the command names.

Only the standard library is used; the generator needs `dart` in PATH.
"""

import argparse
import concurrent.futures
import dataclasses
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from collections.abc import Collection, Iterator, Sequence

import model_check

SPEC = "TraceSoloQueue.tla"
DEFAULT_HEAP_MB = 1024

NAME = re.compile(r"[A-Za-z][A-Za-z0-9_]*")
# Values with a meaning of their own in the model: no job, key or
# accumulator may take them.
RESERVED = {"none", "nokey"}

KINDS = {
    # do: (required fields, optional fields, snapshot, may be nested)
    "enqueue": ({"job", "core", "key", "pol", "cn", "first"}, set(), False,
                True),
    "add": ({"acc"}, set(), False, True),
    "cancel": ({"job"}, set(), False, True),
    "keep": ({"jobs"}, {"job", "acc"}, False, True),
    "end": ({"job"}, set(), False, True),
    "cancelAll": ({"force"}, set(), False, True),
    "close": ({"mode"}, set(), False, True),
    "ret": (set(), {"job", "got", "group"}, True, True),
    "line": ({"kind", "done", "back"}, set(), False, False),
    "fin": ({"job", "done", "back"}, set(), False, False),
    "heard": ({"job", "done", "back"}, set(), False, False),
    "flush": (set(), set(), False, False),
    "elapse": ({"ms"}, set(), False, False),
    "quiet": (set(), set(), True, False),
    "window": ({"job", "core", "answer", "done", "back"}, set(), False,
               False),
    "start": ({"job"}, set(), False, False),
    "said": ({"core", "done", "back"}, set(), False, False),
    "error": ({"message"}, set(), False, False),
}
POLS = {"seq", "drop", "keep", "restart"}
TIMES = {"none", "debounce", "throttle", "late"}
APOLS = {"join", "replace", "adjacent"}
CL = {"open", "draining", "cancelling", "closed"}
STAGES = {"queued", "window", "running", "out", "done"}
# The calls: each one but `end` is closed by its `ret`.
CALLS = {"enqueue", "add", "cancel", "keep", "end", "cancelAll", "close"}
# The callbacks of a pass a call may come from, and the windows of a call.
PASS_WINDOWS = ("window", "said")
CALL_WINDOWS = ("line", "fin", "heard")
LINE_KINDS = {"enqueue", "refused", "remove", "refusal", "restart", "close",
              "move"}
OUTS = {"none", "done", "cancelled"}
WHYS = {"rules", "closed", "dup", "replaced", "manual"}


class LogError(ValueError):
    """A log that breaks the format or the grammar of a log."""


def _need(ok: bool, message: str) -> None:
    if not ok:
        raise LogError(message)


def _is_int(v: object) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _in(v: object, options) -> bool:
    """`v` is a string among `options`: a list or an object is never one."""
    return isinstance(v, str) and v in options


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
        _need(_in(acc["core"], ids), f"accs: {name} names no core of the log")
        _need(acc["key"] == "nokey" or _in(acc["key"], log["keys"]),
              f"accs: {name} names an unknown key")
        _need(_in(acc["time"], TIMES), f"accs: {name} has an unknown time")
        _need(_in(acc["pol"], APOLS), f"accs: {name} has an unknown pol")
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
    _need(_in(s["cl"], CL), f"snapshot: unknown cl {s['cl']!r}")
    queues = s["queues"]
    ids = [c["id"] for c in log["cores"]]
    _need(isinstance(queues, dict) and sorted(queues) == sorted(ids),
          "snapshot: a queue for every core of the log")
    seen: list[str] = []
    for queue in queues.values():
        _need(isinstance(queue, list), "snapshot: a queue is a list")
        for j in queue:
            _need(_in(j, log["jobs"]), f"snapshot: unknown job {j!r}")
        seen += queue
    _need(len(seen) == len(set(seen)), "snapshot: a job queued twice")
    jobs = s["jobs"]
    _need(isinstance(jobs, dict), "snapshot: jobs is an object")
    for j, r in jobs.items():
        _need(j in log["jobs"], f"snapshot: unknown job {j!r}")
        _need(isinstance(r, dict)
              and set(r) == {"st", "out", "why", "started", "taken"},
              f"snapshot: {j} has st, out, why, started and taken")
        _need(_in(r["st"], STAGES), f"snapshot: {j} has an unknown st")
        _need(_in(r["out"], OUTS), f"snapshot: {j} has an unknown out")
        if r["out"] == "cancelled":
            _need(_in(r["why"], WHYS), f"snapshot: {j} has an unknown why")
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
        _need(_in(e[field], jobs), f"{field}: unknown job {e[field]!r}")
        return e[field]

    def flag(field: str) -> None:
        _need(isinstance(e[field], bool), f"{field} is not a bool")

    def core() -> None:
        _need(_in(e["core"], cores), f"unknown core {e['core']!r}")

    def done() -> None:
        _names(e["done"], "done")
        for j in e["done"]:
            _need(j in ended, f"done: {j} has had no end")
        _names(e["back"], "back")
        for j in e["back"]:
            _need(j in ended, f"back: {j} has had no end")
            _need(j not in e["done"], f"back: {j} is done")

    if do == "enqueue":
        job("job")
        core()
        _need(e["key"] == "nokey" or _in(e["key"], keys),
              f"unknown key {e['key']!r}")
        _need(_in(e["pol"], POLS), f"unknown pol {e['pol']!r}")
        flag("cn")
        flag("first")
    elif do == "add":
        _need(_in(e["acc"], log["accs"]), f"unknown acc {e['acc']!r}")
    elif do in ("cancel", "start", "fin", "heard"):
        job("job")
        if do in ("fin", "heard"):
            done()
    elif do == "line":
        _need(_in(e["kind"], LINE_KINDS), f"unknown kind {e['kind']!r}")
        done()
    elif do == "keep":
        _need(("job" in e) != ("acc" in e), "keep names a job or an acc")
        _names(e["jobs"], "keep: jobs")
        for j in e["jobs"]:
            _need(_in(j, jobs), f"keep: unknown job {j!r}")
        if "job" in e:
            job("job")
            _need(e["jobs"] == [e["job"]], "keep of a job names only it")
        else:
            _need(_in(e["acc"], log["accs"]), f"unknown acc {e['acc']!r}")
    elif do == "end":
        j = job("job")
        _need(j in started, f"end of {j} before its start")
        _need(j not in ended, f"a second end of {j}")
    elif do == "cancelAll":
        flag("force")
    elif do == "close":
        _need(_in(e["mode"], ("cancel", "drain")),
              f"unknown mode {e['mode']!r}")
    elif do == "elapse":
        _need(_is_int(e["ms"]) and e["ms"] > 0, "ms is a positive number")
    elif do == "window":
        job("job")
        core()
        flag("answer")
        done()
    elif do == "said":
        core()
        done()
    elif do == "error":
        _need(isinstance(e["message"], str), "message is not a string")


def _ret(e: dict, call: dict, log: dict) -> None:
    """The fields of the `ret` of `call`: what the call gave back."""
    do = call["do"]
    _need(e.get("in") == call.get("in"),
          f"a ret in {e.get('in')!r} of a call in {call.get('in')!r}")

    def job(field: str) -> None:
        _need(_in(e[field], log["jobs"]),
              f"{field}: unknown job {e[field]!r}")

    given = set(e) & {"job", "got", "group"}
    if do == "enqueue":
        _need(given == {"job"}, "the ret of an enqueue names its job")
        job("job")
    elif do == "add":
        _need("got" in e, "the ret of an add says what it got")
        _need(_in(e["got"], ("new", "merge", "refused")),
              f"unknown got {e['got']!r}")
        if e["got"] == "merge":
            _need(given == {"got", "group"},
                  "the ret of a merge names its group and no job")
            job("group")
        else:
            _need(given == {"got", "job"},
                  "the ret of a new or refused add names its job")
            job("job")
    else:
        _need(not given, f"the ret of a {do} names no job")


def validate(log: dict) -> dict:
    """Checks the format and the grammar of a log; returns the log.

    A broken log is a `LogError` that names its event, counted from 1; a
    value of the wrong type is one too, never a `TypeError`.
    """
    try:
        _header(log)
    except (TypeError, KeyError, AttributeError) as error:
        raise LogError(
            f"header: a value of the wrong type ({error})"
        ) from None
    phase = "call"  # "call", "flush" or "elapse"
    callback = None  # the callback a nested call may come from
    outer = None  # the open call of the first level: from a pass or none
    window = None  # the window of `outer` a nested call may come from
    inner = None  # the open nested call, closed by the next event
    started: set[str] = set()
    ended: list[str] = []
    events = log["events"]
    for n, e in enumerate(events, 1):
        try:
            _need(isinstance(e, dict) and _in(e.get("do"), KINDS),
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
            elif inner is not None:
                _need(do == "ret", f"{do} where a nested call returns")
                _ret(e, inner, log)
                inner = None
            elif do == "ret":
                _need(outer is not None, "a ret with no call open")
                _ret(e, outer, log)
                outer = window = None
            elif do in CALL_WINDOWS:
                _need(outer is not None, f"{do} with no call open")
                window = do
            elif "in" in e and _in(e["in"], CALL_WINDOWS):
                _need(outer is not None and window == e["in"],
                      f"a call in {e['in']!r} with no such window open")
                if do != "end":
                    inner = e
            elif outer is not None:
                _need(False, f"{do} inside an open call")
            elif "in" in e:
                _need(_in(e["in"], PASS_WINDOWS) and phase != "call"
                      and callback == e["in"],
                      f"a call in {e['in']!r} with no such callback open")
                if do != "end":
                    outer = e
            elif nestable or do in ("flush", "elapse"):
                _need(phase == "call", f"{do} inside a {phase}")
                if do in ("flush", "elapse"):
                    phase = do
                elif do != "end":
                    outer = e
            else:
                _need(phase != "call", f"{do} outside a flush or elapse")
                if do == "window":
                    callback = "window"
                elif do == "start":
                    callback = None
                    started.add(e["job"])
                elif do == "said":
                    callback = "said"
                else:  # quiet
                    callback = None
                    phase = "call"
            if do == "end":
                ended.append(e["job"])
        except LogError as error:
            raise LogError(f"event {n}: {error}") from None
        except (TypeError, KeyError, AttributeError) as error:
            raise LogError(
                f"event {n}: a value of the wrong type ({error})"
            ) from None
    last = events[-1]["do"]
    _need(outer is None or last == "error",
          "the log ends inside a call with no ret")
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


def _with_upto(events: list[dict]) -> list[dict]:
    """The events, each call but `end` with `upto`: the number of its `ret`,
    counted from 1, or 0 in a log that ends before it."""
    out = [dict(e) for e in events]
    open_calls: list[int] = []
    for n, e in enumerate(out):
        if e["do"] == "ret":
            out[open_calls.pop()]["upto"] = n + 1
        elif e["do"] in CALLS and e["do"] != "end":
            e["upto"] = 0
            open_calls.append(n)
    return out


def log_module(log: dict) -> str:
    """The module TraceLog: `Log`, the events with `upto` on each call, and
    `LogAccs`."""
    events = ",\n".join(
        "  " + tla_value(e) for e in _with_upto(log["events"]))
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
        '  FRAMES = {"keep", "all", "close", "remove", "refuse"}\n'
        "  WINDOWS = TRUE\n"
        # TLC computes every constant definition before the search, and
        # Sym of sixteen jobs takes half an hour; a log has no symmetry.
        "  Sym = {}\n"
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


def code_error(log: dict) -> str | None:
    """The message of the closing event `error`, or None without one."""
    last = log["events"][-1]
    return last["message"] if last.get("do") == "error" else None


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
    A log that ends with the event `error` is an error without TLC: the
    code failed there, and no model can say anything of the rest.
    """
    if code_error(log) is not None:
        return TraceVerdict("error", None, len(log["events"]), None)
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


# The corpora.

TRACE_DIR = model_check.MODEL_DIR / "trace"
FIXTURES = TRACE_DIR / "fixtures"
REFERENCE_DIR = TRACE_DIR / "reference"
KNOWN = TRACE_DIR / "known.txt"
TRACE_MUTATIONS = TRACE_DIR / "mutations.txt"

# The seeds of the fresh corpora and of the reference corpus: apart, or
# `push` would run some logs twice, and a known discrepancy of the fresh
# corpus would keep the reference from being built.
PUSH_SEEDS = range(1, 41)
FULL_SEEDS = range(1, 401)
REFERENCE_SEEDS: tuple[int, ...] = tuple(range(1001, 1061))
# The fewest nested calls a fresh corpus of size push must have, by the
# callback they come from: a changed text of the line would switch them
# off without a word. Half of what the first green run of PUSH_SEEDS
# counted (window 31, said 18), at least 5.
NESTED_MIN = {"window": 15, "said": 9, "line": 20, "fin": 10, "heard": 5}
# The fewest windows of each kind the calls of a fresh corpus of size push
# must say: a kind of line that a changed text no longer tells apart would
# drop out of every log without a word.
WINDOW_MIN = {
    **{f"line {kind}": 1 for kind in sorted(LINE_KINDS)},
    "fin": 1,
    "heard": 1,
}
# TLC runs at once by default: the budget of the machine.
MAX_JOBS = 6

CORPORA = ("push", "full", "pinned")
SEED_NAME = re.compile(r"seed-(0|[1-9][0-9]*)")
FILE_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_-]*")


def default_jobs() -> int:
    """TLC runs at once without `--jobs`: the cores, at most MAX_JOBS."""
    return max(1, min(MAX_JOBS, os.cpu_count() or 1))


def pool_size(jobs: int | None, tasks: int) -> int:
    return max(1, min(jobs or default_jobs(), tasks))


def parse_seeds(text: str) -> list[int]:
    """The seeds of LIST, as the generator reads it: `1..3,5`."""
    seeds: list[int] = []
    for part in text.split(","):
        bounds = part.split("..")
        if len(bounds) > 2 or not all(
            b.isascii() and b.isdigit() and str(int(b)) == b for b in bounds
        ):
            raise ValueError(f"{part!r} is not a seed or a range A..B")
        low, high = int(bounds[0]), int(bounds[-1])
        if high < low:
            raise ValueError(f"{part} is an empty range")
        seeds += range(low, high + 1)
    if len(set(seeds)) != len(seeds):
        raise ValueError(f"{text} names a seed twice")
    return seeds


def seed_ranges(seeds: Sequence[int]) -> str:
    """LIST for the generator: runs of consecutive seeds become `A..B`."""
    seeds = list(seeds)
    if len(set(seeds)) != len(seeds):
        raise ValueError("a seed named twice")
    if not all(_is_int(s) and s >= 0 for s in seeds):
        raise ValueError(f"seeds are numbers from 0: {seeds}")
    parts = []
    i = 0
    while i < len(seeds):
        j = i
        while j + 1 < len(seeds) and seeds[j + 1] == seeds[j] + 1:
            j += 1
        parts.append(str(seeds[i]) if i == j else f"{seeds[i]}..{seeds[j]}")
        i = j + 1
    return ",".join(parts)


def _dart(args: list[str]) -> subprocess.CompletedProcess:
    """`dart run bin/generate.dart ARGS` in TRACE_DIR."""
    try:
        return subprocess.run(
            ["dart", "run", "bin/generate.dart", *args],
            cwd=TRACE_DIR,
            capture_output=True,
            text=True,
        )
    except OSError as e:
        raise RuntimeError(f"cannot run dart: {e}") from None


def _tail(proc: subprocess.CompletedProcess) -> str:
    text = (proc.stderr or "") + (proc.stdout or "")
    return " | ".join(text.strip().splitlines()[-5:])


def _few(names: list[str]) -> str:
    shown = ", ".join(names[:5])
    return shown + (f" and {len(names) - 5} more" if len(names) > 5 else "")


def targeted_mutants() -> dict[str, str]:
    """The targeted scenarios of the generator, each with its mutation."""
    proc = _dart(["--targeted-mutants"])
    if proc.returncode != 0:
        raise RuntimeError(
            f"the generator failed with {proc.returncode}: {_tail(proc)}"
        )
    lines = [line for line in proc.stdout.splitlines() if line.strip()]
    try:
        data = json.loads(lines[-1])
    except (IndexError, ValueError):
        raise RuntimeError(
            "the generator printed no JSON for --targeted-mutants"
        ) from None
    if not isinstance(data, dict) or not all(
        isinstance(k, str) and isinstance(x, str) for k, x in data.items()
    ):
        raise RuntimeError("--targeted-mutants is not a map of names")
    for name in data:
        if not FILE_NAME.fullmatch(name) or SEED_NAME.fullmatch(name):
            raise RuntimeError(f"{name!r} cannot name a targeted scenario")
    unknown = sorted(set(data.values()) - set(mutation_names()))
    if unknown:
        raise RuntimeError(
            "targeted scenarios for no mutation of model/solo/mutations.txt: "
            + ", ".join(unknown)
        )
    return data


def generate(
    out: pathlib.Path,
    *,
    seeds: Sequence[int] = (),
    size: str = "push",
    targeted: bool = False,
) -> list[pathlib.Path]:
    """Writes a corpus into the empty directory `out` with one call of the
    generator: `seed-N.json` for every seed, or every targeted scenario.

    The files must be exactly the expected ones, each with the name of its
    file; anything else is a `RuntimeError`. With no targeted scenarios the
    generator is not asked to write any.
    """
    seeds = list(seeds)
    if size not in ("push", "full"):
        raise ValueError(f"unknown size {size!r}")
    if bool(seeds) == bool(targeted):
        raise ValueError("generate seeds or the targeted scenarios")
    if out.exists() and any(out.iterdir()):
        raise ValueError(f"{out} is not empty")
    if targeted:
        names = list(targeted_mutants())
        if not names:
            return []
        args = ["--targeted", "all", "--out", str(out)]
    else:
        names = [f"seed-{s}" for s in seeds]
        args = ["--seeds", seed_ranges(seeds), "--size", size,
                "--out", str(out)]
    proc = _dart(args)
    if proc.returncode != 0:
        raise RuntimeError(
            f"the generator failed with {proc.returncode}: {_tail(proc)}"
        )
    found = {p.name for p in out.iterdir()} if out.is_dir() else set()
    want = [f"{n}.json" for n in names]
    missing = [f for f in want if f not in found]
    extra = sorted(found - set(want))
    if missing or extra:
        said = []
        if missing:
            said.append(f"no {_few(missing)}")
        if extra:
            said.append(f"also {_few(extra)}")
        raise RuntimeError(
            f"the generator wrote a wrong corpus into {out}: "
            + "; ".join(said)
        )
    paths = [out / f for f in want]
    for path in paths:
        try:
            log = json.loads(path.read_text())
        except (OSError, ValueError) as e:
            raise RuntimeError(f"{path.name}: {e}") from None
        name = log.get("name") if isinstance(log, dict) else None
        if name != path.stem:
            raise RuntimeError(f"{path.name} names itself {name!r}")
    return paths


def nested_counts(logs: list[dict]) -> dict[str, int]:
    """The nested calls of the logs by the callback they come from: the
    window or the line of a pass, or a window of a call."""
    counts = {kind: 0 for kind in PASS_WINDOWS + CALL_WINDOWS}
    for log in logs:
        for e in log["events"]:
            if e["do"] != "ret" and e.get("in") in counts:
                counts[e["in"]] += 1
    return counts


def nested_problems(
    counts: dict[str, int], minimum: dict[str, int] | None = None
) -> list[str]:
    """A line for every kind of nested call below its minimum."""
    minimum = NESTED_MIN if minimum is None else minimum
    return [
        f"nested calls in {kind}: {counts.get(kind, 0)}, below the minimum "
        f"{least}"
        for kind, least in minimum.items()
        if counts.get(kind, 0) < least
    ]


def window_counts(logs: list[dict]) -> dict[str, int]:
    """The windows of the calls of the logs by kind: `line <kind>`, `fin`
    and `heard`."""
    counts = {kind: 0 for kind in WINDOW_MIN}
    for log in logs:
        for e in log["events"]:
            if e["do"] == "line":
                kind = f"line {e['kind']}"
            elif e["do"] in ("fin", "heard"):
                kind = e["do"]
            else:
                continue
            counts[kind] = counts.get(kind, 0) + 1
    return counts


def window_problems(
    counts: dict[str, int], minimum: dict[str, int] | None = None
) -> list[str]:
    """A line for every kind of window below its minimum."""
    minimum = WINDOW_MIN if minimum is None else minimum
    return [
        f"windows {kind}: {counts.get(kind, 0)}, below the minimum {least}"
        for kind, least in minimum.items()
        if counts.get(kind, 0) < least
    ]


def _seed_order(name: str) -> tuple:
    m = SEED_NAME.fullmatch(name)
    return (0, int(m.group(1)), "") if m else (1, 0, name)


def load_reference(
    path: pathlib.Path, targeted: Collection[str]
) -> dict[str, dict]:
    """The logs of the reference corpus by name.

    A `RuntimeError` when a `seed-N.json` of REFERENCE_SEEDS is missing,
    when there are seeds beyond them, when the other files are not exactly
    the targeted scenarios `targeted` names, when a log names itself
    otherwise than its file or breaks the grammar.
    """
    if not path.is_dir():
        raise RuntimeError(f"no reference corpus: {path}")
    logs: dict[str, dict] = {}
    for p in sorted(path.glob("*.json"), key=lambda p: _seed_order(p.stem)):
        try:
            log = load_log(p)
        except LogError as e:
            raise RuntimeError(f"reference: {e}") from None
        if log["name"] != p.stem:
            raise RuntimeError(
                f"reference: {p.name} names itself {log['name']!r}"
            )
        logs[p.stem] = log
    seeds = {
        int(m.group(1)) for m in map(SEED_NAME.fullmatch, logs) if m
    }
    missing = [f"seed-{s}.json" for s in REFERENCE_SEEDS if s not in seeds]
    if missing:
        raise RuntimeError(f"reference {path}: no {_few(missing)}")
    extra = [f"seed-{s}.json" for s in sorted(seeds - set(REFERENCE_SEEDS))]
    if extra:
        raise RuntimeError(
            f"reference {path}: {_few(extra)} not in REFERENCE_SEEDS"
        )
    others = {n for n in logs if not SEED_NAME.fullmatch(n)}
    missing = sorted(f"{n}.json" for n in set(targeted) - others)
    if missing:
        raise RuntimeError(
            f"reference {path}: no {_few(missing)} of the targeted scenarios"
        )
    extra = sorted(f"{n}.json" for n in others - set(targeted))
    if extra:
        raise RuntimeError(
            f"reference {path}: {_few(extra)} is no targeted scenario of "
            "the generator"
        )
    return logs


def load_known(
    path: pathlib.Path,
) -> dict[tuple[str, str], tuple[int, str]]:
    """The known discrepancies: (corpus, name) -> (event, record)."""
    try:
        text = path.read_text()
    except OSError as e:
        raise ValueError(f"cannot read the known discrepancies: {e}") from None
    known: dict[tuple[str, str], tuple[int, str]] = {}
    for number, line in enumerate(text.splitlines(), 1):
        body = line.split("#", 1)[0].strip()
        if not body:
            continue
        try:
            fields = body.split()
            if len(fields) != 4:
                raise ValueError(f"{len(fields)} fields instead of 4")
            corpus, name, event, record = fields
            if corpus not in CORPORA:
                raise ValueError(f"unknown corpus {corpus!r}")
            if not SEED_NAME.fullmatch(name):
                raise ValueError(f"{name!r} is not seed-N")
            if not (event.isascii() and event.isdigit() and int(event) >= 1):
                raise ValueError(f"event {event!r} is not a number from 1")
            if (corpus, name) in known:
                raise ValueError(f"{corpus} {name} is already in the list")
        except ValueError as e:
            raise ValueError(f"{path.name}, line {number}: {e}") from None
        known[(corpus, name)] = (int(event), record)
    return known


def pinned_seeds(known: dict) -> list[int]:
    """The seeds of the lines `pinned` of the known discrepancies."""
    return sorted(
        int(SEED_NAME.fullmatch(name).group(1))
        for corpus, name in known
        if corpus == "pinned"
    )


def replacement_seed(
    reference: Sequence[int], pinned: set[int], fresh: set[int]
) -> int:
    """The first seed above the reference that no corpus has yet."""
    ref = set(reference)
    for what, seeds in (("pinned", pinned), ("fresh", fresh)):
        both = ref & set(seeds)
        if both:
            raise ValueError(f"{what} seeds in the reference: {sorted(both)}")
    taken = ref | set(pinned) | set(fresh)
    n = max(ref) + 1
    while n in taken:
        n += 1
    return n


def _check_seed_sets(known: dict) -> None:
    """The seed sets are apart, and known.txt names only logs its corpora
    have.

    REFERENCE_SEEDS share no seed with a fresh corpus or a pinned one, and
    a pinned seed is in no fresh corpus. A line of `push` or `full` whose
    seed its corpus no longer has would never be checked again.
    """
    ref = set(REFERENCE_SEEDS)
    pinned = set(pinned_seeds(known))
    fresh = set(PUSH_SEEDS) | set(FULL_SEEDS)
    held = "the pinned seeds of known.txt"
    for what, seeds, other, others in (
        ("REFERENCE_SEEDS", ref, "the fresh corpora", fresh),
        ("REFERENCE_SEEDS", ref, held, pinned),
        (held, pinned, "the fresh corpora", fresh),
    ):
        both = seeds & others
        if both:
            raise ValueError(
                f"{what} share seeds with {other}: {sorted(both)}"
            )
    for corpus in ("push", "full"):
        stale = sorted(
            name for c, name in known
            if c == corpus
            and int(SEED_NAME.fullmatch(name).group(1))
            not in _seeds_of(corpus)
        )
        if stale:
            raise ValueError(
                f"known.txt names {corpus} {', '.join(stale)}, which the "
                f"{corpus} corpus does not have: remove the line"
            )


def judge_targeted(mut: str, v: TraceVerdict) -> tuple[bool, str]:
    """Is the verdict of its mutant on a targeted log green: the mutation
    the scenario is written for must reject it."""
    if v.kind == "error":
        return False, "error"
    if v.kind == "rejected":
        return True, f"rejected by its mutant {mut}"
    return False, (
        f"its mutant {mut} passes it: the scenario no longer catches it"
    )


def judge(
    corpus: str, name: str, v: TraceVerdict, known: dict
) -> tuple[bool, str]:
    """Is the verdict on a log of the corpus green, and what to say of it."""
    if v.kind == "error":
        return False, "error"
    entry = known.get((corpus, name))
    if entry is None:
        if v.kind == "passed":
            return True, "passed"
        return False, f"rejected at {v.rejected_at}: not a known discrepancy"
    at, record = entry
    if v.kind == "passed":
        return False, f"known discrepancy passes: remove {name} from known.txt"
    if v.rejected_at == at:
        return True, f"known discrepancy at {at}: {record}"
    return False, (
        f"known discrepancy at {at} ({record}), but rejected at "
        f"{v.rejected_at}"
    )


def mutation_names() -> list[str]:
    """The distinct names of model/solo/mutations.txt, in its order."""
    rows = model_check.load_mutations(model_check.MODEL_DIR / "mutations.txt")
    return list(dict.fromkeys(m.name for m in rows))


def load_trace_mutations(
    path: pathlib.Path, names: set[str]
) -> dict[str, tuple[str, str]]:
    """The table of the log check: name -> (caught or missed, reason).

    A `ValueError` unless its names are exactly `names`.
    """
    try:
        text = path.read_text()
    except OSError as e:
        raise ValueError(f"no table of the log check: {e}") from None
    table: dict[str, tuple[str, str]] = {}
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        try:
            fields = line.split(None, 2)
            if len(fields) < 3:
                raise ValueError("a row is NAME caught|missed REASON")
            name, outcome, reason = fields
            if outcome not in ("caught", "missed"):
                raise ValueError(f"unknown outcome {outcome!r}")
            if name in table:
                raise ValueError(f"{name} is already in the table")
        except ValueError as e:
            raise ValueError(f"{path.name}, line {number}: {e}") from None
        table[name] = (outcome, reason.strip())
    missing = sorted(set(names) - set(table))
    extra = sorted(set(table) - set(names))
    if missing or extra:
        said = []
        if missing:
            said.append(f"no row for {', '.join(missing)}")
        if extra:
            said.append(f"rows for no mutation: {', '.join(extra)}")
        raise ValueError(f"{path.name}: " + "; ".join(said))
    return table


def mutation_outcome(
    expected: set[str],
    clean: dict[str, TraceVerdict],
    mutated: dict[str, TraceVerdict],
) -> str:
    """`caught`, `missed` or `error` for one mutation of the model.

    Caught only on a log the clean model passed; missed only when the
    mutant passed every log; an error of TLC is never a verdict.
    """
    if not expected or set(clean) != expected:
        return "error"
    if any(x.kind != "passed" for x in clean.values()):
        return "error"
    if set(mutated) - expected:
        return "error"
    if any(x.kind == "error" for x in mutated.values()):
        return "error"
    if any(x.kind == "rejected" for x in mutated.values()):
        return "caught"
    if set(mutated) == expected and all(
        x.kind == "passed" for x in mutated.values()
    ):
        return "missed"
    return "error"


# Running logs.

@dataclasses.dataclass(frozen=True)
class Task:
    corpus: str
    path: pathlib.Path
    mut: str = "none"


@dataclasses.dataclass(frozen=True)
class Result:
    task: Task
    name: str  # the name of its output, unique in its directory
    log: dict | None  # None when it breaks the grammar
    verdict: TraceVerdict | None  # None when it was never started
    problem: str = ""


def _log_dir() -> pathlib.Path:
    root = os.environ.get("MODEL_LOG_DIR")
    if root:
        path = pathlib.Path(root)
        path.mkdir(parents=True, exist_ok=True)
        return path
    return pathlib.Path(tempfile.mkdtemp(prefix="solo-trace-log-"))


def check_tasks(
    tasks: Sequence[Task],
    *,
    jobs: int | None,
    heap: int | None,
    root: pathlib.Path,
    stop_on_reject: bool = False,
) -> Iterator[Result]:
    """Runs TLC on the logs, `jobs` at once; yields in the order of tasks.

    The output of a task and its log go to `root/<corpus>/<mut>/<name>`,
    the name unique in its directory. With `stop_on_reject` a mutation
    starts no new check once one of its logs is rejected; the checks under
    way run to their end.
    """
    tasks = list(tasks)
    if not tasks:
        return
    jobs = pool_size(jobs, len(tasks))
    heap_mb = heap or min(DEFAULT_HEAP_MB, model_check.default_heap_mb(jobs))
    # Once, before the pool: on an empty cache the threads would race to
    # download the same file.
    model_check.tlc_jar()
    used: set[tuple[str, str, str]] = set()
    places = []
    for t in tasks:
        name, k = t.path.stem, 2
        while (t.corpus, t.mut, name) in used:
            name, k = f"{t.path.stem}-{k}", k + 1
        used.add((t.corpus, t.mut, name))
        places.append((name, root / t.corpus / t.mut))
    stops = {t.mut: threading.Event() for t in tasks}

    def one(t: Task, name: str, out_dir: pathlib.Path) -> Result:
        if stop_on_reject and stops[t.mut].is_set():
            return Result(t, name, None, None)
        out_dir.mkdir(parents=True, exist_ok=True)
        try:
            shutil.copyfile(t.path, out_dir / f"{name}.json")
        except OSError:
            pass  # load_log says what is wrong with the file
        try:
            log = load_log(t.path)
        except LogError as e:
            return Result(t, name, None, TraceVerdict("error", None, 0, None),
                          str(e))
        failure = code_error(log)
        if failure is not None:
            v = TraceVerdict("error", None, len(log["events"]), None)
            return Result(t, name, log, v, f"the code failed: {failure}")
        v = check_log(log, name=name, mut=t.mut, heap_mb=heap_mb,
                      out_dir=out_dir)
        if v.kind == "rejected":
            stops[t.mut].set()
        return Result(t, name, log, v)

    pool = concurrent.futures.ThreadPoolExecutor(max_workers=jobs)
    try:
        futures = [pool.submit(one, t, *place)
                   for t, place in zip(tasks, places)]
        for future in futures:
            yield future.result()
    except BaseException:
        pool.shutdown(wait=False, cancel_futures=True)
        raise
    pool.shutdown()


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


def _judge_fixture(r: Result) -> tuple[bool, str]:
    """A fixture of forged/ is forged by its directory and says where it
    breaks; one of pass/ says nothing and passes."""
    forged = r.task.path.parent.name == "forged"
    log, v = r.log, r.verdict
    if log is None:
        return False, "want a valid log"
    if forged:
        if "expect" not in log:
            return False, "a forged fixture without expect"
        want = log["expect"]["rejected_at"]
        ok = v.kind == "rejected" and v.rejected_at == want
        return ok, f"want rejected at {want}"
    if "expect" in log:
        return False, "a fixture of pass/ with expect"
    return v.kind == "passed", "want passed"


class _Tally:
    """Counts what is green by corpus; one verdict at the end."""

    def __init__(self) -> None:
        self.counts: dict[str, list[int]] = {}
        self.problems: list[str] = []

    def run(self, tasks: list[Task], *, known: dict, args,
            root: pathlib.Path) -> list[Result]:
        """Runs the tasks and prints a line for each; returns the results."""
        results = []
        for r in check_tasks(tasks, jobs=args.jobs, heap=args.heap,
                             root=root):
            targeted = r.task.corpus == "targeted"
            if r.task.corpus == "fixtures":
                ok, note = _judge_fixture(r)
            elif targeted:
                ok, note = judge_targeted(r.task.mut, r.verdict)
            else:
                ok, note = judge(r.task.corpus, r.task.path.stem, r.verdict,
                                 known)
            counts = self.counts.setdefault(r.task.corpus, [0, 0])
            counts[0] += ok
            counts[1] += 1
            if targeted and ok:
                # Rejected as it must be: where, and nothing more.
                line = (f"ok   targeted {r.name} under {r.task.mut}: "
                        f"rejected at {r.verdict.rejected_at}")
            else:
                line = (f"{'ok' if ok else 'FAIL':4} {r.task.corpus} "
                        + _describe(r.name, r.log, r.verdict, r.problem))
            if not ok or note.startswith("known"):
                line += f"\n  {note}"
            print(line, flush=True)
            results.append(r)
        return results

    def nested(self, corpus: str, results: list[Result]) -> None:
        logs = [r.log for r in results
                if r.task.corpus == corpus and r.log is not None]
        counts = nested_counts(logs)
        print(f"nested calls in {corpus}: "
              + ", ".join(f"{k} {n}" for k, n in counts.items()))
        self.problems += nested_problems(counts)
        windows = window_counts(logs)
        print(f"windows in {corpus}: "
              + ", ".join(f"{k} {n}" for k, n in windows.items()))
        self.problems += window_problems(windows)

    def finish(self, root: pathlib.Path) -> int:
        for corpus, (good, total) in self.counts.items():
            print(f"{corpus}: {good} of {total} as expected")
        for problem in self.problems:
            print(f"FAIL {problem}")
        print(f"outputs: {root}")
        red = (
            not self.counts
            or bool(self.problems)
            or any(good != total for good, total in self.counts.values())
        )
        print("trace: red" if red else "trace: green", flush=True)
        return 1 if red else 0


def _fixture_paths() -> list[pathlib.Path]:
    passing = sorted((FIXTURES / "pass").glob("*.json"))
    forged = sorted((FIXTURES / "forged").glob("*.json"))
    if not passing or not forged:
        raise RuntimeError(f"no fixtures in {FIXTURES}")
    return passing + forged


def _corpus_dir() -> tempfile.TemporaryDirectory:
    return tempfile.TemporaryDirectory(prefix="solo-trace-corpus-")


def _seeds_of(size: str) -> Sequence[int]:
    return PUSH_SEEDS if size == "push" else FULL_SEEDS


# The commands of tool/model_check.py.

def check_command(args: argparse.Namespace) -> int:
    """`trace check FILE...`: 0 only when every log is passed."""
    names = set(mutation_names()) | {"none"}
    if args.mut not in names:
        raise ValueError(
            f"{args.mut!r} is no mutation of model/solo/mutations.txt"
        )
    paths = [pathlib.Path(p) for p in args.files]
    root = _log_dir()
    failed = 0
    for r in check_tasks([Task("check", p, args.mut) for p in paths],
                         jobs=args.jobs, heap=args.heap, root=root):
        failed += r.verdict.kind != "passed"
        print(_describe(r.name, r.log, r.verdict, r.problem), flush=True)
    print(f"{len(paths) - failed} of {len(paths)} passed")
    return 1 if failed else 0


def fixtures_command(args: argparse.Namespace) -> int:
    """`trace fixtures`: pass/ passed, forged/ rejected where they say."""
    paths = _fixture_paths()
    root = _log_dir()
    tally = _Tally()
    tally.run([Task("fixtures", p) for p in paths], known={}, args=args,
              root=root)
    return tally.finish(root)


def fresh_command(args: argparse.Namespace) -> int:
    """`trace fresh`: the fresh corpus of a size, against known.txt and,
    without `--seeds`, NESTED_MIN."""
    known = load_known(KNOWN)
    _check_seed_sets(known)
    size = args.size
    seeds = (list(_seeds_of(size)) if args.seeds is None
             else parse_seeds(args.seeds))
    root = _log_dir()
    tally = _Tally()
    with _corpus_dir() as work:
        paths = generate(pathlib.Path(work) / size, seeds=seeds, size=size)
        results = tally.run([Task(size, p) for p in paths], known=known,
                            args=args, root=root)
    # NESTED_MIN is set for the corpora of the sizes, not for a seed list.
    if args.seeds is None:
        tally.nested(size, results)
    return tally.finish(root)


def push_command(args: argparse.Namespace) -> int:
    """`trace push`: fixtures, the fresh corpus of size push with the
    targeted scenarios written anew, the pinned seeds and the reference
    corpus on the clean model, and every targeted log of the reference
    under its mutant."""
    # Everything that can be red without TLC is, before the first run.
    load_trace_mutations(TRACE_MUTATIONS, set(mutation_names()))
    known = load_known(KNOWN)
    pinned = pinned_seeds(known)
    _check_seed_sets(known)
    targeted = targeted_mutants()
    reference = load_reference(REFERENCE_DIR, targeted)
    fixtures = _fixture_paths()
    root = _log_dir()
    tally = _Tally()
    with _corpus_dir() as work:
        work = pathlib.Path(work)
        fresh = generate(work / "push", seeds=PUSH_SEEDS, size="push")
        # The targeted scenarios of the code as it is now: the reference
        # holds them as they were written.
        aimed = generate(work / "fresh-targeted", targeted=True)
        held = (generate(work / "pinned", seeds=pinned, size="push")
                if pinned else [])
        tasks = (
            [Task("fixtures", p) for p in fixtures]
            + [Task("push", p) for p in fresh]
            + [Task("fresh-targeted", p) for p in aimed]
            + [Task("pinned", p) for p in held]
            + [Task("reference", REFERENCE_DIR / f"{n}.json")
               for n in reference]
            + [Task("targeted", REFERENCE_DIR / f"{n}.json", mut)
               for n, mut in targeted.items()]
        )
        results = tally.run(tasks, known=known, args=args, root=root)
    tally.nested("push", results)
    return tally.finish(root)


def _guarded(command, args: argparse.Namespace) -> int:
    try:
        return command(args)
    except (RuntimeError, ValueError) as e:
        print(f"model_check: {e}", file=sys.stderr, flush=True)
        return 2


def full_command(args: argparse.Namespace) -> int:
    """`trace full`: the fresh corpus of size full, then the mutations."""
    fresh = argparse.Namespace(size="full", seeds=None, jobs=args.jobs,
                               heap=args.heap)
    mutations = argparse.Namespace(only=None, measure=False, jobs=args.jobs,
                                   heap=args.heap)
    return max(_guarded(fresh_command, fresh),
               _guarded(mutations_command, mutations))


def _catch_note(outcome: str, mutated: dict[str, TraceVerdict],
                order: list[str]) -> str:
    """The reason a measured row gives for its outcome."""
    if outcome == "caught":
        name = next(n for n in order if n in mutated
                    and mutated[n].kind == "rejected")
        return f"by {name} at {mutated[name].rejected_at}"
    if outcome == "missed":
        return f"every one of the {len(order)} reference logs passes it"
    errors = [n for n in order if n in mutated
              and mutated[n].kind == "error"]
    if errors:
        return f"TLC failed on {_few(errors)}"
    return "a log was never checked"


def mutations_command(args: argparse.Namespace) -> int:
    """`trace mutations`: the reference corpus against every mutation."""
    names = mutation_names()
    if args.only:
        unknown = sorted(set(args.only) - set(names))
        if unknown:
            raise ValueError(
                f"not mutations of model/solo/mutations.txt: {unknown}"
            )
    chosen = [n for n in names if not args.only or n in args.only]
    reference = load_reference(REFERENCE_DIR, targeted_mutants())
    table = (None if args.measure
             else load_trace_mutations(TRACE_MUTATIONS, set(names)))
    root = _log_dir()
    tally = _Tally()
    order = list(reference)
    paths = [REFERENCE_DIR / f"{n}.json" for n in order]
    clean = {
        r.task.path.stem: r.verdict
        for r in tally.run([Task("reference", p) for p in paths], known={},
                           args=args, root=root)
    }
    if any(v.kind != "passed" for v in clean.values()):
        print("the clean model must pass every reference log: no mutation "
              "is run")
        return tally.finish(root)
    tasks = [Task("reference", p, mut) for mut in chosen for p in paths]
    mutated: dict[str, dict[str, TraceVerdict]] = {m: {} for m in chosen}
    failed = 0

    def settle(mut: str) -> int:
        outcome = mutation_outcome(set(order), clean, mutated[mut])
        note = _catch_note(outcome, mutated[mut], order)
        if table is None:
            print(f"{mut} {outcome} {note}", flush=True)
            return outcome == "error"
        want = table[mut][0]
        ok = outcome == want
        print(f"{'ok' if ok else 'FAIL':4} {mut}: {outcome} ({note}), the "
              f"table says {want}", flush=True)
        return not ok

    current = None
    for r in check_tasks(tasks, jobs=args.jobs, heap=args.heap, root=root,
                         stop_on_reject=True):
        if current is not None and r.task.mut != current:
            failed += settle(current)
        current = r.task.mut
        if r.verdict is not None:
            mutated[r.task.mut][r.task.path.stem] = r.verdict
            if r.verdict.kind != "passed":
                print("     " + _describe(f"{r.task.mut} {r.name}", r.log,
                                          r.verdict, r.problem), flush=True)
    if current is not None:
        failed += settle(current)
    print(f"{len(chosen) - failed} of {len(chosen)} mutations as "
          + ("measured" if table is None else "the table says"))
    print(f"outputs: {root}")
    return 1 if failed else 0


def update_reference_command(args: argparse.Namespace) -> int:
    """`trace update-reference`: a new reference corpus, checked whole on
    the clean model before it replaces the old one."""
    known = load_known(KNOWN)
    _check_seed_sets(known)
    root = _log_dir()
    tally = _Tally()
    with _corpus_dir() as work:
        work = pathlib.Path(work)
        seeds = generate(work / "seeds", seeds=REFERENCE_SEEDS, size="push")
        targeted = generate(work / "targeted", targeted=True)
        new = {p.name: p for p in seeds + targeted}
        if len(new) != len(seeds) + len(targeted):
            raise RuntimeError("a targeted scenario has the name of a seed")
        results = tally.run([Task("update-reference", p)
                             for p in new.values()],
                            known={}, args=args, root=root)
        bad = [r.task.path.stem for r in results
               if r.verdict.kind != "passed"]
        if bad:
            print(f"the clean model does not pass {', '.join(bad)}: "
                  f"{REFERENCE_DIR} is left as it was")
            tally.finish(root)
            return 1
        old = {p.name: p.read_bytes() for p in REFERENCE_DIR.glob("*.json")}
        added = [n for n in new if n not in old]
        changed = [n for n in new
                   if n in old and new[n].read_bytes() != old[n]]
        removed = sorted((n for n in old if n not in new),
                         key=lambda n: _seed_order(n[:-len(".json")]))
        for what, files in (("added", added), ("changed", changed),
                            ("removed", removed)):
            print(f"{what}: {', '.join(files) if files else '-'}")
        REFERENCE_DIR.mkdir(parents=True, exist_ok=True)
        for name in removed:
            (REFERENCE_DIR / name).unlink()
        for name, path in new.items():
            shutil.copyfile(path, REFERENCE_DIR / name)
    return tally.finish(root)


COMMANDS = {
    "check": check_command,
    "fixtures": fixtures_command,
    "fresh": fresh_command,
    "push": push_command,
    "full": full_command,
    "mutations": mutations_command,
    "update-reference": update_reference_command,
}
