"""Offline checks for the Play deployment boundary."""

import hashlib
import unittest
from unittest.mock import patch

from publish import EDITS, publish
from version import version_code


BUNDLE = b"test fixture"
EDIT = EDITS + "/42"


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        output = patch("sys.stdout")
        output.start()
        self.addCleanup(output.stop)
        mock = patch("publish.request")
        self.request = mock.start()
        self.addCleanup(mock.stop)
        self.replies = {
            ("POST", EDITS): {"id": "42"},
            ("GET", EDIT + "/tracks"): {"tracks": [
                {"track": "internal"},
                {"track": "production", "releases": [{"versionCodes": ["28"], "status": "completed"}]},
            ]},
            ("GET", EDIT + "/bundles"): {"bundles": [{"versionCode": 28}]},
            ("POST", "/upload" + EDIT + "/bundles?uploadType=media"): {
                "versionCode": 29, "sha256": hashlib.sha256(BUNDLE).hexdigest()
            },
            ("PUT", EDIT + "/tracks/internal"): {
                "track": "internal", "releases": [{"versionCodes": ["29"], "status": "completed"}]
            },
            ("POST", EDIT + ":commit"): {},
            ("DELETE", EDIT): {},
        }
        self.request.side_effect = lambda method, path, data=None: self.replies[method, path]

    def test_commit_changes_only_internal(self):
        publish(BUNDLE, 29)
        self.request.assert_any_call("PUT", EDIT + "/tracks/internal", {
            "track": "internal", "releases": [{"versionCodes": ["29"], "status": "completed"}],
        })
        self.request.assert_called_with("POST", EDIT + ":commit")

    def test_already_released_code_does_not_upload_or_change_tracks(self):
        publish(BUNDLE, 28)
        self.assertEqual([c.args[0] for c in self.request.call_args_list], ["POST", "GET", "GET", "DELETE"])

    def test_manual_check_discards_the_edit_even_for_an_unused_code(self):
        publish(BUNDLE, 29, check_only=True)
        self.assertEqual([c.args[:2] for c in self.request.call_args_list], [
            ("POST", EDITS), ("GET", EDIT + "/tracks"), ("GET", EDIT + "/bundles"), ("DELETE", EDIT)
        ])

    def test_never_replaces_a_draft(self):
        self.replies["GET", EDIT + "/tracks"]["tracks"][0]["releases"] = [{"status": "draft"}]
        with self.assertRaisesRegex(RuntimeError, "unfinished"):
            publish(BUNDLE, 29)
        self.request.assert_called_with("DELETE", EDIT)

    def test_unassigned_uploaded_version_is_not_reused(self):
        self.replies["GET", EDIT + "/bundles"]["bundles"].append({"versionCode": 29})
        with self.assertRaisesRegex(RuntimeError, "already been uploaded"):
            publish(BUNDLE, 29)
        self.request.assert_called_with("DELETE", EDIT)

    def test_abort_on_unexpected_bundle(self):
        with self.assertRaisesRegex(RuntimeError, "digest"):
            publish(b"different bundle", 29)
        self.request.assert_called_with("DELETE", EDIT)

    def test_no_fallback_when_internal_is_missing(self):
        self.replies["GET", EDIT + "/tracks"]["tracks"].pop(0)
        with self.assertRaisesRegex(RuntimeError, "internal testing"):
            publish(BUNDLE, 29)
        self.request.assert_called_with("DELETE", EDIT)

    def test_version_code_must_be_unambiguous(self):
        self.assertEqual(29, version_code("    versionCode = 29\r\n"))
        with self.assertRaises(ValueError):
            version_code("versionCode = 29\nversionCode = 30")
