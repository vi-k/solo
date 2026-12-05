"""Guards for tool/model_trace.py: a log is passed only when TLC says so.

Run from the repository root:

    python3 -m unittest tool/model_trace_test.py
"""

import contextlib
import copy
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import model_check  # noqa: E402
import model_trace  # noqa: E402
from model_trace import (  # noqa: E402
    LogError,
    TraceVerdict,
    load_log,
    log_config,
    log_module,
    parse_trace_output,
    judge,
    load_known,
    load_reference,
    load_trace_mutations,
    mutation_outcome,
    nested_counts,
    replacement_seed,
    tla_value,
    validate,
)

OUTPUTS = pathlib.Path(__file__).parent / "model_trace_fixtures"
TRACE = model_check.MODEL_DIR / "trace" / "fixtures"
PASS = TRACE / "pass"
FORGED = TRACE / "forged"


def fixture(name):
    return (OUTPUTS / name).read_text()


def snap(cl="open", queue=(), **jobs):
    return {
        "cl": cl,
        "queues": {"L": list(queue)},
        "jobs": {
            name: {"st": st, "out": "none", "why": None, "started": None,
                   "taken": False}
            for name, st in jobs.items()
        },
    }


def enqueue(job, **extra):
    """The call of an enqueue: what comes back is in its `ret`."""
    event = {"do": "enqueue", "job": job, "core": "L", "key": "nokey",
             "pol": "seq", "cn": True, "first": False}
    event.update(extra)
    return event


def ret(s, **extra):
    """The event that closes a call, with the snapshot after it."""
    event = {"do": "ret", "snap": s}
    event.update(extra)
    return event


def call(do, s, ret_fields=None, **fields):
    """A call and its `ret`: two events, with `in` on both when given."""
    first = {"do": do, **fields}
    last = ret(s, **(ret_fields or {}))
    if "in" in fields:
        last["in"] = fields["in"]
    return [first, last]


def line(kind, done=(), back=()):
    return {"do": "line", "kind": kind, "done": list(done),
            "back": list(back)}


def window_of(do, job, done=(), back=()):
    """A window of a call that names a job: `fin` or `heard`."""
    return {"do": do, "job": job, "done": list(done), "back": list(back)}


# A lane runs j1 to its end: every rule of the grammar has a place in it.
GOOD = {
    "name": "good",
    "cores": [{"id": "L", "kind": "lane"}],
    "jobs": ["j1", "j2"],
    "keys": [],
    "accs": {"a1": {"core": "L", "key": "nokey", "time": "none",
                    "pol": "join", "cn": True}},
    "events": [
        enqueue("j1"),
        ret(snap(queue=["j1"], j1="queued"), job="j1"),
        {"do": "flush"},
        {"do": "window", "job": "j1", "core": "L", "answer": True,
         "done": [], "back": []},
        {"do": "start", "job": "j1"},
        {"do": "quiet", "snap": snap(j1="running")},
        {"do": "end", "job": "j1"},
        {"do": "flush"},
        {"do": "quiet", "snap": snap(j1="done")},
    ],
}


def bad(change):
    log = copy.deepcopy(GOOD)
    change(log)
    return log


def ev(log):
    return log["events"]


def insert(at, events):
    """A change that puts `events` before event `at`, counted from 0."""
    return lambda log: ev(log).__setitem__(slice(at, at), events)


RUNNING = snap(j1="running")

BAD_LOGS = [
    # an unknown do
    bad(lambda log: ev(log)[2].update({"do": "pump"})),
    # an unknown job
    bad(lambda log: ev(log)[4].update({"job": "j9"})),
    # a ret without its snapshot
    bad(lambda log: ev(log)[1].pop("snap")),
    # no event at all
    bad(lambda log: ev(log).clear()),
    # a call inside a flush not yet quiet
    bad(insert(3, [enqueue("j2"), ret(snap(), job="j2")])),
    # a log that ends inside a flush
    bad(lambda log: ev(log).pop()),
    # a nested call with no callback before it
    bad(insert(3, call("cancel", RUNNING, job="j2", **{"in": "window"}))),
    # a second end of a job
    bad(insert(7, [{"do": "end", "job": "j1"}])),
    # an end before its start
    bad(insert(2, [{"do": "end", "job": "j1"}])),
    # a keep naming a job twice
    bad(insert(6, call("keep", RUNNING, acc="a1", jobs=["j1", "j1"]))),
    # a keep with both a job and an accumulator
    bad(insert(6, call("keep", RUNNING, job="j1", acc="a1", jobs=["j1"]))),
    # a window whose done names a job that never ended
    bad(lambda log: ev(log)[3].update({"done": ["j1"]})),
    # a window whose back names a job that never ended
    bad(lambda log: ev(log)[3].update({"back": ["j1"]})),
    # a window without back
    bad(lambda log: ev(log)[3].pop("back")),
    # a line without back
    bad(insert(8, [{"do": "said", "core": "L", "done": []}])),
    # a line with the checked of the older logs
    bad(insert(8, [{"do": "said", "core": "L", "checked": True,
                    "done": [], "back": []}])),
    # a line whose back names a job it says is done
    bad(insert(8, [{"do": "said", "core": "L", "done": ["j1"],
                    "back": ["j1"]}])),
]

# The grammar of the windows of a call, a log for each rule it breaks.
CALL_BAD_LOGS = {
    "a window of a call outside a call":
        bad(insert(2, [line("enqueue")])),
    "a window of a call inside a nested call":
        bad(insert(1, [line("enqueue"),
                       {"do": "cancel", "job": "j2", "in": "line"},
                       window_of("fin", "j2"),
                       ret(snap(), **{"in": "line"})])),
    "a nested pair in line while fin is open":
        bad(insert(1, [window_of("fin", "j2"),
                       *call("cancel", snap(), job="j2",
                             **{"in": "line"})])),
    "a call without its ret":
        bad(lambda log: ev(log).pop(1)),
    "a ret without a call":
        bad(insert(2, [ret(snap(queue=["j1"], j1="queued"))])),
    "a ret with the in of another callback":
        bad(insert(4, [{"do": "cancel", "job": "j2", "in": "window"},
                       ret(RUNNING, **{"in": "said"})])),
    "an end in fin with a ret after it":
        bad(lambda log: ev(log).__setitem__(slice(6, 7), [
            {"do": "cancel", "job": "j1"},
            window_of("fin", "j1"),
            {"do": "end", "job": "j1", "in": "fin"},
            ret(snap(j1="done"), **{"in": "fin"}),
            ret(snap(j1="done"))])),
    "an add that names its job in the call":
        bad(lambda log: ev(log).__setitem__(slice(0, 2), call(
            "add", snap(queue=["j1"], j1="queued"),
            {"got": "new", "job": "j1"}, acc="a1", job="j1"))),
    "a nested call with no window of the call before it":
        bad(lambda log: ev(log).__setitem__(slice(1, 1), call(
            "cancel", snap(), job="j2", **{"in": "heard"}))),
    "a ret of an enqueue without its job":
        bad(lambda log: ev(log)[1].pop("job")),
    "a ret of an add with both a job and a group":
        bad(lambda log: ev(log).__setitem__(slice(0, 2), call(
            "add", snap(queue=["j1"], j1="queued"),
            {"got": "merge", "job": "j1", "group": "j1"}, acc="a1"))),
    "a ret of a cancel that names a job":
        bad(insert(6, call("cancel", RUNNING, {"job": "j1"}, job="j1"))),
    "a line of an unknown kind":
        bad(insert(1, [line("pump")])),
    "an enqueue with the ret field of the older logs":
        bad(lambda log: ev(log)[0].update({"ret": "j1"})),
}


class ParsesTraceOutput(unittest.TestCase):
    def test_passed(self):
        for name in ("passed.txt", "passed-last.txt"):
            v = parse_trace_output(fixture(name), total=12)
            self.assertEqual((v.kind, v.reached), ("passed", 12))

    def test_passed_fixtures_differ_in_the_last_print(self):
        self.assertNotIn('<<"reached", 12>>', fixture("passed.txt"))
        self.assertIn('<<"reached", 11>>', fixture("passed.txt"))
        self.assertIn('<<"reached", 5>>', fixture("passed.txt"))
        self.assertIn('<<"reached", 12>>', fixture("passed-last.txt"))

    def test_rejected_names_first_unexplained(self):
        v = parse_trace_output(fixture("rejected.txt"), total=12)
        self.assertEqual((v.kind, v.rejected_at), ("rejected", 8))

    def test_rejected_without_a_reach_is_rejected_at_one(self):
        text = "\n".join(
            line for line in fixture("rejected.txt").splitlines()
            if not line.startswith("<<")
        )
        v = parse_trace_output(text, total=12)
        self.assertEqual((v.kind, v.reached, v.rejected_at),
                         ("rejected", 0, 1))

    def test_aborted_runs_are_errors(self):
        for name in ("oom.txt", "parse.txt", "undefined.txt"):
            with self.subTest(name):
                self.assertEqual(
                    parse_trace_output(fixture(name), 12).kind, "error"
                )

    def test_empty_and_cut_off_output_are_errors(self):
        self.assertEqual(parse_trace_output("", 12).kind, "error")
        cut = fixture("rejected.txt").split("Model checking completed")[0]
        self.assertEqual(parse_trace_output(cut, 12).kind, "error")

    def test_reaching_the_end_without_the_invariant_is_an_error(self):
        text = fixture("rejected.txt").replace(
            '<<"reached", 7>>', '<<"reached", 12>>'
        )
        self.assertEqual(parse_trace_output(text, 12).kind, "error")

    def test_another_invariant_is_an_error(self):
        text = fixture("passed.txt").replace(
            "Invariant Unfinished", "Invariant KeyAlone"
        )
        self.assertEqual(parse_trace_output(text, 12).kind, "error")

    def test_rejected_at_only_for_rejected(self):
        v = TraceVerdict("passed", 12, 12, None)
        self.assertIsNone(v.rejected_at)


class Values(unittest.TestCase):
    def test_values(self):
        self.assertEqual(tla_value({"a": [1, True, None]}),
                         '[a |-> <<1, TRUE, "none">>]')
        self.assertEqual(tla_value({}), '[x \\in {} |-> "none"]')

    def test_strings_and_false(self):
        self.assertEqual(tla_value(False), "FALSE")
        self.assertEqual(tla_value([]), "<<>>")
        self.assertEqual(tla_value('say "x"\\'), '"say \\"x\\"\\\\"')

    def test_a_field_must_be_a_name(self):
        with self.assertRaises(ValueError):
            tla_value({"not a name": 1})


class Config(unittest.TestCase):
    def test_config_from_log(self):
        cfg = log_config(load_log(PASS / "lane-basic.json"))
        self.assertIn('SETUP = "lane"', cfg)
        self.assertIn('NOKEY = "nokey"', cfg)
        self.assertIn("MERGES = 0", cfg)
        self.assertIn("CONSTRAINT Reach", cfg)
        self.assertNotIn("SYMMETRY", cfg)
        self.assertNotIn("VIEW", cfg)

    def test_setup_and_cap_follow_the_cores(self):
        log = copy.deepcopy(GOOD)
        self.assertIn("PCAP = 1\n", log_config(log))
        log["cores"].append({"id": "P", "kind": "pool", "cap": 3})
        for event in ev(log):
            if "snap" in event:
                event["snap"]["queues"]["P"] = []
        cfg = log_config(validate(log))
        self.assertIn('SETUP = "both"', cfg)
        self.assertIn("PCAP = 3\n", cfg)
        log["cores"].pop(0)
        log["accs"]["a1"]["core"] = "P"
        for event in ev(log):
            if "core" in event:
                event["core"] = "P"
            if "snap" in event:
                queues = event["snap"]["queues"]
                queues["P"] = queues.pop("L")
        self.assertIn('SETUP = "pool"', log_config(validate(log)))

    def test_constants_of_the_log(self):
        cfg = log_config(validate(copy.deepcopy(GOOD)), mut="laneTwo")
        self.assertIn('JOBS = {"j1", "j2"}', cfg)
        self.assertIn("KEYS = {}", cfg)
        self.assertIn('ACCS = {"a1"}', cfg)
        self.assertIn('MUT = "laneTwo"', cfg)
        self.assertIn("INIT TraceInit", cfg)
        self.assertIn("NEXT TraceNext", cfg)
        self.assertIn("INVARIANT Unfinished", cfg)

    def test_full_sets_are_those_of_queue_cfg(self):
        queue = (model_check.MODEL_DIR / "queue.cfg").read_text()
        cfg = log_config(validate(copy.deepcopy(GOOD)))
        for key in ("POLS", "ATIMES", "APOLS", "ACNS"):
            with self.subTest(key):
                line = next(ln.strip() for ln in queue.splitlines()
                            if ln.strip().startswith(key + " "))
                self.assertIn(line, cfg)

    def test_module_holds_the_log(self):
        text = log_module(validate(copy.deepcopy(GOOD)))
        self.assertIn("MODULE TraceLog", text)
        self.assertIn('Log == <<', text)
        self.assertIn('[do |-> "flush"]', text)
        self.assertIn('LogAccs == [a1 |-> [core |-> "L"', text)

    def test_every_call_reads_its_ret_by_upto(self):
        log = copy.deepcopy(GOOD)
        ev(log)[6:7] = [
            {"do": "cancel", "job": "j1"},
            line("refusal"),
            *call("cancel", RUNNING, job="j2", **{"in": "line"}),
            {"do": "end", "job": "j1", "in": "line"},
            ret(snap(j1="done")),
        ]
        text = log_module(validate(log))
        self.assertIn('[do |-> "enqueue", job |-> "j1"', text)
        self.assertIn('first |-> FALSE, upto |-> 2]', text)
        self.assertIn('[do |-> "cancel", job |-> "j1", upto |-> 12]', text)
        self.assertIn('[do |-> "cancel", job |-> "j2", in |-> "line", '
                      'upto |-> 10]', text)
        self.assertIn('[do |-> "end", job |-> "j1", in |-> "line"]', text)
        self.assertNotIn("upto", json.dumps(log))

    def test_the_log_runs_with_every_frame_and_its_windows(self):
        cfg = log_config(validate(copy.deepcopy(GOOD)))
        self.assertIn('  FRAMES = {"keep", "all", "close", "remove", '
                      '"refuse"}\n', cfg)
        self.assertIn("  WINDOWS = TRUE\n", cfg)

    def test_the_log_skips_the_permutations_of_its_jobs(self):
        # TLC evaluates every constant definition before the search, Sym
        # too: the permutations of sixteen jobs took half an hour a log.
        cfg = log_config(validate(copy.deepcopy(GOOD)))
        self.assertIn("  Sym = {}\n", cfg)


class Grammar(unittest.TestCase):
    def test_good_log(self):
        self.assertEqual(validate(copy.deepcopy(GOOD))["name"], "good")

    def test_bad_logs(self):
        # unknown do, unknown job, enqueue without snap, empty events,
        # a call inside an unclosed flush, a log ending inside a flush,
        # a nested call with no callback before it, a second end of a job,
        # an end before its start, a keep naming a job twice,
        # a keep with both job and acc, a window done naming a job never
        # ended, a window back naming a job never ended, a window without
        # back, a line without back, a line with checked, a line whose back
        # names a job it says is done
        for n, log in enumerate(BAD_LOGS):
            with self.subTest(n), self.assertRaises(LogError):
                validate(log)

    def test_bad_logs_of_the_windows_of_a_call(self):
        for what, log in CALL_BAD_LOGS.items():
            with self.subTest(what), self.assertRaises(LogError):
                validate(log)

    def test_the_error_names_the_event(self):
        with self.assertRaisesRegex(LogError, r"\bevent 5\b"):
            validate(BAD_LOGS[1])

    def test_a_log_may_end_inside_a_flush_on_an_error(self):
        log = copy.deepcopy(GOOD)
        ev(log)[-1] = {"do": "error", "message": "StateError: x"}
        validate(log)
        ev(log).append({"do": "quiet", "snap": snap(j1="done")})
        with self.assertRaises(LogError):
            validate(log)

    def test_a_log_may_end_inside_a_call_on_an_error(self):
        for tail in (
            [],
            [line("enqueue")],
            [line("enqueue"), {"do": "cancel", "job": "j2", "in": "line"}],
        ):
            with self.subTest(len(tail)):
                log = copy.deepcopy(GOOD)
                ev(log)[1:] = tail + [{"do": "error", "message": "x"}]
                validate(log)

    def test_a_nested_call_follows_its_callback(self):
        log = copy.deepcopy(GOOD)
        ev(log)[4:4] = call("cancel", snap(j1="done"), job="j1",
                            **{"in": "window"})
        validate(log)
        ev(log)[4]["in"] = ev(log)[5]["in"] = "said"
        with self.assertRaises(LogError):
            validate(log)

    def test_a_nested_call_of_a_window_of_a_call(self):
        for do, opening in (("line", line("remove")),
                            ("fin", window_of("fin", "j2")),
                            ("heard", window_of("heard", "j2"))):
            with self.subTest(do):
                log = copy.deepcopy(GOOD)
                ev(log)[1:1] = [
                    opening,
                    *call("cancel", snap(), job="j2", **{"in": do}),
                    *call("cancelAll", snap(), force=False, **{"in": do}),
                    line("move"),
                ]
                validate(log)

    def test_an_end_in_a_window_of_a_call_has_no_ret(self):
        log = copy.deepcopy(GOOD)
        ev(log)[6:7] = [
            {"do": "cancel", "job": "j1"},
            line("refusal"),
            {"do": "end", "job": "j1", "in": "line"},
            ret(snap(j1="done")),
        ]
        validate(log)

    def test_the_ret_of_a_call_from_a_callback_has_its_in(self):
        log = copy.deepcopy(GOOD)
        ev(log)[4:4] = [{"do": "cancel", "job": "j2", "in": "window"},
                        line("remove"),
                        ret(RUNNING, **{"in": "window"})]
        validate(log)

    def test_the_ret_of_an_add(self):
        for fields in ({"got": "new", "job": "j1"},
                       {"got": "refused", "job": "j1"},
                       {"got": "merge", "group": "j1"}):
            with self.subTest(fields["got"]):
                log = copy.deepcopy(GOOD)
                ev(log)[0:2] = call("add", snap(queue=["j1"], j1="queued"),
                                    fields, acc="a1")
                validate(log)
                del ev(log)[1]["got"]
                with self.assertRaises(LogError):
                    validate(log)

    def test_a_job_out_of_its_queue(self):
        log = copy.deepcopy(GOOD)
        ev(log)[6:7] = call("cancelAll", snap(j1="out"), force=True)
        ev(log)[8:8] = [{"do": "end", "job": "j1"}]
        validate(log)

    def test_start_closes_the_window(self):
        log = copy.deepcopy(GOOD)
        ev(log)[5:5] = call("cancel", RUNNING, job="j1", **{"in": "window"})
        with self.assertRaises(LogError):
            validate(log)

    def test_back_names_ended_jobs_not_done(self):
        log = copy.deepcopy(GOOD)
        ev(log).insert(8, {"do": "said", "core": "L", "done": [],
                           "back": ["j1"]})
        validate(log)

    def test_said_opens_a_callback(self):
        log = copy.deepcopy(GOOD)
        ev(log)[3:] = [
            {"do": "said", "core": "L", "done": [], "back": []},
            *call("cancel", snap(j1="done"), job="j1", **{"in": "said"}),
            {"do": "quiet", "snap": snap(j1="done")},
        ]
        validate(log)

    def test_keep_of_a_job_names_only_it(self):
        log = copy.deepcopy(GOOD)
        ev(log)[6:6] = call("keep", RUNNING, job="j1", jobs=["j1"])
        validate(log)
        ev(log)[6]["jobs"] = ["j1", "j2"]
        with self.assertRaises(LogError):
            validate(log)

    def test_keep_of_a_group_as_a_job_is_for_the_model(self):
        log = copy.deepcopy(GOOD)
        ev(log)[0:2] = call("add", snap(queue=["j1"], j1="queued"),
                            {"got": "new", "job": "j1"}, acc="a1")
        ev(log)[6:6] = call("keep", RUNNING, job="j1", jobs=["j1"])
        validate(log)

    def test_snapshot_fields(self):
        for change in (
            lambda s: s["jobs"]["j1"].update(st="new"),
            lambda s: s["jobs"]["j1"].update(why="rules"),
            lambda s: s["jobs"]["j1"].update(out="cancelled"),
            lambda s: s.update(cl="shut"),
            lambda s: s["queues"].update(P=[]),
            lambda s: s["queues"].update(L=["j9"]),
            lambda s: s["jobs"]["j1"].update(st="done", taken=True),
        ):
            log = copy.deepcopy(GOOD)
            change(ev(log)[5]["snap"])
            with self.assertRaises(LogError):
                validate(log)

    def test_load_log_reads_and_validates(self):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "x.json"
            path.write_text(json.dumps(GOOD))
            self.assertEqual(load_log(path)["name"], "good")
            path.write_text("{")
            with self.assertRaisesRegex(LogError, "x.json"):
                load_log(path)


class Fixtures(unittest.TestCase):
    def test_every_fixture_is_a_valid_log(self):
        names = sorted(PASS.glob("*.json")) + sorted(FORGED.glob("*.json"))
        self.assertGreaterEqual(len(names), 30)
        for path in names:
            with self.subTest(path.name):
                log = load_log(path)
                self.assertEqual(log["name"], path.stem)

    def test_forged_fixtures_say_where_they_break(self):
        for path in sorted(FORGED.glob("*.json")):
            with self.subTest(path.name):
                log = load_log(path)
                at = log["expect"]["rejected_at"]
                self.assertTrue(1 <= at <= len(log["events"]))
        for path in sorted(PASS.glob("*.json")):
            self.assertNotIn("expect", load_log(path), path.name)

    def test_outputs_hold_no_absolute_paths(self):
        names = sorted(OUTPUTS.glob("*.txt"))
        self.assertTrue(names)
        for path in names:
            text = path.read_text()
            for bad_path in ("/Users/", "/private/", "/home/", "/tmp/"):
                self.assertNotIn(bad_path, text, f"{path.name}: {bad_path}")

    def test_made_up_outputs_say_so(self):
        for name in ("passed.txt", "oom.txt"):
            first = fixture(name).splitlines()[0]
            self.assertTrue(first.startswith("Synthetic:"), (name, first))


class CheckLog(unittest.TestCase):
    def test_runs_tlc_next_to_the_three_modules(self):
        seen = {}

        def fake_run_tlc(cfg_text, **kwargs):
            work = kwargs["cwd"]
            seen.update(kwargs, cfg=cfg_text,
                        files=sorted(p.name for p in work.iterdir()))
            seen["module"] = (work / "TraceLog.tla").read_text()
            out = kwargs["log_dir"] / f"{kwargs['name']}.txt"
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(fixture("rejected.txt"))
            return model_check.Verdict("ok", generated=1, distinct=1,
                                       depth=1), out

        log = validate(copy.deepcopy(GOOD))
        with tempfile.TemporaryDirectory() as root, mock.patch.object(
            model_check, "run_tlc", fake_run_tlc
        ):
            v = model_trace.check_log(log, name="good", heap_mb=512,
                                      out_dir=pathlib.Path(root))
            self.assertEqual(v.output, pathlib.Path(root) / "good.txt")
            self.assertTrue(v.output.is_file())
        self.assertEqual(seen["spec"], "TraceSoloQueue.tla")
        self.assertEqual(seen["workers"], 1)
        self.assertFalse(seen["final_liveness"])
        self.assertEqual(
            seen["files"],
            ["SoloQueue.tla", "TraceLog.tla", "TraceSoloQueue.tla"],
        )
        self.assertFalse(seen["cwd"].exists())
        self.assertIn("INIT TraceInit", seen["cfg"])
        self.assertEqual((v.kind, v.rejected_at, v.total),
                         ("rejected", 8, 9))

    def test_a_failed_exit_is_never_rejected(self):
        def fake_run_tlc(cfg_text, **kwargs):
            out = kwargs["log_dir"] / f"{kwargs['name']}.txt"
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(fixture("rejected.txt"))
            return model_check.Verdict("unknown"), out

        with mock.patch.object(model_check, "run_tlc", fake_run_tlc):
            v = model_trace.check_log(validate(copy.deepcopy(GOOD)),
                                      name="good", heap_mb=512)
        self.assertEqual(v.kind, "error")
        self.assertIsNone(v.output)


def verdicts(table):
    """A fake check_log answering from {name: (kind, reached)}."""
    def fake(log, *, name, mut="none", heap_mb, out_dir=None):
        kind, reached = table[name]
        return TraceVerdict(kind, reached, len(log["events"]),
                            pathlib.Path(f"{name}.txt"))
    return fake


class Commands(unittest.TestCase):
    def run_main(self, argv, table):
        out = io.StringIO()
        logs = self.enterContext(tempfile.TemporaryDirectory())
        with mock.patch.object(model_check, "_java_ok", return_value=True), \
                mock.patch.dict(os.environ, {"MODEL_LOG_DIR": logs}), \
                mock.patch.object(model_trace, "check_log",
                                  verdicts(table)), \
                mock.patch.object(model_trace.model_check, "tlc_jar"), \
                mock.patch("sys.stdout", out):
            code = model_check.main(argv)
        return code, out.getvalue()

    def test_check_prints_a_line_for_each_log(self):
        argv = ["trace", "check", str(PASS / "lane-basic.json"),
                str(FORGED / "first-snap.json"), "--jobs", "1"]
        code, out = self.run_main(
            argv, {"lane-basic": ("passed", 22), "first-snap": ("rejected", 2)}
        )
        self.assertEqual(code, 1)
        self.assertIn("lane-basic: passed", out)
        self.assertIn("first-snap: rejected at 3 (ret)", out)
        self.assertIn('"cl": "closed"', out)

    def test_check_is_green_only_when_all_pass(self):
        code, out = self.run_main(
            ["trace", "check", str(PASS / "lane-basic.json")],
            {"lane-basic": ("passed", 22)},
        )
        self.assertEqual(code, 0)

    def test_an_invalid_log_is_an_error(self):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "broken.json"
            path.write_text(json.dumps(BAD_LOGS[0]))
            code, out = self.run_main(["trace", "check", str(path)], {})
        self.assertEqual(code, 1)
        self.assertIn("broken: error", out)

    def table_of_fixtures(self, shift=0):
        table = {p.stem: ("passed", 0) for p in PASS.glob("*.json")}
        for path in FORGED.glob("*.json"):
            at = json.loads(path.read_text())["expect"]["rejected_at"]
            table[path.stem] = ("rejected", max(0, at - 1 + shift))
        return table

    def test_fixtures_green_when_each_breaks_where_it_says(self):
        code, out = self.run_main(["trace", "fixtures", "--jobs", "2"],
                                  self.table_of_fixtures())
        self.assertEqual(code, 0, out)

    def test_fixtures_red_on_another_step(self):
        code, out = self.run_main(["trace", "fixtures", "--jobs", "2"],
                                  self.table_of_fixtures(shift=-1))
        self.assertEqual(code, 1)

    def test_fixtures_red_when_a_pass_is_rejected(self):
        table = self.table_of_fixtures()
        table["lane-basic"] = ("rejected", 3)
        code, out = self.run_main(["trace", "fixtures"], table)
        self.assertEqual(code, 1)
        self.assertIn("lane-basic", out)


# The corpus runner: the generator, TLC and the tables are all stand-ins.

MUTATION_NAMES = sorted(
    {m.name for m in model_check.load_mutations(
        model_check.MODEL_DIR / "mutations.txt")}
)


def seed_log(name, window=1, said=1, error=None):
    """A valid log with `window` and `said` nested calls."""
    log = copy.deepcopy(GOOD)
    log["name"] = name
    events = [
        enqueue("j1"),
        ret(snap(queue=["j1"], j1="queued"), job="j1"),
        {"do": "flush"},
        {"do": "window", "job": "j1", "core": "L", "answer": True,
         "done": [], "back": []},
    ]
    for _ in range(window):
        events += call("cancel", snap(j1="window"), job="j2",
                       **{"in": "window"})
    events.append({"do": "start", "job": "j1"})
    if said:
        events.append({"do": "said", "core": "L", "done": [], "back": []})
        for _ in range(said):
            events += call("cancel", snap(j1="running"), job="j2",
                           **{"in": "said"})
    events.append({"do": "quiet", "snap": snap(j1="running")})
    if error is not None:
        events.append({"do": "error", "message": error})
    log["events"] = events
    return validate(log)


class FakeDart:
    """Stands in for `dart run bin/generate.dart`."""

    def __init__(self, make=None, targeted=None, code=0, extra=None):
        self.calls = []
        self.make = make or (lambda seed, size: seed_log(f"seed-{seed}"))
        self.targeted = targeted or {}
        self.code = code
        self.extra = extra

    def __call__(self, args):
        self.calls.append(list(args))
        if args == ["--targeted-mutants"]:
            return subprocess.CompletedProcess(
                args, 0, json.dumps(self.targeted), "")
        opts = dict(zip(args[::2], args[1::2]))
        out = pathlib.Path(opts["--out"])
        out.mkdir(parents=True, exist_ok=True)
        if "--seeds" in opts:
            for seed in model_trace.parse_seeds(opts["--seeds"]):
                log = self.make(seed, opts.get("--size", "push"))
                if log is not None:
                    (out / f"seed-{seed}.json").write_text(json.dumps(log))
        else:
            for name in self.targeted:
                (out / f"{name}.json").write_text(
                    json.dumps(seed_log(name)))
        if self.extra:
            (out / self.extra).write_text("{}")
        return subprocess.CompletedProcess(args, self.code, "", "boom")


def default_decide(corpus, mut, log):
    if "expect" in log:
        return "rejected", log["expect"]["rejected_at"] - 1
    return "passed", len(log["events"])


class FakeTLC:
    """Stands in for `check_log`: the corpus is the parent of out_dir."""

    def __init__(self, decide=default_decide):
        self.calls = []
        self.decide = decide

    def __call__(self, log, *, name, mut="none", heap_mb, out_dir=None):
        corpus = out_dir.parent.name
        self.calls.append((corpus, mut, log["name"]))
        kind, reached = self.decide(corpus, mut, log)
        out = out_dir / f"{name}.txt"
        out.write_text(f"{corpus} {mut} {log['name']}")
        return TraceVerdict(kind, reached, len(log["events"]), out)

    def corpora(self):
        return {c for c, _, _ in self.calls}


def table_text(rows=None, drop=()):
    rows = rows or {}
    lines = ["# a header"]
    for name in MUTATION_NAMES:
        if name not in drop:
            outcome = rows.get(name, "caught")
            lines.append(f"{name} {outcome} because of a reason")
    return "\n".join(lines) + "\n"


class Env:
    """A green world for the trace commands, in a temporary directory."""

    def __init__(self, test, *, dart=None, tlc=None, known="",
                 table=None, reference=(1001, 1002)):
        self.test = test
        self.dart = dart or FakeDart()
        self.tlc = tlc or FakeTLC()
        root = pathlib.Path(test.enterContext(tempfile.TemporaryDirectory()))
        self.root = root
        self.logs = root / "logs"
        self.reference = root / "reference"
        self.reference.mkdir()
        (self.reference / ".gitkeep").write_text("")
        for seed in reference:
            (self.reference / f"seed-{seed}.json").write_text(
                json.dumps(seed_log(f"seed-{seed}")))
        self.known = root / "known.txt"
        self.known.write_text("# known\n" + known)
        self.table = root / "mutations.txt"
        self.table.write_text(table_text() if table is None else table)
        for target, value in (
            ("PUSH_SEEDS", range(1, 4)),
            ("FULL_SEEDS", range(1, 6)),
            ("REFERENCE_SEEDS", (1001, 1002)),
            ("NESTED_MIN", {"window": 1, "said": 1}),
            ("WINDOW_MIN", {}),
            ("REFERENCE_DIR", self.reference),
            ("KNOWN", self.known),
            ("TRACE_MUTATIONS", self.table),
            ("_dart", self.dart),
            ("check_log", self.tlc),
        ):
            test.enterContext(mock.patch.object(model_trace, target, value))
        test.enterContext(
            mock.patch.object(model_check, "_java_ok", return_value=True))
        test.enterContext(mock.patch.object(model_check, "tlc_jar"))
        test.enterContext(
            mock.patch.dict(os.environ, {"MODEL_LOG_DIR": str(self.logs)}))

    def run(self, *argv):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), \
                contextlib.redirect_stderr(out):
            code = model_check.main(["trace", *argv, "--jobs", "2"])
        return code, out.getvalue()


class SeedSets(unittest.TestCase):
    def test_seed_ranges(self):
        self.assertEqual(model_trace.seed_ranges([1, 2, 3, 5, 7, 8]),
                         "1..3,5,7..8")
        self.assertEqual(model_trace.parse_seeds("1..3,5,7..8"),
                         [1, 2, 3, 5, 7, 8])
        for bad_list in ("1..3,2", "3..1", "x", "1...3", ""):
            with self.subTest(bad_list), self.assertRaises(ValueError):
                model_trace.parse_seeds(bad_list)
        with self.assertRaises(ValueError):
            model_trace.seed_ranges([1, 1])

    def test_reference_is_apart_from_the_fresh_corpora(self):
        self.assertIsInstance(model_trace.REFERENCE_SEEDS, tuple)
        fresh = set(model_trace.PUSH_SEEDS) | set(model_trace.FULL_SEEDS)
        self.assertFalse(set(model_trace.REFERENCE_SEEDS) & fresh)

    def test_replacement_skips_pinned(self):
        self.assertEqual(
            replacement_seed(range(1001, 1020), {1020}, set(range(1, 41))),
            1021,
        )
        self.assertEqual(replacement_seed((5, 1001), set(), {1002}), 1003)

    def test_replacement_refuses_overlaps(self):
        with self.assertRaises(ValueError):
            replacement_seed(range(1001, 1020), {1005}, set())
        with self.assertRaises(ValueError):
            replacement_seed(range(1001, 1020), set(), {1019})


class Generate(unittest.TestCase):
    def setUp(self):
        self.out = pathlib.Path(
            self.enterContext(tempfile.TemporaryDirectory())) / "out"

    def generate(self, dart, **kwargs):
        with mock.patch.object(model_trace, "_dart", dart):
            return model_trace.generate(self.out, **kwargs)

    def test_empty_corpus_is_red(self):
        dart = FakeDart(make=lambda seed, size: None)
        with self.assertRaisesRegex(RuntimeError, "seed-1"):
            self.generate(dart, seeds=range(1, 41))

    def test_empty_corpus_is_red_in_fresh(self):
        env = Env(self, dart=FakeDart(make=lambda seed, size: None))
        code, out = env.run("fresh")
        self.assertNotEqual(code, 0)
        self.assertFalse(env.tlc.calls)
        self.assertNotIn("0 of 0", out)

    def test_empty_seed_list_is_refused(self):
        env = Env(self)
        code, out = env.run("fresh", "--seeds", "")
        self.assertNotEqual(code, 0, out)
        self.assertFalse(env.dart.calls)
        self.assertFalse(env.tlc.calls)

    def test_missing_seed_is_red(self):
        dart = FakeDart(make=lambda seed, size:
                        None if seed == 17 else seed_log(f"seed-{seed}"))
        with self.assertRaisesRegex(RuntimeError, "seed-17"):
            self.generate(dart, seeds=range(1, 41))

    def test_seed_set_with_gap(self):
        dart = FakeDart()
        seeds = [*range(1001, 1020), *range(1021, 1062)]
        paths = self.generate(dart, seeds=seeds)
        self.assertEqual(len(dart.calls), 1)
        args = dart.calls[0]
        self.assertEqual(args[args.index("--seeds") + 1],
                         "1001..1019,1021..1061")
        self.assertEqual(args[args.index("--size") + 1], "push")
        self.assertEqual([p.name for p in paths],
                         [f"seed-{s}.json" for s in seeds])
        self.assertFalse((self.out / "seed-1020.json").exists())

    def test_size_goes_to_the_generator(self):
        dart = FakeDart()
        self.generate(dart, seeds=[3], size="full")
        args = dart.calls[0]
        self.assertEqual(args[args.index("--size") + 1], "full")

    def test_foreign_name_is_red(self):
        dart = FakeDart(make=lambda seed, size: seed_log(
            "seed-3" if seed == 2 else f"seed-{seed}"))
        with self.assertRaisesRegex(RuntimeError, "seed-2"):
            self.generate(dart, seeds=[1, 2])
        ref = self.out.parent / "ref"
        ref.mkdir()
        for seed in (1001, 1002):
            (ref / f"seed-{seed}.json").write_text(json.dumps(
                seed_log("seed-1001")))
        with mock.patch.object(model_trace, "REFERENCE_SEEDS",
                               (1001, 1002)), \
                self.assertRaisesRegex(RuntimeError, "seed-1002"):
            load_reference(ref, {})

    def test_an_empty_log_file_is_red(self):
        def dart(args):
            out = pathlib.Path(args[args.index("--out") + 1])
            out.mkdir(parents=True)
            (out / "seed-1.json").write_text("")
            return subprocess.CompletedProcess(args, 0, "", "")

        with self.assertRaisesRegex(RuntimeError, "seed-1.json"):
            self.generate(dart, seeds=[1])

    def test_a_failed_generator_is_red(self):
        with self.assertRaisesRegex(RuntimeError, "boom"):
            self.generate(FakeDart(code=1), seeds=[1])

    def test_an_extra_file_is_red(self):
        with self.assertRaisesRegex(RuntimeError, "stray.json"):
            self.generate(FakeDart(extra="stray.json"), seeds=[1])

    def test_out_must_be_empty(self):
        self.out.mkdir()
        (self.out / "old.json").write_text("{}")
        with self.assertRaises(ValueError):
            self.generate(FakeDart(), seeds=[1])

    def test_nothing_to_generate(self):
        with self.assertRaises(ValueError):
            self.generate(FakeDart())

    def test_no_targeted_scenarios_yet(self):
        dart = FakeDart()
        self.assertEqual(self.generate(dart, targeted=True), [])
        self.assertEqual(dart.calls, [["--targeted-mutants"]])

    def test_targeted_are_the_names_of_the_generator(self):
        dart = FakeDart(targeted={"drainDrop": "noPumpOnDrainDrop"})
        paths = self.generate(dart, targeted=True)
        self.assertEqual([p.name for p in paths], ["drainDrop.json"])
        self.assertIn(["--targeted", "all", "--out", str(self.out)],
                      dart.calls)
        out2 = self.out.parent / "out2"
        dart = FakeDart(targeted={"drainDrop": "noPumpOnDrainDrop"},
                        extra="other.json")
        with mock.patch.object(model_trace, "_dart", dart), \
                self.assertRaisesRegex(RuntimeError, "other.json"):
            model_trace.generate(out2, targeted=True)

    def test_a_targeted_scenario_names_a_mutation(self):
        dart = FakeDart(targeted={"drainDrop": "noPumpOnDrainDrops"})
        with mock.patch.object(model_trace, "_dart", dart), \
                self.assertRaisesRegex(RuntimeError, "noPumpOnDrainDrops"):
            model_trace.targeted_mutants()


DRAIN = {"drainDrop": "noPumpOnDrainDrop"}


class Reference(unittest.TestCase):
    def test_load_reference(self):
        env = Env(self)
        (env.reference / "drainDrop.json").write_text(
            json.dumps(seed_log("drainDrop")))
        logs = load_reference(env.reference, DRAIN)
        self.assertEqual(sorted(logs), ["drainDrop", "seed-1001",
                                        "seed-1002"])

    def test_targeted_files_are_those_of_the_generator(self):
        env = Env(self)
        with self.assertRaisesRegex(RuntimeError, "drainDrop"):
            load_reference(env.reference, DRAIN)
        (env.reference / "drainDrop.json").write_text(
            json.dumps(seed_log("drainDrop")))
        with self.assertRaisesRegex(RuntimeError, "drainDrop"):
            load_reference(env.reference, {})
        for command in ("push", "mutations"):
            with self.subTest(command):
                code, out = env.run(command)
                self.assertNotEqual(code, 0, out)
                self.assertIn("drainDrop", out)
                self.assertFalse(env.tlc.calls)

    def test_empty_reference_is_red(self):
        env = Env(self, reference=())
        with self.assertRaises(RuntimeError):
            load_reference(env.reference, {})
        code, out = env.run("push")
        self.assertNotEqual(code, 0)
        self.assertFalse(env.tlc.calls)

    def test_reference_missing_seed_is_red(self):
        env = Env(self, reference=(1001,))
        with self.assertRaisesRegex(RuntimeError, "seed-1002"):
            load_reference(env.reference, {})
        for command in ("push", "mutations"):
            with self.subTest(command):
                code, out = env.run(command)
                self.assertNotEqual(code, 0)
                self.assertIn("seed-1002", out)
                self.assertFalse(env.tlc.calls)

    def test_an_extra_seed_is_red(self):
        env = Env(self, reference=(1001, 1002, 1003))
        with self.assertRaisesRegex(RuntimeError, "seed-1003"):
            load_reference(env.reference, {})


class Known(unittest.TestCase):
    def known(self, text):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "known.txt"
            path.write_text(text)
            return load_known(path)

    def test_load_known(self):
        known = self.known(
            "# comment\n\npush seed-3 12 2026-12-01-x-report.md\n"
            "pinned seed-1020 7 2026-12-01-y-report.md\n"
        )
        self.assertEqual(known, {
            ("push", "seed-3"): (12, "2026-12-01-x-report.md"),
            ("pinned", "seed-1020"): (7, "2026-12-01-y-report.md"),
        })

    def test_bad_known_lines(self):
        for line in ("push seed-3 12", "fresh seed-3 12 r.md",
                     "push seed-3 0 r.md", "push seed-3 x r.md",
                     "pinned drainDrop 3 r.md",
                     "push seed-3 1 r.md\npush seed-3 2 r.md"):
            with self.subTest(line), self.assertRaises(ValueError):
                self.known(line + "\n")

    def verdict(self, kind, at=None):
        return TraceVerdict(kind, None if at is None else at - 1, 20, None)

    KNOWN = {("push", "seed-3"): (12, "2026-12-01-x-report.md")}

    def test_known_rejected_at_its_event_is_green(self):
        ok, note = judge("push", "seed-3", self.verdict("rejected", 12),
                         self.KNOWN)
        self.assertTrue(ok)
        self.assertIn("known", note)

    def test_known_passing_is_red(self):
        ok, note = judge("push", "seed-3", self.verdict("passed"),
                         self.KNOWN)
        self.assertFalse(ok)
        self.assertEqual(
            note, "known discrepancy passes: remove seed-3 from known.txt")

    def test_known_at_other_event_is_red(self):
        ok, note = judge("push", "seed-3", self.verdict("rejected", 11),
                         self.KNOWN)
        self.assertFalse(ok)

    def test_known_of_other_corpus_is_red(self):
        ok, _ = judge("full", "seed-3", self.verdict("rejected", 12),
                      self.KNOWN)
        self.assertFalse(ok)

    def test_known_error_is_red(self):
        for known in (self.KNOWN, {}):
            ok, note = judge("push", "seed-3", self.verdict("error"), known)
            self.assertFalse(ok)
            self.assertEqual(note, "error")

    def test_unknown_logs(self):
        self.assertTrue(judge("push", "seed-4", self.verdict("passed"),
                              self.KNOWN)[0])
        self.assertFalse(judge("push", "seed-4",
                               self.verdict("rejected", 5), self.KNOWN)[0])

    def test_known_in_fresh(self):
        def decide(corpus, mut, log):
            if log["name"] == "seed-2":
                return "rejected", 3
            return default_decide(corpus, mut, log)

        env = Env(self, tlc=FakeTLC(decide),
                  known="push seed-2 4 2026-12-01-x-report.md\n")
        code, out = env.run("fresh")
        self.assertEqual(code, 0, out)
        env.known.write_text("push seed-2 5 2026-12-01-x-report.md\n")
        code, out = env.run("fresh")
        self.assertEqual(code, 1, out)


class ErrorEvent(unittest.TestCase):
    def test_error_event_is_red(self):
        log = seed_log("seed-1", error="StateError: nested keep")
        with mock.patch.object(model_check, "run_tlc") as run_tlc:
            v = model_trace.check_log(log, name="seed-1", heap_mb=512)
        run_tlc.assert_not_called()
        self.assertEqual(v.kind, "error")
        self.assertFalse(judge("push", "seed-1", v, {})[0])

    def test_error_event_is_an_error_line(self):
        def make(seed, size):
            return seed_log(f"seed-{seed}",
                            error="StateError: x" if seed == 2 else None)

        # Even a TLC that says "rejected" at the error does not decide.
        env = Env(self, dart=FakeDart(make=make),
                  tlc=FakeTLC(lambda c, m, log: ("rejected",
                                                 len(log["events"]) - 1)))
        code, out = env.run("fresh")
        self.assertNotEqual(code, 0)
        self.assertIn("seed-2: error", out)
        self.assertIn("StateError: x", out)
        self.assertNotIn("seed-2: rejected", out)


def windowed_log(name):
    """A valid log whose enqueue says a line with a cancel nested in it,
    and whose cancel has a job finish with a cancel nested in its window."""
    log = copy.deepcopy(GOOD)
    log["name"] = name
    log["events"] = [
        enqueue("j1"),
        line("enqueue"),
        *call("cancel", snap(), job="j2", **{"in": "line"}),
        ret(snap(queue=["j1"], j1="queued"), job="j1"),
        {"do": "cancel", "job": "j1"},
        line("remove"),
        {"do": "fin", "job": "j1", "done": [], "back": []},
        *call("cancel", snap(), job="j2", **{"in": "fin"}),
        ret(snap(j1="done")),
    ]
    log["events"][-1]["snap"]["jobs"]["j1"]["out"] = "cancelled"
    log["events"][-1]["snap"]["jobs"]["j1"]["why"] = "manual"
    log["events"][-1]["snap"]["jobs"]["j1"]["started"] = False
    return validate(log)


class Nested(unittest.TestCase):
    def test_nested_counts(self):
        logs = [seed_log("a", window=2, said=0),
                seed_log("b", window=1, said=3)]
        none = {"window": 0, "said": 0, "line": 0, "fin": 0, "heard": 0}
        self.assertEqual(nested_counts(logs), {**none, "window": 3,
                                               "said": 3})
        self.assertEqual(nested_counts([]), none)

    def test_nested_counts_count_the_windows_of_a_call(self):
        counts = nested_counts([windowed_log("a"), windowed_log("b")])
        self.assertEqual(counts["line"], 2)
        self.assertEqual(counts["fin"], 2)
        self.assertEqual(counts["heard"], 0)

    def test_nested_min_is_at_least_five(self):
        self.assertEqual(set(model_trace.NESTED_MIN),
                         {"window", "said", "line", "fin", "heard"})
        for kind, least in model_trace.NESTED_MIN.items():
            with self.subTest(kind):
                self.assertGreaterEqual(least, 5)

    def test_window_counts(self):
        counts = model_trace.window_counts([windowed_log("a"),
                                            seed_log("b")])
        self.assertEqual(set(counts), set(model_trace.WINDOW_MIN))
        self.assertEqual(counts["line enqueue"], 1)
        self.assertEqual(counts["line remove"], 1)
        self.assertEqual(counts["fin"], 1)
        self.assertEqual(counts["heard"], 0)
        self.assertEqual(counts["line close"], 0)

    def test_window_min_knows_every_window_of_a_call(self):
        self.assertEqual(
            set(model_trace.WINDOW_MIN),
            {f"line {kind}" for kind in model_trace.LINE_KINDS}
            | {"fin", "heard"},
        )
        for kind, least in model_trace.WINDOW_MIN.items():
            with self.subTest(kind):
                self.assertGreaterEqual(least, 1)

    def test_windows_below_min_are_red(self):
        problems = model_trace.window_problems(
            {"fin": 0, "heard": 4}, {"fin": 1, "heard": 1})
        self.assertEqual(len(problems), 1)
        self.assertIn("fin", problems[0])
        self.assertIn("minimum 1", problems[0])
        for command in ("fresh", "push"):
            with self.subTest(command):
                env = Env(self)
                with mock.patch.object(model_trace, "WINDOW_MIN",
                                       {"heard": 1}):
                    code, out = env.run(command)
                self.assertNotEqual(code, 0, out)
                self.assertIn("windows heard: 0, below the minimum 1", out)

    def test_nested_below_min_is_red(self):
        problems = model_trace.nested_problems({"window": 3, "said": 9},
                                               {"window": 5, "said": 5})
        self.assertEqual(len(problems), 1)
        self.assertIn("window", problems[0])
        self.assertIn("3", problems[0])
        self.assertIn("5", problems[0])
        dart = FakeDart(make=lambda seed, size:
                        seed_log(f"seed-{seed}", said=0))
        for command in ("fresh", "push"):
            with self.subTest(command):
                env = Env(self, dart=dart)
                code, out = env.run(command)
                self.assertNotEqual(code, 0, out)
                self.assertIn("said", out)
                self.assertIn("minimum 1", out)

    def test_a_seed_list_skips_the_minimum(self):
        dart = FakeDart(make=lambda seed, size:
                        seed_log(f"seed-{seed}", said=0))
        env = Env(self, dart=dart)
        code, out = env.run("fresh", "--seeds", "7")
        self.assertEqual(code, 0, out)
        self.assertNotIn("nested calls", out)
        code, out = env.run("full")
        self.assertIn("minimum 1", out)


class Push(unittest.TestCase):
    def test_push_is_green(self):
        env = Env(self)
        code, out = env.run("push")
        self.assertEqual(code, 0, out)
        self.assertEqual(env.tlc.corpora(), {"fixtures", "push",
                                             "reference"})
        self.assertEqual({m for _, m, _ in env.tlc.calls}, {"none"})
        seeds = [args for args in env.dart.calls if "--seeds" in args]
        self.assertEqual([a[a.index("--seeds") + 1] for a in seeds],
                         ["1..3"])

    def test_push_needs_full_table(self):
        env = Env(self, table=table_text(drop=[MUTATION_NAMES[0]]))
        code, out = env.run("push")
        self.assertNotEqual(code, 0)
        self.assertIn(MUTATION_NAMES[0], out)
        self.assertFalse(env.tlc.calls)
        self.assertFalse(env.dart.calls)
        env.table.unlink()
        code, out = env.run("push")
        self.assertNotEqual(code, 0)
        self.assertFalse(env.tlc.calls)
        code, out = env.run("fresh")
        self.assertEqual(code, 0, out)
        code, out = env.run("mutations", "--measure", "--only", "pickLast")
        self.assertEqual(code, 0, out)

    def test_pinned_seed_is_checked(self):
        for kind, at, green in (("rejected", 7, True),
                                ("passed", None, False),
                                ("rejected", 8, False)):
            with self.subTest(kind=kind, at=at):
                def decide(corpus, mut, log, kind=kind, at=at):
                    if corpus == "pinned":
                        return kind, (at or 1) - 1
                    return default_decide(corpus, mut, log)

                env = Env(self, tlc=FakeTLC(decide),
                          known="pinned seed-1020 7 2026-12-01-x.md\n")
                code, out = env.run("push")
                self.assertEqual(code == 0, green, out)
                self.assertIn(("pinned", "none", "seed-1020"),
                              env.tlc.calls)
                args = next(a for a in env.dart.calls
                            if "--seeds" in a and "1020" in a)
                self.assertEqual(args[args.index("--size") + 1], "push")

    def test_pinned_seed_must_leave_the_reference(self):
        env = Env(self, known="pinned seed-1001 7 2026-12-01-x.md\n")
        code, out = env.run("push")
        self.assertNotEqual(code, 0)
        self.assertFalse(env.tlc.calls)

    def test_pinned_seed_must_leave_the_fresh_corpora(self):
        # Env: PUSH_SEEDS 1..3, FULL_SEEDS 1..5.
        for seed in (3, 5):
            with self.subTest(seed=seed):
                env = Env(self,
                          known=f"pinned seed-{seed} 7 2026-12-01-x.md\n")
                for command in ("push", "update-reference"):
                    code, out = env.run(command)
                    self.assertNotEqual(code, 0, out)
                    self.assertIn(f"{seed}", out)
                self.assertFalse(env.tlc.calls)
                self.assertFalse(env.dart.calls)

    def test_a_known_seed_out_of_its_corpus_is_red(self):
        # Env: PUSH_SEEDS 1..3, FULL_SEEDS 1..5.
        for line in ("push seed-4 7 2026-12-01-x.md",
                     "full seed-6 7 2026-12-01-x.md"):
            with self.subTest(line):
                env = Env(self, known=line + "\n")
                for command in ("push", "fresh", "update-reference"):
                    code, out = env.run(command)
                    self.assertNotEqual(code, 0, out)
                    self.assertIn(line.split()[1], out)
                self.assertFalse(env.tlc.calls)
                self.assertFalse(env.dart.calls)
        env = Env(self, known="full seed-5 7 2026-12-01-x.md\n")
        code, out = env.run("push")
        self.assertEqual(code, 0, out)

    def test_a_rejected_reference_log_is_red(self):
        def decide(corpus, mut, log):
            if corpus == "reference" and log["name"] == "seed-1002":
                return "rejected", 2
            return default_decide(corpus, mut, log)

        env = Env(self, tlc=FakeTLC(decide))
        code, out = env.run("push")
        self.assertEqual(code, 1, out)
        self.assertIn("seed-1002", out)

    def test_full_runs_the_full_corpus_then_mutations(self):
        env = Env(self)
        code, out = env.run("full")
        self.assertEqual(code, 1, out)  # the fake catches nothing
        seeds = [a for a in env.dart.calls if "--seeds" in a]
        self.assertEqual(seeds[0][seeds[0].index("--size") + 1], "full")
        self.assertIn("full", env.tlc.corpora())
        self.assertTrue(any(m != "none" for _, m, _ in env.tlc.calls))


def catching_drain(decide=default_decide):
    """A fake TLC whose noPumpOnDrainDrop rejects drainDrop at event 4."""
    def wrapped(corpus, mut, log):
        if mut == "noPumpOnDrainDrop" and log["name"] == "drainDrop":
            return "rejected", 3
        return decide(corpus, mut, log)
    return FakeTLC(wrapped)


class Targeted(unittest.TestCase):
    def env(self, tlc):
        env = Env(self, dart=FakeDart(targeted=DRAIN), tlc=tlc)
        (env.reference / "drainDrop.json").write_text(
            json.dumps(seed_log("drainDrop")))
        return env

    def test_push_runs_a_targeted_log_under_its_mutant(self):
        env = self.env(catching_drain())
        code, out = env.run("push")
        self.assertEqual(code, 0, out)
        self.assertIn(("reference", "none", "drainDrop"), env.tlc.calls)
        self.assertIn(("targeted", "noPumpOnDrainDrop", "drainDrop"),
                      env.tlc.calls)
        self.assertEqual(
            [c for c in env.tlc.calls if c[0] == "targeted"],
            [("targeted", "noPumpOnDrainDrop", "drainDrop")])
        self.assertIn("targeted: 1 of 1 as expected", out)

    def test_targeted_needs_its_mutant(self):
        env = self.env(FakeTLC())
        code, out = env.run("push")
        self.assertEqual(code, 1, out)
        self.assertIn("drainDrop", out)
        self.assertIn("noPumpOnDrainDrop", out)
        self.assertIn("targeted: 0 of 1 as expected", out)

    def test_targeted_error_under_its_mutant_is_red(self):
        def decide(corpus, mut, log):
            if mut == "noPumpOnDrainDrop":
                return "error", None
            return default_decide(corpus, mut, log)

        env = self.env(FakeTLC(decide))
        code, out = env.run("push")
        self.assertEqual(code, 1, out)

    def test_targeted_needs_the_clean_model_too(self):
        def decide(corpus, mut, log):
            if mut == "none" and log["name"] == "drainDrop":
                return "rejected", 2
            return default_decide(corpus, mut, log)

        env = self.env(catching_drain(decide))
        code, out = env.run("push")
        self.assertEqual(code, 1, out)
        self.assertIn("reference: 2 of 3 as expected", out)

    def test_push_runs_the_targeted_scenarios_of_the_code(self):
        env = self.env(catching_drain())
        code, out = env.run("push")
        self.assertEqual(code, 0, out)
        self.assertIn(["--targeted", "all", "--out"],
                      [a[:3] for a in env.dart.calls])
        self.assertEqual(
            [c for c in env.tlc.calls if c[0] == "fresh-targeted"],
            [("fresh-targeted", "none", "drainDrop")])
        self.assertIn("fresh-targeted: 1 of 1 as expected", out)

    def test_a_rejected_fresh_targeted_log_is_red(self):
        # The reference still passes: only the log of the code as it is
        # now is rejected.
        def decide(corpus, mut, log):
            if corpus == "fresh-targeted":
                return "rejected", 2
            return default_decide(corpus, mut, log)

        env = self.env(catching_drain(decide))
        code, out = env.run("push")
        self.assertEqual(code, 1, out)
        self.assertIn("fresh-targeted: 0 of 1 as expected", out)
        self.assertIn("reference: 3 of 3 as expected", out)
        self.assertIn("not a known discrepancy", out)


class Outputs(unittest.TestCase):
    def test_outputs_do_not_overwrite(self):
        env = Env(self)
        a, b = env.root / "a", env.root / "b"
        for d in (a, b):
            d.mkdir()
            (d / "seed-1.json").write_text(json.dumps(seed_log("seed-1")))
        tasks = [model_trace.Task("push", a / "seed-1.json"),
                 model_trace.Task("reference", b / "seed-1.json")]
        results = list(model_trace.check_tasks(tasks, jobs=2, heap=512,
                                               root=env.logs))
        outs = {r.verdict.output for r in results}
        self.assertEqual(outs, {
            env.logs / "push" / "none" / "seed-1.txt",
            env.logs / "reference" / "none" / "seed-1.txt",
        })
        for out in outs:
            self.assertTrue(out.with_suffix(".json").is_file())

    def test_same_names_in_one_run_do_not_overwrite(self):
        env = Env(self)
        a, b = env.root / "a", env.root / "b"
        for d in (a, b):
            d.mkdir()
            (d / "x.json").write_text(json.dumps(seed_log("x")))
        code, out = env.run("check", str(a / "x.json"), str(b / "x.json"))
        self.assertEqual(code, 0, out)
        files = sorted(
            p.name for p in (env.logs / "check" / "none").glob("*.txt"))
        self.assertEqual(len(files), 2, files)


def v(kind, at=None):
    return TraceVerdict(kind, None if at is None else at - 1, 9, None)


CLEAN = {"A": v("passed"), "B": v("passed")}


class MutationOutcome(unittest.TestCase):
    def test_mutation_table_names_match(self):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "mutations.txt"
            names = set(MUTATION_NAMES)
            path.write_text(table_text({"noRestart": "missed"}))
            table = load_trace_mutations(path, names)
            self.assertEqual(table["noRestart"][0], "missed")
            self.assertEqual(table["pickLast"],
                             ("caught", "because of a reason"))
            for text in (
                table_text(drop=["pickLast"]),
                table_text() + "madeUp caught reason\n",
                table_text() + "pickLast caught again\n",
                table_text({"pickLast": "maybe"}),
                table_text().replace("pickLast caught because of a reason",
                                     "pickLast caught"),
            ):
                path.write_text(text)
                with self.subTest(text), self.assertRaises(ValueError):
                    load_trace_mutations(path, names)

    def test_there_are_36_names(self):
        self.assertEqual(len(MUTATION_NAMES), 36)

    def test_catch_counts_only_clean_logs(self):
        clean = {"A": v("rejected", 3), "B": v("passed")}
        self.assertEqual(
            mutation_outcome({"A", "B"}, clean, {"A": v("rejected", 3)}),
            "error")

    def test_error_is_never_missed(self):
        self.assertEqual(
            mutation_outcome({"A", "B"}, CLEAN,
                             {"A": v("passed"), "B": v("error")}),
            "error")

    def test_missed_needs_every_log(self):
        self.assertEqual(
            mutation_outcome({"A", "B"}, CLEAN, {"A": v("passed")}),
            "error")
        self.assertEqual(
            mutation_outcome({"A", "B"}, CLEAN,
                             {"A": v("passed"), "B": v("passed")}),
            "missed")

    def test_early_caught_is_caught(self):
        self.assertEqual(
            mutation_outcome({"A", "B"}, CLEAN, {"A": v("rejected", 4)}),
            "caught")

    def test_error_in_flight_is_error(self):
        self.assertEqual(
            mutation_outcome({"A", "B"}, CLEAN,
                             {"A": v("rejected", 4), "B": v("error")}),
            "error")

    def test_other_errors(self):
        self.assertEqual(mutation_outcome(set(), {}, {}), "error")
        self.assertEqual(
            mutation_outcome({"A", "B"}, {"A": v("passed")},
                             {"A": v("rejected", 2)}), "error")
        self.assertEqual(
            mutation_outcome({"A", "B"}, CLEAN, {"C": v("rejected", 2)}),
            "error")


def catching(*muts):
    """A fake TLC whose mutants in `muts` reject seed-1001 at event 2."""
    def decide(corpus, mut, log):
        if mut in muts and log["name"] == "seed-1001":
            return "rejected", 1
        return default_decide(corpus, mut, log)
    return FakeTLC(decide)


class Mutations(unittest.TestCase):
    def test_strict_run_follows_the_table(self):
        rows = {n: "missed" for n in MUTATION_NAMES if n != "pickLast"}
        env = Env(self, tlc=catching("pickLast"), table=table_text(rows))
        code, out = env.run("mutations")
        self.assertEqual(code, 0, out)

    def test_missed_row_caught_is_red(self):
        env = Env(self, tlc=catching("pickLast"),
                  table=table_text({"pickLast": "missed"}))
        code, out = env.run("mutations", "--only", "pickLast")
        self.assertEqual(code, 1, out)
        self.assertIn("pickLast", out)

    def test_caught_row_missed_is_red(self):
        env = Env(self, tlc=catching())
        code, out = env.run("mutations", "--only", "pickLast")
        self.assertEqual(code, 1, out)

    def test_error_is_never_missed_by_the_command(self):
        def decide(corpus, mut, log):
            if mut == "noRestart" and log["name"] == "seed-1002":
                return "error", None
            return default_decide(corpus, mut, log)

        env = Env(self, tlc=FakeTLC(decide),
                  table=table_text({"noRestart": "missed"}))
        code, out = env.run("mutations", "--only", "noRestart")
        self.assertEqual(code, 1, out)

    def test_measure_needs_no_table(self):
        env = Env(self, tlc=catching("pickLast"))
        env.table.unlink()
        code, out = env.run("mutations", "--measure", "--only", "pickLast",
                            "noRestart")
        self.assertEqual(code, 0, out)
        lines = out.splitlines()
        self.assertTrue(any(ln.startswith("pickLast caught ")
                            for ln in lines), out)
        self.assertTrue(any(ln.startswith("noRestart missed ")
                            for ln in lines), out)

    def test_measure_is_red_on_error(self):
        def decide(corpus, mut, log):
            if mut == "noRestart":
                return "error", None
            return default_decide(corpus, mut, log)

        env = Env(self, tlc=FakeTLC(decide))
        code, out = env.run("mutations", "--measure", "--only", "noRestart")
        self.assertEqual(code, 1, out)

    def test_unknown_only_is_refused(self):
        env = Env(self)
        code, out = env.run("mutations", "--only", "pickLats")
        self.assertNotEqual(code, 0)
        self.assertFalse(env.tlc.calls)

    def test_a_dirty_clean_run_is_red(self):
        def decide(corpus, mut, log):
            if mut == "none" and log["name"] == "seed-1002":
                return "rejected", 2
            return default_decide(corpus, mut, log)

        env = Env(self, tlc=FakeTLC(decide))
        code, out = env.run("mutations", "--measure", "--only", "pickLast")
        self.assertEqual(code, 1, out)
        self.assertFalse([c for c in env.tlc.calls if c[1] != "none"])

    def test_a_mutant_stops_at_its_first_rejection(self):
        env = Env(self, tlc=catching("pickLast"))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = model_check.main(["trace", "mutations", "--measure",
                                     "--only", "pickLast", "--jobs", "1"])
        self.assertEqual(code, 0, out.getvalue())
        mutated = [c for c in env.tlc.calls if c[1] == "pickLast"]
        self.assertEqual(mutated, [("reference", "pickLast", "seed-1001")])


class UpdateReference(unittest.TestCase):
    def test_update_reference_lists_changes(self):
        env = Env(self, reference=(1001, 1002, 1003))
        changed = seed_log("seed-1002", window=2)
        dart = FakeDart(make=lambda seed, size:
                        changed if seed == 1002 else seed_log(f"seed-{seed}"))
        with mock.patch.object(model_trace, "_dart", dart), \
                mock.patch.object(model_trace, "REFERENCE_SEEDS",
                                  (1001, 1002, 1004)):
            code, out = env.run("update-reference")
        self.assertEqual(code, 0, out)
        self.assertRegex(out, r"added:.*seed-1004\.json")
        self.assertRegex(out, r"changed:.*seed-1002\.json")
        self.assertRegex(out, r"removed:.*seed-1003\.json")
        self.assertNotRegex(out, r"(added|changed|removed):.*seed-1001")
        names = sorted(p.name for p in env.reference.iterdir())
        self.assertEqual(names, [".gitkeep", "seed-1001.json",
                                 "seed-1002.json", "seed-1004.json"])
        self.assertEqual(
            json.loads((env.reference / "seed-1002.json").read_text()),
            changed)
        sizes = [a[a.index("--size") + 1] for a in dart.calls
                 if "--seeds" in a]
        self.assertEqual(sizes, ["push"])
        self.assertIn(["--targeted-mutants"], dart.calls)

    def test_rejected_new_log_keeps_the_reference(self):
        def decide(corpus, mut, log):
            if log["name"] == "seed-1002":
                return "rejected", 2
            return default_decide(corpus, mut, log)

        env = Env(self, tlc=FakeTLC(decide), reference=(1001,))
        before = {p.name: p.read_text() for p in env.reference.iterdir()}
        code, out = env.run("update-reference")
        self.assertEqual(code, 1, out)
        self.assertIn("seed-1002", out)
        self.assertEqual(
            {p.name: p.read_text() for p in env.reference.iterdir()},
            before)


class TaskOneMinors(unittest.TestCase):
    def test_wrong_types_are_log_errors(self):
        changes = [
            lambda log: ev(log)[2].update({"do": []}),
            lambda log: ev(log)[0].update({"pol": ["seq"]}),
            lambda log: ev(log)[0].update({"key": {}}),
            lambda log: ev(log)[1]["snap"].update({"cl": ["open"]}),
            lambda log: ev(log)[1]["snap"]["jobs"]["j1"].update(
                {"st": ["queued"]}),
            insert(6, call("keep", RUNNING, acc={"x": 1}, jobs=[])),
            lambda log: ev(log)[3].update({"core": ["L"]}),
            lambda log: ev(log)[3].update({"job": ["j1"]}),
            lambda log: ev(log)[1].update({"in": ["line"]}),
            insert(1, [line(["move"])]),
            insert(1, [{"do": "fin", "job": ["j1"], "done": [],
                        "back": []}]),
        ]
        for n, change in enumerate(changes):
            with self.subTest(n), \
                    self.assertRaisesRegex(LogError, r"\bevent \d+"):
                validate(bad(change))
        for n, change in enumerate((
            lambda log: log["accs"]["a1"].update({"time": ["none"]}),
            lambda log: log["accs"]["a1"].update({"pol": {}}),
            lambda log: log["accs"]["a1"].update({"core": ["L"]}),
            lambda log: log["accs"]["a1"].update({"key": ["k"]}),
            lambda log: log.update({"cores": [{"id": ["L"]}]}),
        )):
            with self.subTest(header=n), self.assertRaises(LogError):
                validate(bad(change))

    def test_a_wrong_type_is_an_error_line(self):
        env = Env(self)
        broken = env.root / "broken.json"
        broken.write_text(json.dumps(bad(
            lambda log: ev(log)[2].update({"do": []}))))
        good = env.root / "good.json"
        good.write_text(json.dumps(GOOD))
        code, out = env.run("check", str(broken), str(good))
        self.assertEqual(code, 1, out)
        self.assertIn("broken: error", out)
        self.assertIn("good: passed", out)

    def test_unknown_mutation_is_refused(self):
        env = Env(self)
        code, out = env.run("check", str(PASS / "lane-basic.json"),
                            "--mut", "pickLats")
        self.assertNotEqual(code, 0)
        self.assertIn("pickLats", out)
        self.assertFalse(env.tlc.calls)
        code, out = env.run("check", str(PASS / "lane-basic.json"),
                            "--mut", "pickLast")
        self.assertEqual(code, 0, out)

    def test_forged_by_directory(self):
        env = Env(self)
        root = env.root / "fixtures"
        for d in ("pass", "forged"):
            (root / d).mkdir(parents=True)
        (root / "pass" / "fine.json").write_text(
            json.dumps(seed_log("fine")))
        (root / "forged" / "no-expect.json").write_text(
            json.dumps(seed_log("no-expect")))
        with mock.patch.object(model_trace, "FIXTURES", root):
            code, out = env.run("fixtures")
        self.assertEqual(code, 1, out)
        self.assertRegex(out, r"FAIL.*no-expect")
        self.assertNotRegex(out, r"FAIL.*fine")
        (root / "forged" / "no-expect.json").unlink()
        (root / "forged" / "forged-ok.json").write_text(json.dumps(
            dict(seed_log("forged-ok"), expect={"rejected_at": 2})))
        (root / "pass" / "has-expect.json").write_text(json.dumps(
            dict(seed_log("has-expect"), expect={"rejected_at": 2})))
        with mock.patch.object(model_trace, "FIXTURES", root):
            code, out = env.run("fixtures")
        self.assertEqual(code, 1, out)
        self.assertRegex(out, r"FAIL.*has-expect")
        self.assertNotRegex(out, r"FAIL.*forged-ok")

    def test_default_jobs_respect_the_budget(self):
        with mock.patch("os.cpu_count", return_value=14):
            self.assertEqual(model_trace.default_jobs(), 6)
            self.assertEqual(model_trace.pool_size(None, 40), 6)
            self.assertEqual(model_trace.pool_size(None, 2), 2)
            self.assertEqual(model_trace.pool_size(9, 40), 9)
        with mock.patch("os.cpu_count", return_value=4):
            self.assertEqual(model_trace.default_jobs(), 4)


if __name__ == "__main__":
    unittest.main()
