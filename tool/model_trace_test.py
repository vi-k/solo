"""Guards for tool/model_trace.py: a log is passed only when TLC says so.

Run from the repository root:

    python3 -m unittest tool/model_trace_test.py
"""

import copy
import io
import json
import pathlib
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
    event = {"do": "enqueue", "job": job, "core": "L", "key": "nokey",
             "pol": "seq", "cn": True, "first": False, "ret": job,
             "snap": snap(queue=[job], **{job: "queued"})}
    event.update(extra)
    return event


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
        {"do": "flush"},
        {"do": "window", "job": "j1", "core": "L", "answer": True,
         "done": []},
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


BAD_LOGS = [
    # an unknown do
    bad(lambda log: ev(log)[1].update({"do": "pump"})),
    # an unknown job
    bad(lambda log: ev(log)[3].update({"job": "j9"})),
    # an enqueue without its snapshot
    bad(lambda log: ev(log)[0].pop("snap")),
    # no event at all
    bad(lambda log: ev(log).clear()),
    # a call inside a flush not yet quiet
    bad(lambda log: ev(log).insert(2, enqueue("j2"))),
    # a log that ends inside a flush
    bad(lambda log: ev(log).pop()),
    # a nested call with no callback before it
    bad(lambda log: ev(log).insert(2, enqueue("j2", **{"in": "window"}))),
    # a second end of a job
    bad(lambda log: ev(log).insert(6, {"do": "end", "job": "j1"})),
    # an end before its start
    bad(lambda log: ev(log).insert(1, {"do": "end", "job": "j1"})),
    # a keep naming a job twice
    bad(lambda log: ev(log).insert(5, {
        "do": "keep", "acc": "a1", "jobs": ["j1", "j1"],
        "snap": snap(j1="running")})),
    # a keep with both a job and an accumulator
    bad(lambda log: ev(log).insert(5, {
        "do": "keep", "job": "j1", "acc": "a1", "jobs": ["j1"],
        "snap": snap(j1="running")})),
    # a window whose done names a job that never ended
    bad(lambda log: ev(log)[2].update({"done": ["j1"]})),
]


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


class Grammar(unittest.TestCase):
    def test_good_log(self):
        self.assertEqual(validate(copy.deepcopy(GOOD))["name"], "good")

    def test_bad_logs(self):
        # unknown do, unknown job, enqueue without snap, empty events,
        # a call inside an unclosed flush, a log ending inside a flush,
        # a nested call with no callback before it, a second end of a job,
        # an end before its start, a keep naming a job twice,
        # a keep with both job and acc, a window done naming a job never
        # ended
        for n, log in enumerate(BAD_LOGS):
            with self.subTest(n), self.assertRaises(LogError):
                validate(log)

    def test_the_error_names_the_event(self):
        with self.assertRaisesRegex(LogError, r"\bevent 4\b"):
            validate(BAD_LOGS[1])

    def test_a_log_may_end_inside_a_flush_on_an_error(self):
        log = copy.deepcopy(GOOD)
        ev(log)[-1] = {"do": "error", "message": "StateError: x"}
        validate(log)
        ev(log).append({"do": "quiet", "snap": snap(j1="done")})
        with self.assertRaises(LogError):
            validate(log)

    def test_a_nested_call_follows_its_callback(self):
        log = copy.deepcopy(GOOD)
        ev(log).insert(3, {"do": "cancel", "job": "j1", "in": "window",
                           "snap": snap(j1="done")})
        validate(log)
        ev(log)[3]["in"] = "said"
        with self.assertRaises(LogError):
            validate(log)

    def test_start_closes_the_window(self):
        log = copy.deepcopy(GOOD)
        ev(log).insert(4, {"do": "cancel", "job": "j1", "in": "window",
                           "snap": snap(j1="running")})
        with self.assertRaises(LogError):
            validate(log)

    def test_unchecked_said_opens_no_callback(self):
        log = copy.deepcopy(GOOD)
        ev(log)[2:] = [
            {"do": "said", "core": "L", "checked": False},
            {"do": "cancel", "job": "j1", "in": "said",
             "snap": snap(j1="done")},
            {"do": "quiet", "snap": snap(j1="done")},
        ]
        with self.assertRaises(LogError):
            validate(log)
        ev(log)[2] = {"do": "said", "core": "L", "checked": True, "done": []}
        validate(log)

    def test_keep_of_a_job_names_only_it(self):
        log = copy.deepcopy(GOOD)
        ev(log).insert(5, {"do": "keep", "job": "j1", "jobs": ["j1"],
                           "snap": snap(j1="running")})
        validate(log)
        ev(log)[5]["jobs"] = ["j1", "j2"]
        with self.assertRaises(LogError):
            validate(log)

    def test_keep_of_a_group_as_a_job_is_for_the_model(self):
        log = copy.deepcopy(GOOD)
        ev(log)[0] = {"do": "add", "job": "j1", "acc": "a1", "got": "new",
                      "snap": snap(queue=["j1"], j1="queued")}
        ev(log).insert(5, {"do": "keep", "job": "j1", "jobs": ["j1"],
                           "snap": snap(j1="running")})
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
            change(ev(log)[4]["snap"])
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
                         ("rejected", 8, 8))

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
        with mock.patch.object(model_check, "_java_ok", return_value=True), \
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
            argv, {"lane-basic": ("passed", 15), "first-snap": ("rejected", 0)}
        )
        self.assertEqual(code, 1)
        self.assertIn("lane-basic: passed", out)
        self.assertIn("first-snap: rejected at 1 (enqueue)", out)
        self.assertIn('"cl": "closed"', out)

    def test_check_is_green_only_when_all_pass(self):
        code, out = self.run_main(
            ["trace", "check", str(PASS / "lane-basic.json")],
            {"lane-basic": ("passed", 15)},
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


if __name__ == "__main__":
    unittest.main()
