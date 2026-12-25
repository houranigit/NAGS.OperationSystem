"""Package one private, freshly staged Mac release without publishing it."""

import argparse
import hashlib
import json
import os
import re
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

from release_versions import parse_version


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def file_info(path):
    return {"bytes": path.stat().st_size, "sha256": sha256(path)}


def verify_android(folder, versions):
    """Check even cached Android files before including them in a new release."""
    mobile = versions["mobile"]
    parse_version(mobile)
    names = {f"Operations-Release-v{mobile}.{ext}" for ext in ("apk", "aab")}
    if (folder.is_symlink() or {p.name for p in folder.iterdir()} != names | {"verification.json"}
            or any(p.is_symlink() or not p.is_file() or not p.stat().st_size for p in folder.iterdir())):
        raise ValueError("Expected only the signed APK, AAB and Android verification report")
    report = json.loads((folder / "verification.json").read_text(encoding="utf-8"))
    if (report.get("applicationId") != "com.nags.operations" or report.get("versionName") != mobile
            or report.get("versionCode") != versions["androidVersionCode"]
            or not re.fullmatch("[0-9a-f]{40}", report.get("sourceCommit", ""))
            or not all(report.get(key) is True for key in (
                "apkSignatureVerified", "aabSignatureVerified", "aabSignerMatchesApk"))
            or report.get("files") != {name: file_info(folder / name) for name in names}):
        raise ValueError("Android verification report does not match this release")
    return report["sourceCommit"]


def validate_stage(stage, commit):
    if stage.is_symlink() or {p.name for p in stage.iterdir()} != {"api", "portal", "android", "release.json"}:
        raise ValueError("Expected a fresh release stage")
    for path in stage.rglob("*"):
        name = path.name.lower().removesuffix(".gz").removesuffix(".br")
        if (path.is_symlink() or not (path.is_file() or path.is_dir())
                or re.search(r"[\\:\x00-\x1f]", name) or name.startswith((".", "appsettings"))
                or name in {"app_data", "web.config", "app_offline.htm", "uploads", "logs",
                            "firebase-admin.json", "google-services.json", "secrets.json", "credentials.json"}
                or name.endswith((".pfx", ".pem", ".key", ".p12", ".jks", ".keystore", ".properties",
                                  ".bak", ".sql", ".mdf", ".ldf", ".db", ".sqlite", ".log", ".zip"))):
            raise ValueError("Unsafe file, server settings or data in release stage")
    release = json.loads((stage / "release.json").read_text(encoding="utf-8"))
    if (release.get("commitSha") != commit or not re.fullmatch("[0-9a-f]{40}", commit)
            or not re.fullmatch("[0-9a-f]{64}", release.get("migrationFingerprint", ""))):
        raise ValueError("Web release provenance does not match the selected commit")
    versions = release["versions"]
    for folder, app in (("api", "OperationsSystem.Api"), ("portal", "OperationsSystem.Blazor")):
        parse_version(versions[folder])
        for suffix in (".dll", ".deps.json", ".runtimeconfig.json"):
            path = stage / folder / (app + suffix)
            if not path.is_file() or not path.stat().st_size:
                raise ValueError("Incomplete IIS release")
    modules = stage / "portal/wwwroot/OperationsSystem.Blazor.modules.json"
    if not isinstance(json.loads(modules.read_text(encoding="utf-8-sig")), list):
        raise ValueError("Invalid Blazor initializer manifest")
    return versions, verify_android(stage / "android", versions)


def checksums(files):
    return "".join(f"{sha256(path)}  {name}\n" for name, path in sorted(files.items()))


def instructions(label, versions, archives):
    mobile = versions["mobile"]
    code = versions["androidVersionCode"]
    return f"""# NAGS Operations • {label}

| Component | Version | Manual package |
| --- | --- | --- |
| Android | {mobile} (code {code}) | [Android ZIP]({archives['android'].name}) |
| Portal | {versions['portal']} | [Portal ZIP]({archives['portal'].name}) |
| API | {versions['api']} | [API ZIP]({archives['api'].name}) |

## Android

For Google Play installations, use the same Play listing and testing account. The APK and AAB in the Android ZIP are local builds. Check Play Console before publishing and promote an existing bundle if code {code} has already been uploaded.

Share the APK only with approved users updating a direct installation signed by the same key. Save open forms and choose Update. If installation fails, stop. Do not uninstall, clear storage or sign out. Sign back in with the same account if the session expired. Check Sync Hub, work orders and attachments before wider rollout.

## IIS

Keep the server archives private. Coordinate with scheduled deployment and verify the database migration baseline before replacing the API and Portal together. Back up both sites. Keep the existing web.config, appsettings files, keys, uploads, App_Data, logs and .well-known. Check sign-in and sync after deployment.

## Verification

See [release details](release-manifest.json) and [Android checks](android/verification.json). Run `shasum -a 256 -c SHA256SUMS` in this folder. Packaging alone does not confirm deployment to IIS or publication to Google Play.
"""


def package(stage, commit, run_id, label, artifact=None):
    """The caller verifies CI and source equality when reusing an earlier Android build."""
    stage = Path(stage)
    versions, source = validate_stage(stage, commit)
    version, separator, suffix = label.partition("-")
    parse_version(version)
    if (separator and (len(suffix) < 7 or not commit.startswith(suffix))) or int(run_id) < 1:
        raise ValueError("Invalid release label or CI run")
    web = {"commit": commit, "ciRun": int(run_id)}
    if artifact:
        web.update({key: artifact[key] for key in ("name", "digest", "artifactId")})
    mobile = {"sourceCommit": source, "localBuild": True}
    if source != commit:
        mobile["sourceIdenticalTo"] = commit

    archives = {}
    for folder, title in (("api", "API"), ("android", "Android"), ("portal", "Portal")):
        component = versions["mobile" if folder == "android" else folder]
        archives[folder] = stage / f"OperationsSystem-{title}-v{component}.zip"
        root = stage / folder
        with ZipFile(archives[folder], "x", ZIP_DEFLATED) as archive:
            for path in sorted(root.rglob("*")):
                if path.is_file():
                    archive.write(path, path.relative_to(root))
    manifest = {"versions": versions, "web": web, "mobile": mobile,
                "packages": {path.name: file_info(path) for path in archives.values()}}
    (stage / "release-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    (stage / "README.md").write_text(instructions(label, versions, archives), encoding="utf-8")
    files = {p.relative_to(stage).as_posix(): p for p in stage.rglob("*") if p.is_file()}
    (stage / "SHA256SUMS").write_text(checksums(files), encoding="utf-8")

    # The combined archive only carries the component ZIPs and metadata. Its checksums
    # must verify independently of the extracted application trees on this Mac.
    bundle = stage / f"OperationsSystem-v{label}.zip"
    included = {name: p for name, p in files.items() if "/" not in name or name == "android/verification.json"}
    with ZipFile(bundle, "x") as archive:
        for name, path in sorted(included.items()):
            archive.write(path, f"{bundle.stem}/{name}")
        archive.writestr(f"{bundle.stem}/SHA256SUMS", checksums(included))
    bundle.with_suffix(".zip.sha256").write_text(checksums({bundle.name: bundle}), encoding="utf-8")


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--run-id", required=True, type=int)
    parser.add_argument("--label", required=True)
    package(**vars(parser.parse_args()))
