# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0

"""Regression tests for failed Git clones in the dependency recipe."""

import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch

import flows.recipes.git_dependencies as recipe


class CloneRegression(unittest.TestCase):
    def exercise(self, slow):
        root = Path.cwd()
        report = MagicMock(quiet=True, failed=False)
        errors = []
        commands = []

        def error(message, **_kwargs):
            errors.append(str(message))
            report.failed = True

        report.error.side_effect = error
        real_run = recipe.run_cmd

        def isolated(cmd, **kwargs):
            # Use the real timeout and exit-code handling, but never start Git.
            op = cmd[1]
            commands.append(op)
            program = "pass"
            if op == "clone":
                if cmd[-2] == "broken":
                    program = (
                        "import time; time.sleep(2)" if slow else "raise SystemExit(7)"
                    )
                    kwargs["timeout"] = 0.25 if slow else 5
                else:
                    Path(cmd[-1]).mkdir()
            return real_run(cmd=[sys.executable, "-c", program], **kwargs)

        config = """bad:
  repo: broken
  destination: bad
  commit: abc123
good:
  repo: working
  destination: good
"""
        with tempfile.TemporaryDirectory() as tmp:
            try:
                os.chdir(tmp)
                path = Path("flows/repo_config/dependencies.yml")
                path.parent.mkdir(parents=True)
                path.write_text(config, encoding="utf-8")
                with patch.object(
                    recipe, "RecipeReport", return_value=report
                ), patch.object(
                    recipe, "_patch_submodules", return_value=True
                ), patch.object(
                    recipe, "run_cmd", side_effect=isolated
                ):
                    recipe.git_dependencies(
                        repo=[], force=False, submodules_only=False, quiet=True
                    )
            finally:
                os.chdir(root)
        successes = [str(c.args[0]) for c in report.success.call_args_list]
        rows = [c.kwargs for c in report.metric.return_value.add_row.call_args_list]
        if slow:
            self.assertTrue(any("timed out" in e.lower() for e in errors), errors)
        self.assertEqual(commands, ["clone", "clone"], "checkout after failed clone")
        self.assertNotIn("Successfully cloned bad", successes)
        self.assertNotIn("Completed installation of bad", successes)
        self.assertIn("Completed installation of good", successes)
        self.assertEqual(
            [(r["dependency"], r["status"]) for r in rows],
            [("bad", "fail"), ("good", "pass")],
        )
        self.assertTrue(report.failed)
        report.end.assert_called_once_with("Completed with errors")

    def test_timeout(self):
        self.exercise(True)

    def test_silent_nonzero_exit(self):
        self.exercise(False)


if __name__ == "__main__":
    unittest.main(verbosity=2)
