"""Trigger, CI and staging boundaries for the Mac release worker."""

from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

import mac_release as mac


SHA = "a" * 40
RUN = {"id": 123, "head_sha": SHA, "workflow_id": mac.WORKFLOW,
       "path": ".github/workflows/ci.yml", "head_branch": "main", "event": "push",
       "repository": {"id": mac.REPO}, "head_repository": {"id": mac.REPO},
       "run_attempt": 1, "status": "completed", "conclusion": "success"}


class MacReleaseTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def test_fetch_cannot_queue_signing_and_interrupted_push_can_resume(self):
        with patch.object(mac, "STATE", self.root), patch.object(mac, "PENDING", self.root / "pending"), \
                patch.object(mac, "git") as git, patch.object(mac.subprocess, "Popen") as start:
            git.return_value = SHA + " fetch origin: fast-forward"
            mac.enqueue(SHA)
            self.assertFalse(start.called)
            git.return_value = SHA + " update by push"
            mac.enqueue(SHA)
            self.assertEqual(start.call_args.args[0][-2:], ["work", SHA])
            start.reset_mock()
            git.return_value = "b" * 40 + " fetch origin: fast-forward"
            mac.enqueue("b" * 40, retry=True)
            self.assertEqual(start.call_args.args[0][-2:], ["work", SHA])

    def test_reject_unrelated_successful_run(self):
        for overrides in [{"event": "pull_request"}, {"head_branch": "develop"}, {"head_sha": "b" * 40},
                          {"workflow_id": 3}, {"head_repository": {"id": 4}}]:
            with self.subTest(overrides=overrides), patch.object(mac, "metadata", return_value={
                    "workflow_runs": [dict(RUN, **overrides)]}):
                with self.assertRaises(mac.ReleaseError):
                    mac.find_run(SHA)

    def test_failed_ci_stops_before_download(self):
        ticket = self.root / SHA
        ticket.touch()
        with patch.object(mac, "find_run", return_value=dict(RUN, conclusion="failure")), \
                patch.object(mac, "assemble") as assemble, patch.object(mac, "log"):
            mac.process(ticket)
            self.assertFalse(ticket.exists())
            assemble.assert_not_called()

    def test_archive_traversal_and_unexpected_components_blocked(self):
        for name in ("api/../../outside", "android/unverified.apk", "portal/../release.json"):
            with self.subTest(name=name):
                with ZipFile(self.root / "archive.zip", "w") as z:
                    z.writestr(name, "content")
                with self.assertRaises(mac.ReleaseError):
                    mac.unpack(self.root / "archive.zip", self.root / "stage")
                self.assertFalse((self.root / "outside").exists())

    def test_repeated_version_preserves_the_existing_folder(self):
        self.assertEqual(mac.label_for("2.0.19.1", SHA, self.root), "2.0.19.1")
        (self.root / "v2.0.19.1").mkdir()
        self.assertEqual(mac.label_for("2.0.19.1", SHA, self.root), "2.0.19.1-" + SHA[:12])
