"""Local-only tests with a disposable upstream and installed clone."""
import contextlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

helper = Path(__file__).resolve().parents[1] / "bin/tide-update"


def git(repo, *args):
    return subprocess.check_output(["git", "-c", "user.email=test@example.invalid",
        "-c", "user.name=Test", "-c", "commit.gpgsign=false", *args], cwd=repo,
        text=True, stderr=subprocess.PIPE).strip()


class TestUpdate(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.remote = self.base / "public"
        self.repo = self.base / "Tide"
        self.remote.mkdir()
        git(self.remote, "init", "-b", "main")
        self.commit(self.remote, ".gitignore", "personal.json\n")
        git(self.base, "clone", str(self.remote), str(self.repo))
        self.main = runpy.run_path(str(helper))["main"]
        self.main.__globals__.update(ROOT=self.repo, STATE=self.base / "runtime",
                                     UPSTREAM=str(self.remote), ORIGINS={str(self.remote)})
        self.head = git(self.repo, "rev-parse", "HEAD")

    def commit(self, repo, name, data):
        (repo / name).write_text(data)
        git(repo, "add", "-f", name)
        git(repo, "commit", "-m", "Test release")

    def invoke(self, *args):
        output = io.StringIO()
        with patch.object(sys, "argv", [str(helper), *args]), contextlib.redirect_stdout(output):
            self.main()
        data = json.loads(output.getvalue())
        if args:
            self.assertEqual(data, json.loads((self.base / "runtime/tide.json").read_text()))
        return data

    def ready(self):
        self.commit(self.remote, "shell.qml", "new")
        result = self.invoke()
        self.assertEqual(result["state"], "available")
        self.assertEqual(git(self.repo, "rev-parse", "HEAD"), self.head)
        return ("--install", self.head, result["target"])

    def test_fast_forward(self):
        self.assertEqual(self.invoke()["state"], "current")
        (self.repo / "personal.json").write_text("keep")
        args = self.ready()
        self.assertEqual(self.invoke(*args)["state"], "installed")
        self.assertEqual(git(self.repo, "rev-parse", "HEAD"), args[2])
        self.assertEqual((self.repo / "personal.json").read_text(), "keep")
        self.assertEqual(self.invoke()["state"], "current")

    def test_ignored_collision(self):
        self.commit(self.remote, "personal.json", "collision")
        (self.repo / "personal.json").write_text("keep")
        self.assertEqual(self.invoke("--install", self.head,
            git(self.remote, "rev-parse", "HEAD"))["state"], "error")
        self.assertEqual((self.repo / "personal.json").read_text(), "keep")
        self.assertEqual(git(self.repo, "rev-parse", "HEAD"), self.head)

    def test_stale(self):
        args = self.ready()
        self.commit(self.remote, "shell.qml", "newer")
        self.assertEqual(self.invoke(*args)["state"], "error")
        self.assertEqual(git(self.repo, "rev-parse", "HEAD"), self.head)

    def test_local_changes(self):
        args = self.ready()
        (self.repo / ".gitignore").write_text("my changes")
        self.assertEqual(self.invoke(*args)["state"], "manual")
        self.assertEqual((self.repo / ".gitignore").read_text(), "my changes")
        self.commit(self.repo, ".gitignore", "local commit")
        self.assertEqual(self.invoke(*args)["state"], "manual")

    def test_untracked_collision(self):
        args = self.ready()
        (self.repo / "shell.qml").write_text("personal")
        self.assertEqual(self.invoke(*args)["state"], "error")
        self.assertEqual((self.repo / "shell.qml").read_text(), "personal")
        self.assertEqual(git(self.repo, "rev-parse", "HEAD"), self.head)

    def test_unreachable(self):
        self.remote.rename(self.base / "offline")
        self.assertEqual(self.invoke()["state"], "error")
        self.assertEqual(git(self.repo, "rev-parse", "HEAD"), self.head)

    def test_branch_and_origin(self):
        git(self.repo, "switch", "-c", "custom")
        self.assertEqual(self.invoke()["state"], "manual")
        git(self.repo, "switch", "main")
        git(self.repo, "remote", "set-url", "origin", "other")
        self.assertEqual(self.invoke()["state"], "manual")


if __name__ == "__main__":
    unittest.main()
