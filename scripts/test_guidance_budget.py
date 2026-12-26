"""The guidance budget gate (scripts/check_guidance_budget.py): its self-test proves each check catches its
defect on a temporary copy, then the real tree must pass.

    python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import importlib.util
import io
import unittest
from contextlib import redirect_stdout
from pathlib import Path

spec = importlib.util.spec_from_file_location("check_guidance_budget", Path(__file__).resolve().parent / "check_guidance_budget.py")
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class GuidanceBudgetTests(unittest.TestCase):
    def test_self_test_catches_every_defect(self):
        with redirect_stdout(io.StringIO()) as out:
            self.assertEqual(gate.self_test(), 0, out.getvalue())

    def test_tree_is_within_budget(self):
        self.assertEqual(gate.CUMULATIVE_CAP, 140_000)
        self.assertIn("AGENTS.md", gate.CEILINGS)
        self.assertEqual(gate.check(gate.ROOT, gate.tracked_files(), gate.CEILINGS), [])


if __name__ == "__main__":
    unittest.main()
