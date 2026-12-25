"""Exercise release numbering without touching the working tree."""

import unittest
from unittest.mock import patch

import release_versions as release


PROPS = "<Project>\r\n  <ApiVersion>2.0.18.1</ApiVersion>\r\n  <PortalVersion>2.1.19.3</PortalVersion>\r\n</Project>"
GRADLE = '  versionCode = 29\r\n  versionName = "2.0.19.1"\r\n'


class ComponentVersions(unittest.TestCase):
    def test_portal_bump_resets_lesser_fields_and_preserves_other_versions_and_formatting(self):
        for part, expected in zip(release.PARTS, ("3.0.0.1", "2.2.0.1", "2.1.20.1", "2.1.19.4")):
            with self.subTest(part=part):
                props, gradle = release.bump(PROPS, GRADLE, "portal", part)
                self.assertEqual(props, PROPS.replace("2.1.19.3", expected))
                self.assertEqual(gradle, GRADLE)

    def test_mobile_alone_advances_play_code(self):
        props, gradle = release.bump(PROPS, GRADLE, "mobile", "build")
        self.assertEqual(props, PROPS)
        self.assertEqual(gradle, '  versionCode = 30\r\n  versionName = "2.0.19.2"\r\n')
        self.assertEqual(release.bump(PROPS, GRADLE, "api", "patch")[1], GRADLE)

    def test_bad_values_and_overflows_are_rejected(self):
        for value in ("02.1.19.3", "2.1.19", "2.1.19.0", "2.1.19.65534"):
            with self.assertRaises(ValueError):
                release.bump(PROPS.replace("2.1.19.3", value), GRADLE, "portal", "build")
        with self.assertRaises(ValueError):
            release.bump(PROPS, GRADLE.replace("29", "2100000000"), "mobile", "patch")
        with self.assertRaises(ValueError):
            release.change("2.0.19.1", "2.0.18.2")

    def test_legacy_release_and_source_scope_are_independent(self):
        previous = ["<Version>2.0.18</Version>", GRADLE.replace("2.0.19.1", "2.0.19"),
                    "src/Modules/Operations/Example.cs\0"]
        with patch("release_versions.git", side_effect=previous):
            summary = release.report(release.versions(PROPS, GRADLE), "b" * 40)
        self.assertIn("| API | 2.0.18 | 2.0.18.1 | Build | Yes |", summary)
        self.assertIn("| Portal | 2.0.18 | 2.1.19.3 | Minor | No |", summary)
        self.assertIn("| Mobile | 2.0.19 | 2.0.19.1 | Build | No |", summary)

    def test_first_push_has_no_comparison(self):
        summary = release.report(release.versions(PROPS, GRADLE), "0" * 40)
        self.assertIn("| API | — | 2.0.18.1 | Baseline | — |", summary)
