"""Tests of hooks/check-all: what it counts as a pass.

Run with hooks/check-all, or:
    python3 -m unittest discover -s tests/hooks -p 'test_*.py'

The script runs in a repository of its own, made in a temporary folder,
with one test file; a real Emacs runs the tests.
"""

import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


@unittest.skipUnless(shutil.which("emacs"), "no emacs on PATH")
class CheckAll(unittest.TestCase):
    def run_with(self, tests):
        """Run check-all on a file holding TESTS; return (status, output)."""
        with tempfile.TemporaryDirectory() as folder:
            os.makedirs(os.path.join(folder, "hooks"))
            os.makedirs(os.path.join(folder, "tests"))
            shutil.copy(os.path.join(ROOT, "hooks", "check-all"),
                        os.path.join(folder, "hooks"))
            with open(os.path.join(folder, "tests", "test-one.el"), "w") as f:
                f.write(";;; -*- lexical-binding: t; -*-\n" + tests)
            subprocess.run(["git", "init", "-q", folder], check=True)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(("GIT_", "MYPKS_"))}
            result = subprocess.run(["bash", "hooks/check-all", "one"], cwd=folder,
                                    env=env, capture_output=True, text=True)
            return result.returncode, result.stdout

    def test_passing_and_skipped(self):
        status, output = self.run_with(
            "(ert-deftest a () (should t))\n(ert-deftest b () (ert-skip \"why\"))")
        self.assertEqual(status, 0, output)
        self.assertIn("ok       test-one", output)

    def test_single_test_passes(self):
        status, output = self.run_with("(ert-deftest a () (should t))")
        self.assertEqual(status, 0, output)

    def test_expected_failure_passes(self):
        status, output = self.run_with(
            "(ert-deftest a () :expected-result :failed (should nil))")
        self.assertEqual(status, 0, output)

    def test_failing(self):
        status, output = self.run_with("(ert-deftest a () (should nil))")
        self.assertEqual(status, 1, output)
        self.assertIn("FAILED", output)

    def test_quit_is_a_failure(self):
        status, output = self.run_with(
            "(ert-deftest a () (should t))\n(ert-deftest b () (signal 'quit nil))")
        self.assertEqual(status, 1, output)
        self.assertIn("a test was quit", output)
        self.assertRegex(output, r"QUIT +2/2 +b ")


if __name__ == "__main__":
    unittest.main()
