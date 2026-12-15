"""Guards for tool/plugin_probe.py: what a wrong set of diagnostics is.

Run from the repository root:

    python3 -m unittest tool/plugin_probe_test.py
"""

import contextlib
import io
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import plugin_probe  # noqa: E402

CORE_ONLY = ('async_job_lints',)
SOLO_ONLY = ('solo_lints',)
PAIRS = (CORE_ONLY + SOLO_ONLY, SOLO_ONLY + CORE_ONLY)

MARKED = [
    (1, 'ctx_in_cleanup', None, None),
    (2, 'ctx_in_cleanup', 'by', 'solo_lints'),
    (3, 'catch_without_check', 'by', 'async_job_lints'),
    (4, 'await_own_queue', None, None),
]
ANYWHERE = [('ctx_in_cleanup', 1)]
OF_CORE = [('catch_without_check', 3), ('bare_await', 4)]
OF_SOLO = [('ctx_in_cleanup', 2)]
OWN_QUEUE = [('await_own_queue', 4)]


def left(plugins, ways, *got):
    """The ways of [ways] left after [plugins] reported the pairs of [got]."""
    with contextlib.redirect_stdout(io.StringIO()):
        return plugin_probe.compare(
            plugins, sorted(sum(got, [])), MARKED, ways)


def taken(plugins, *got):
    """Whether the probe takes the pairs of [got] from [plugins]."""
    return bool(left(plugins, list(plugin_probe.WAYS), *got))


class OnePlugin(unittest.TestCase):
    def test_what_it_reports(self):
        self.assertTrue(taken(CORE_ONLY, ANYWHERE, OF_CORE))
        self.assertTrue(taken(SOLO_ONLY, ANYWHERE, OF_SOLO, OWN_QUEUE))

    def test_a_line_of_the_other(self):
        self.assertFalse(taken(CORE_ONLY, ANYWHERE, OF_CORE, OF_SOLO))
        self.assertFalse(
            taken(SOLO_ONLY, ANYWHERE, OF_SOLO, OWN_QUEUE, OF_CORE))


class TwoPlugins(unittest.TestCase):
    def test_the_rules_of_both(self):
        for pair in PAIRS:
            self.assertTrue(
                taken(pair, ANYWHERE, OF_CORE, OF_SOLO, OWN_QUEUE))

    def test_the_rules_of_the_last(self):
        first, second = PAIRS
        self.assertTrue(taken(first, ANYWHERE, OF_SOLO, OWN_QUEUE))
        self.assertTrue(taken(second, ANYWHERE, OF_CORE, OWN_QUEUE))

    def test_the_rules_of_the_first(self):
        first, second = PAIRS
        self.assertFalse(taken(first, ANYWHERE, OF_CORE, OWN_QUEUE))
        self.assertFalse(taken(second, ANYWHERE, OF_SOLO, OWN_QUEUE))

    def run_both(self, first, second):
        """Whether the probe takes [first] and then [second] of the pairs."""
        ways = list(plugin_probe.WAYS)
        for pair, got in zip(PAIRS, (first, second)):
            ways = left(pair, ways, *got)
        return bool(ways)

    def test_one_way_in_both_orders(self):
        both = (ANYWHERE, OF_CORE, OF_SOLO, OWN_QUEUE)
        last_solo = (ANYWHERE, OF_SOLO, OWN_QUEUE)
        last_core = (ANYWHERE, OF_CORE, OWN_QUEUE)
        self.assertTrue(self.run_both(both, both))
        self.assertTrue(self.run_both(last_solo, last_core))
        # Each order alone is a way of some server, together of none.
        self.assertFalse(self.run_both(both, last_core))
        self.assertFalse(self.run_both(last_solo, both))

    def test_one_plugin_tells_no_way(self):
        ways = list(plugin_probe.WAYS)
        self.assertEqual(left(CORE_ONLY, ways, ANYWHERE, OF_CORE), ways)
        self.assertEqual(
            left(SOLO_ONLY, ways, ANYWHERE, OF_SOLO, OWN_QUEUE), ways)

    def test_a_line_gone(self):
        for pair in PAIRS:
            self.assertFalse(taken(pair, ANYWHERE, OWN_QUEUE))
            for one in OF_CORE:
                self.assertFalse(
                    taken(pair, ANYWHERE, OF_SOLO, OWN_QUEUE, [one]))

    def test_a_line_twice(self):
        whole = ANYWHERE + OF_CORE + OF_SOLO + OWN_QUEUE
        for pair in PAIRS:
            for one in whole:
                self.assertFalse(taken(pair, whole, [one]))


class TheWholeRun(unittest.TestCase):
    def exit_code(self, *reports):
        """The code of a run whose sets report [reports], in their order."""
        outputs = [(sorted(sum(report, [])), []) for report in reports]
        with tempfile.TemporaryDirectory() as user, \
                mock.patch.object(plugin_probe, 'marks', lambda: MARKED), \
                mock.patch.object(plugin_probe, 'lay_out', lambda root: (
                    root, pathlib.Path(user))), \
                mock.patch.object(plugin_probe, 'analyze',
                                  side_effect=outputs), \
                mock.patch.object(sys, 'argv', ['plugin_probe.py']), \
                contextlib.redirect_stdout(io.StringIO()), \
                self.assertRaises(SystemExit) as done:
            plugin_probe.main()
        return done.exception.code

    def test_a_line_gone_in_one_order(self):
        core = (ANYWHERE, OF_CORE)
        solo = (ANYWHERE, OF_SOLO, OWN_QUEUE)
        both = (ANYWHERE, OF_CORE, OF_SOLO, OWN_QUEUE)
        self.assertEqual(self.exit_code(core, solo, both, both), 0)
        # Without the line of solo_lints the last set looks like a server
        # that runs the plugin named last.
        gone = (ANYWHERE, OF_CORE, OWN_QUEUE)
        self.assertEqual(self.exit_code(core, solo, both, gone), 1)
        self.assertEqual(self.exit_code(core, solo, solo, gone), 0)


if __name__ == '__main__':
    unittest.main()
