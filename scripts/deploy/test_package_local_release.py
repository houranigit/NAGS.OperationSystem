"""Exercise Mac packaging with a disposable stage, no build tools or credentials."""

import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from package_local_release import package


COMMIT = "b" * 40
LABEL = "2.0.19.1-bbbbbbbb"


class LocalPackage(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        versions = {"api": "2.0.18.1", "portal": "2.0.19.1", "mobile": "2.0.19.1", "androidVersionCode": 30}
        (self.root / "release.json").write_text(json.dumps({
            "commitSha": COMMIT, "migrationFingerprint": "0" * 64, "versions": versions}))
        for component, app in (("api", "Api"), ("portal", "Blazor")):
            (self.root / component).mkdir()
            for suffix in (".dll", ".deps.json", ".runtimeconfig.json"):
                (self.root / component / f"OperationsSystem.{app}{suffix}").write_bytes(b"sample")
        (self.root / "portal/wwwroot").mkdir()
        (self.root / "portal/wwwroot/OperationsSystem.Blazor.modules.json").write_text("[]")
        mobile = self.root / "android"
        mobile.mkdir()
        files = {}
        for ext in ("apk", "aab"):
            name = f"Operations-Release-v2.0.19.1.{ext}"
            data = ext.encode()
            (mobile / name).write_bytes(data)
            files[name] = {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}
        (mobile / "verification.json").write_text(json.dumps({
            "applicationId": "com.nags.operations", "versionName": "2.0.19.1", "versionCode": 30,
            "sourceCommit": "a" * 40, "apkSignatureVerified": True, "aabSignatureVerified": True,
            "aabSignerMatchesApk": True, "files": files}))

    def test_repeated_version_keeps_component_names_and_verifies_each_archive(self):
        artifact = {"name": f"iis-{COMMIT}-1", "digest": "sha256:" + "0" * 64, "artifactId": 1}
        package(self.root, COMMIT, 77, LABEL, artifact)
        manifest = json.loads((self.root / "release-manifest.json").read_text())
        self.assertEqual(manifest["web"], dict(artifact, ciRun=77, commit=COMMIT))
        self.assertEqual(manifest["mobile"]["sourceIdenticalTo"], COMMIT)
        for name, entry in (("API-v2.0.18.1", "OperationsSystem.Api.dll"),
                            ("Portal-v2.0.19.1", "wwwroot/OperationsSystem.Blazor.modules.json"),
                            ("Android-v2.0.19.1", "Operations-Release-v2.0.19.1.apk")):
            path = self.root / f"OperationsSystem-{name}.zip"
            self.assertEqual(manifest["packages"][path.name]["sha256"], hashlib.sha256(path.read_bytes()).hexdigest())
            with ZipFile(path) as archive:
                self.assertIn(entry, archive.namelist())
        bundle = self.root / f"OperationsSystem-v{LABEL}.zip"
        with ZipFile(bundle) as archive:
            sums = archive.read(f"{bundle.stem}/SHA256SUMS").decode().splitlines()
            self.assertEqual(len(archive.namelist()), len(sums) + 1)
            for line in sums:
                digest, name = line.split("  ")
                self.assertEqual(digest, hashlib.sha256(archive.read(f"{bundle.stem}/{name}")).hexdigest())
        for path in (self.root / "SHA256SUMS", bundle.with_suffix(".zip.sha256")):
            for line in path.read_text().splitlines():
                digest, name = line.split("  ")
                self.assertEqual(digest, hashlib.sha256((self.root / name).read_bytes()).hexdigest())
        with self.assertRaises(ValueError):
            package(self.root, COMMIT, 78, LABEL)

    def test_unsafe_stage_rejected_before_archiving(self):
        for name in ("stale.txt", "android/extra.txt", "api/APPSETTINGS.Local.json",
                     "portal/wwwroot/web.config.gz", "api/old.bak", "portal/Uploads", "api/link"):
            with self.subTest(name=name):
                path = self.root / name
                if name == "api/link":
                    path.symlink_to(self.root / "release.json")
                else:
                    path.touch()
                with self.assertRaises(ValueError):
                    package(self.root, COMMIT, 77, LABEL)
                path.unlink()
        self.assertFalse(list(self.root.glob("*.zip")))

    def test_wrong_commit_or_replaced_mobile_file_rejected(self):
        with self.assertRaises(ValueError):
            package(self.root, "f" * 40, 77, "2.0.19.1")
        (self.root / "android/Operations-Release-v2.0.19.1.aab").write_bytes(b"bad")
        with self.assertRaises(ValueError):
            package(self.root, COMMIT, 77, LABEL)
        self.assertFalse(list(self.root.glob("*.zip")))
