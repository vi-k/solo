"""Guards for tool/model_check.py: what the runner must never read as success.

Run from the repository root:

    python3 -m unittest tool/model_check_test.py
"""

import hashlib
import os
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
