"""Guards for tool/model_check.py: what the runner must never read as success.

Run from the repository root:

    python3 -m unittest tool/model_check_test.py
"""

import hashlib
import os
import re
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import model_check  # noqa: E402

FIXTURES = pathlib.Path(__file__).parent / "model_check_fixtures"


def fixture(name):
    return (FIXTURES / name).read_text()


class ParsesTlcOutput(unittest.TestCase):
    def test_success(self):
        v = model_check.parse_tlc_output(fixture("success.txt"))
        self.assertEqual(v.kind, "ok")
        self.assertEqual(v.generated, 13404016)
        self.assertEqual(v.distinct, 2616239)
        self.assertEqual(v.depth, 22)

    def test_invariant(self):
        v = model_check.parse_tlc_output(fixture("invariant.txt"))
        self.assertEqual(v.kind, "invariant")
        self.assertEqual(v.invariant, "NoIdleStall")
        self.assertEqual(v.steps, 7)
        self.assertEqual(v.generated, 1167065)
        self.assertEqual(v.distinct, 245751)

    def test_temporal_does_not_count_stuttering(self):
        text = fixture("temporal.txt")
        self.assertIn("State 8: Stuttering", text)
        v = model_check.parse_tlc_output(text)
        self.assertEqual(v.kind, "temporal")
        self.assertEqual(v.steps, 7)

    def test_deadlock(self):
        v = model_check.parse_tlc_output(fixture("deadlock.txt"))
        self.assertEqual(v.kind, "deadlock")

    def test_parse_error(self):
        v = model_check.parse_tlc_output(fixture("parse_error.txt"))
        self.assertEqual(v.kind, "parse_error")

    def test_out_of_memory(self):
        v = model_check.parse_tlc_output(fixture("out_of_memory.txt"))
        self.assertEqual(v.kind, "out_of_memory")

    def test_tlc_own_out_of_memory_messages(self):
        text = fixture("out_of_memory_tlc.txt")
        self.assertNotIn("OutOfMemoryError", text)
        self.assertEqual(
            model_check.parse_tlc_output(text).kind, "out_of_memory"
        )
        self.assertEqual(
            model_check.parse_tlc_output("Error: Out Of Memory.").kind,
            "out_of_memory",
        )

    def test_lasso_line_is_not_a_step(self):
        text = fixture("temporal_lasso.txt")
        self.assertIn("State 8: Back to state 3", text)
        v = model_check.parse_tlc_output(text)
        self.assertEqual(v.kind, "temporal")
        self.assertEqual(v.steps, 7)

    def test_cut_off_output_is_never_ok(self):
        v = model_check.parse_tlc_output(fixture("cut_off.txt"))
        self.assertEqual(v.kind, "unknown")

    def test_empty_output_is_never_ok(self):
        self.assertEqual(model_check.parse_tlc_output("").kind, "unknown")


class ChecksTheConfig(unittest.TestCase):
    def test_symmetry_with_properties_is_refused(self):
        with self.assertRaises(ValueError):
            model_check.check_config(
                "SPECIFICATION Spec\nSYMMETRY Sym\nPROPERTIES\n  P\n"
            )

    def test_symmetry_alone_is_fine(self):
        model_check.check_config("SPECIFICATION Spec\nSYMMETRY Sym\n")

    def test_properties_alone_is_fine(self):
        model_check.check_config("SPECIFICATION Spec\nPROPERTIES\n  P\n")


class FindsProperties(unittest.TestCase):
    def test_properties_line(self):
        text = "SPECIFICATION Spec\nPROPERTIES\n  P\n"
        self.assertTrue(model_check.has_properties(text))

    def test_commented_out_properties_line(self):
        text = "SPECIFICATION Spec\n\\* PROPERTIES\n"
        self.assertFalse(model_check.has_properties(text))


class JavaVersion(unittest.TestCase):
    def test_java_major(self):
        self.assertEqual(
            model_check.java_major('openjdk version "26.0.2" 2026-07-21'), 26
        )
        self.assertEqual(
            model_check.java_major('java version "1.8.0_382"'), 8
        )


class Command(unittest.TestCase):
    def command(self, final_liveness, heap_mb=4096):
        with mock.patch.object(
            model_check, "tlc_jar", return_value=pathlib.Path("tla2tools.jar")
        ):
            return model_check.tlc_command(
                pathlib.Path("x.cfg"),
                workers=1,
                heap_mb=heap_mb,
                final_liveness=final_liveness,
                metadir=pathlib.Path("meta"),
                tmpdir=pathlib.Path("jtmp"),
            )

    def test_command_flags(self):
        cmd = self.command(False)
        self.assertIn("-deadlock", cmd)
        self.assertIn("-XX:+UseParallelGC", cmd)
        self.assertIn("-Xmx4096m", cmd)
        self.assertIn("-Djava.io.tmpdir=jtmp", cmd)
        self.assertIn("-metadir", cmd)
        i = cmd.index("-workers")
        self.assertEqual(cmd[i + 1], "1")
        self.assertNotIn("-lncheck", cmd)

    def test_spec_is_named_relative_to_the_model_directory(self):
        self.assertEqual(self.command(False)[-1], model_check.SPEC)

    def test_final_liveness_adds_lncheck_final(self):
        cmd = self.command(True)
        i = cmd.index("-lncheck")
        self.assertEqual(cmd[i + 1], "final")


class RunTlc(unittest.TestCase):
    def run_probe(self, fake_run, logs):
        with mock.patch.dict(
            os.environ, {"MODEL_LOG_DIR": logs}
        ), mock.patch.object(
            model_check, "tlc_jar", return_value=pathlib.Path("tla2tools.jar")
        ), mock.patch.object(model_check.subprocess, "run", fake_run):
            return model_check.run_tlc(
                "SPECIFICATION Spec\n",
                name="probe-inv",
                workers=1,
                heap_mb=512,
                final_liveness=False,
            )

    def test_work_directory_is_removed(self):
        seen = {}

        def fake_run(cmd, **kwargs):
            tmp = next(a for a in cmd if a.startswith("-Djava.io.tmpdir="))
            seen["tmp"] = pathlib.Path(tmp.split("=", 1)[1])
            seen["existed"] = seen["tmp"].is_dir()
            return mock.Mock(returncode=0)

        with tempfile.TemporaryDirectory() as logs:
            verdict, log = self.run_probe(fake_run, logs)
            self.assertEqual(log, pathlib.Path(logs) / "probe-inv.txt")
        self.assertTrue(seen["existed"])
        self.assertFalse(seen["tmp"].exists())
        self.assertFalse(seen["tmp"].parent.exists())
        self.assertEqual(verdict.kind, "unknown")

    def test_refused_jar_leaves_no_log_directory(self):
        with tempfile.TemporaryDirectory() as root:
            logs = pathlib.Path(root) / "logs"
            with mock.patch.dict(
                os.environ, {"MODEL_LOG_DIR": str(logs)}
            ), mock.patch.object(
                model_check, "tlc_jar", side_effect=RuntimeError("refused")
            ):
                with self.assertRaises(RuntimeError):
                    model_check.run_tlc(
                        "SPECIFICATION Spec\n",
                        name="x",
                        workers=1,
                        heap_mb=512,
                        final_liveness=False,
                    )
            self.assertFalse(logs.exists())

    def test_download_has_a_timeout_and_names_the_url(self):
        with tempfile.TemporaryDirectory() as root, mock.patch.dict(
            os.environ, {"HOME": root, "TLA2TOOLS_URL": "http://x.invalid/j"}
        ):
            os.environ.pop("TLA2TOOLS", None)
            with mock.patch.object(
                model_check.urllib.request,
                "urlopen",
                side_effect=OSError("no route"),
            ) as opened:
                with self.assertRaises(RuntimeError) as cm:
                    model_check.tlc_jar()
            self.assertIn("http://x.invalid/j", str(cm.exception))
            self.assertIn("timeout", opened.call_args.kwargs)


class JarIsPinned(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = pathlib.Path(self.tmp.name)
        self.foreign = self.root / "foreign.jar"
        self.foreign.write_bytes(b"not the jar")
        self.foreign_sum = hashlib.sha256(b"not the jar").hexdigest()

    def env(self, **extra):
        env = {"HOME": str(self.root / "home")}
        env.update(extra)
        patcher = mock.patch.dict(os.environ, env)
        patcher.start()
        self.addCleanup(patcher.stop)
        os.environ.pop("TLA2TOOLS", None)
        os.environ.pop("TLA2TOOLS_URL", None)
        for key, value in extra.items():
            os.environ[key] = value

    def assertRefused(self, error):
        text = str(error)
        self.assertIn(self.foreign_sum, text)
        self.assertIn(model_check.JAR_SHA256, text)

    def test_jar_with_another_sum_is_refused(self):
        self.env(TLA2TOOLS=str(self.foreign))
        with self.assertRaises(RuntimeError) as cm:
            model_check.tlc_jar()
        self.assertRefused(cm.exception)
        self.assertIn(str(self.foreign), str(cm.exception))

    def test_cached_jar_with_another_sum_is_refused(self):
        self.env()
        cache = model_check.cache_dir()
        cache.mkdir(parents=True)
        cached = cache / f"tla2tools-{model_check.JAR_SHA256}.jar"
        cached.write_bytes(b"not the jar")
        with self.assertRaises(RuntimeError) as cm:
            model_check.tlc_jar()
        self.assertRefused(cm.exception)
        self.assertTrue(cached.exists(), "the runner must not delete it")

    def test_download_keeps_nothing_on_a_wrong_sum(self):
        self.env(TLA2TOOLS_URL=self.foreign.as_uri())
        with self.assertRaises(RuntimeError) as cm:
            model_check.tlc_jar()
        self.assertRefused(cm.exception)
        cache = model_check.cache_dir()
        self.assertEqual(
            list(cache.iterdir()) if cache.exists() else [], []
        )

    def test_missing_jar_is_refused(self):
        self.env(TLA2TOOLS=str(self.root / "absent.jar"))
        with self.assertRaises(RuntimeError):
            model_check.tlc_jar()


BASE = """CONSTANTS
  JOBS = {j1, j2}
  SETUP = "pool"
  ACCS = {a1}
  ATIMES = {"none", "debounce", "throttle", "late"}
  APOLS = {"join", "replace", "adjacent"}
  ACNS = {TRUE, FALSE}
  MUT = "none"
SPECIFICATION Spec
PROPERTIES
  CloseEnds NoStarve
VIEW View
"""


def mutation(**kw):
    fields = dict(
        name="m", kind="inv", base="small", setup="pool", accs="all",
        expected="NoIdleStall", steps=7, tier="push",
    )
    fields.update(kw)
    return model_check.Mutation(**fields)


class MutationTable(unittest.TestCase):
    def load(self, text):
        with tempfile.TemporaryDirectory() as root:
            path = pathlib.Path(root) / "t.txt"
            path.write_text(text)
            return model_check.load_mutations(path)

    def test_table_rejects_a_bad_line(self):
        good = "a inv small pool all NoIdleStall 7 push\n"
        bad = {
            "short": "a inv small pool all NoIdleStall 7\n",
            "kind": "a oops small pool all NoIdleStall 7 push\n",
            "accs": "a inv small pool weird NoIdleStall 7 push\n",
            "tier": "a inv small pool all NoIdleStall 7 never\n",
            "steps": "a inv small pool all NoIdleStall x push\n",
            "dup": good + "a inv small pool all KeyAlone 3 push\n",
        }
        for label, text in bad.items():
            with self.subTest(label):
                with self.assertRaises(ValueError) as cm:
                    self.load("# c\n\n" + text)
                self.assertRegex(str(cm.exception), r"line \d+")
        self.assertEqual(len(self.load("# c\n\n" + good)), 1)

    def test_same_name_with_another_kind_is_not_a_duplicate(self):
        rows = self.load(
            "a inv small pool all NoIdleStall 7 push\n"
            "a live livep pool debounce/join CloseEnds - full\n"
        )
        self.assertEqual([m.kind for m in rows], ["inv", "live"])
        self.assertIsNone(rows[1].steps)

    def test_the_table_in_the_tree_is_sound(self):
        rows = model_check.load_mutations(
            model_check.MODEL_DIR / "mutations.txt"
        )
        self.assertEqual(len(rows), 33)
        for m in rows:
            text = (model_check.MODEL_DIR / f"{m.base}.cfg").read_text()
            model_check.check_config(model_check.mutation_config(text, m))

    def test_each_missing_line_is_refused(self):
        live = mutation(kind="live", expected="NoStarve", steps=None)
        cases = [
            ("MUT", mutation()),
            ("SETUP", mutation()),
            ("ACCS", mutation(accs="none")),
            ("ATIMES", mutation(accs="debounce/join")),
            ("APOLS", mutation(accs="debounce/join")),
            ("ACNS", mutation(accs="debounce/join/cn")),
            ("PROPERTIES", live),
        ]
        for key, m in cases:
            with self.subTest(key):
                lines = [
                    ln for ln in BASE.splitlines(keepends=True)
                    if not re.match(rf"\s*{key}\b", ln)
                ]
                self.assertLess(len(lines), len(BASE.splitlines()))
                with self.assertRaises(ValueError) as cm:
                    model_check.mutation_config("".join(lines), m)
                self.assertIn(key, str(cm.exception))
                model_check.mutation_config(BASE, m)

    def test_live_mutation_keeps_one_property(self):
        m = mutation(kind="live", base="livep", expected="NoStarve",
                     steps=None)
        base = (model_check.MODEL_DIR / "livep.cfg").read_text()
        self.assertIn("CloseEnds NoStarve", base)
        text = model_check.mutation_config(base, m)
        self.assertEqual(
            re.findall(r"^PROPERTIES\n((?:[ \t].*\n)+)", text, re.M),
            ["  NoStarve\n"],
        )
        self.assertNotIn("CloseEnds", text)
        self.assertNotIn("SYMMETRY", text)
        self.assertIn('MUT = "m"', text)
        model_check.check_config(text)

    def test_live_mutation_runs_without_final_liveness(self):
        m = mutation(kind="live", base="livep", expected="NoStarve",
                     steps=None)
        seen = {}

        def fake_run_tlc(text, **kwargs):
            seen.update(kwargs)
            return model_check.Verdict("temporal", None, 7), pathlib.Path("x")

        with mock.patch.object(model_check, "run_tlc", fake_run_tlc):
            model_check.run_mutation(m, heap_mb=512)
        self.assertFalse(seen["final_liveness"])
        self.assertEqual(seen["name"], "m-live")
        self.assertEqual(seen["workers"], 1)
        with mock.patch.object(
            model_check, "tlc_jar", return_value=pathlib.Path("t.jar")
        ):
            cmd = model_check.tlc_command(
                pathlib.Path("x.cfg"), workers=1, heap_mb=512,
                final_liveness=seen["final_liveness"],
                metadir=pathlib.Path("m"), tmpdir=pathlib.Path("t"),
            )
        self.assertNotIn("-lncheck", cmd)

    def test_accs(self):
        none = model_check.mutation_config(BASE, mutation(accs="none"))
        self.assertIn("ACCS = {}\n", none)
        cn = model_check.mutation_config(
            BASE, mutation(accs="throttle/join/cn")
        )
        self.assertIn('ATIMES = {"throttle"}\n', cn)
        self.assertIn('APOLS = {"join"}\n', cn)
        self.assertIn("ACNS = {TRUE}\n", cn)
        rep = model_check.mutation_config(
            BASE, mutation(accs="debounce/replace")
        )
        self.assertIn('ATIMES = {"debounce"}\n', rep)
        self.assertIn('APOLS = {"replace"}\n', rep)
        self.assertIn("ACNS = {TRUE, FALSE}\n", rep)
        self.assertIn("ACCS = {a1}\n", rep)

    def test_setup_and_mut_are_replaced(self):
        text = model_check.mutation_config(
            BASE, mutation(name="laneTwo", setup="lane")
        )
        self.assertIn('SETUP = "lane"\n', text)
        self.assertIn('MUT = "laneTwo"\n', text)


class Verdicts(unittest.TestCase):
    def test_caught_needs_name_kind_and_length(self):
        inv = mutation()
        invariant = model_check.Verdict
        self.assertTrue(
            model_check.caught(inv, invariant("invariant", "NoIdleStall", 7))
        )
        for wrong in (
            invariant("invariant", "NoIdleStall", 8),
            invariant("invariant", "KeyAlone", 7),
            invariant("ok"),
            invariant("unknown"),
        ):
            self.assertFalse(model_check.caught(inv, wrong))
        live = mutation(kind="live", expected="NoStarve", steps=None)
        self.assertTrue(
            model_check.caught(live, invariant("temporal", None, 9))
        )
        self.assertFalse(
            model_check.caught(live, invariant("invariant", "NoStarve", 9))
        )


class Shards(unittest.TestCase):
    def test_shards_cover_the_table_once(self):
        items = list(range(33))
        for n in range(1, 41):
            parts = [model_check.shard(items, k, n) for k in range(1, n + 1)]
            joined = [x for part in parts for x in part]
            self.assertEqual(sorted(joined), items, n)
            self.assertEqual(len(joined), len(set(joined)), n)
        self.assertEqual(model_check.shard(items, 2, 3)[:2], [1, 4])


class Fixtures(unittest.TestCase):
    def test_fixtures_hold_no_absolute_paths(self):
        names = sorted(FIXTURES.glob("*.txt"))
        self.assertTrue(names)
        for path in names:
            text = path.read_text()
            for bad in ("/Users/", "/private/", "/home/", "/tmp/"):
                self.assertNotIn(bad, text, f"{path.name}: {bad}")


if __name__ == "__main__":
    unittest.main()
