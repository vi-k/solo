"""Guards for tool/plugin_probe.py: what a wrong set of diagnostics is.

Run from the repository root:

    python3 -m unittest tool/plugin_probe_test.py
"""

import contextlib
import io
import pathlib
import sys
import unittest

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


def taken(plugins, *got):
    """Whether the probe takes the pairs of [got] from [plugins]."""
    with contextlib.redirect_stdout(io.StringIO()):
        return plugin_probe.compare(plugins, sorted(sum(got, [])), MARKED)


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


if __name__ == '__main__':
    unittest.main()
