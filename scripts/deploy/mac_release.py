"""Assemble private release folders for successful local pushes to main on macOS."""

import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import build_opener, HTTPRedirectHandler, Request
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))  # The installed Git hook runs in isolated Python mode.
from package_local_release import package, sha256, verify_android
from release_versions import GRADLE, PROPS, parse_version, versions

API = "https://api.github.com/repos/houranigit/NAGS.OperationSystem/actions"
REPO, WORKFLOW = 1273684766, 301175866
MAIN = "refs/remotes/origin/main"
MOBILE = "src/Host/OperationsSystem.Mobile"
SHA = re.compile("[0-9a-f]{40}")
RELEASES = Path("releases")
STATE = Path(".git/nags-release")
PENDING = STATE / "pending"


class ReleaseError(Exception):
    """Only fixed diagnostics are safe to log. URLs may carry signed credentials."""


def git(*args):
    return subprocess.check_output(["/usr/bin/git", *args], stderr=subprocess.DEVNULL).decode().strip()


def log(commit, text):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), commit[:12], text, flush=True)


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def github(path):
    # Use the same macOS Keychain entry as Git. Never store it or forward it to blob storage.
    result = subprocess.run(["/usr/bin/git", "credential-osxkeychain", "get"],
                            input=b"protocol=https\nhost=github.com\n\n", capture_output=True, timeout=30)
    password = next((s[9:] for s in result.stdout.splitlines() if s.startswith(b"password=")), None)
    if not password:
        raise ReleaseError("GitHub sign-in unavailable in macOS Keychain")
    request = Request(API + path, headers={"Accept": "application/vnd.github+json"})
    request.add_unredirected_header("Authorization", "Bearer " + password.decode())
    return build_opener(NoRedirect).open(request, timeout=35)


def metadata(path):
    with github(path) as response:
        return json.load(response)


def find_run(commit):
    runs = metadata(f"/workflows/{WORKFLOW}/runs?event=push&branch=main&head_sha={commit}&per_page=1")
    if not runs["workflow_runs"]:
        return None
    run = runs["workflow_runs"][0]
    if (run["repository"]["id"] != REPO or run["head_repository"]["id"] != REPO
            or run["workflow_id"] != WORKFLOW or run["path"] != ".github/workflows/ci.yml"
            or run["event"] != "push" or run["head_branch"] != "main" or run["head_sha"] != commit):
        raise ReleaseError("CI run does not match the pushed commit")
    return run


def find_package(run):
    run_id, commit = int(run["id"]), run["head_sha"]
    if run["status"] != "completed" or run["conclusion"] != "success":
        raise ReleaseError("CI has not succeeded")
    name = f"iis-{commit}-{int(run['run_attempt'])}"
    files = metadata(f"/runs/{run_id}/artifacts?name={name}")["artifacts"]
    if len(files) != 1 or files[0]["name"] != name or files[0]["expired"]:
        raise ReleaseError("Exact IIS artifact missing or expired")
    file = files[0]
    origin = file["workflow_run"]
    if (origin["id"] != run_id or origin["repository_id"] != REPO or origin["head_repository_id"] != REPO
            or origin["head_branch"] != "main" or origin["head_sha"] != commit
            or not re.fullmatch("sha256:[a-f0-9]{64}", file["digest"])
            or not 0 < file["size_in_bytes"] < 512 * 1024**2):
        raise ReleaseError("Invalid IIS artifact metadata")
    return file


def download(file, archive):
    try:
        with github(f"/artifacts/{int(file['id'])}/zip"):
            raise ReleaseError("Unexpected GitHub artifact response")
    except HTTPError as error:
        if error.code != 302:
            raise
        url = error.headers["Location"]
    location = urlsplit(url)
    if (location.scheme != "https" or not location.hostname
            or not location.hostname.endswith((".blob.core.windows.net", ".actions.githubusercontent.com"))):
        raise ReleaseError("Unexpected GitHub download host")
    with build_opener(NoRedirect).open(url, timeout=90) as response, archive.open("xb") as output:
        while chunk := response.read(1024**2):
            output.write(chunk)
            if output.tell() > file["size_in_bytes"]:
                raise ReleaseError("IIS download exceeds expected size")
    if archive.stat().st_size != file["size_in_bytes"] or "sha256:" + sha256(archive) != file["digest"]:
        raise ReleaseError("IIS download failed integrity check")


def unpack(archive, stage):
    with ZipFile(archive) as z:
        if sum(entry.file_size for entry in z.infolist()) > 2 * 1024**3:
            raise ReleaseError("Oversized IIS archive")
        for entry in z.infolist():
            name = entry.filename
            if (not (name.startswith(("api/", "portal/")) or name == "release.json")
                    or any(p in ("", ".", "..") for p in name.rstrip("/").split("/"))
                    or "\\" in name or ":" in name or stat.S_ISLNK(entry.external_attr >> 16)):
                raise ReleaseError("Unsafe path in IIS archive")
            if not entry.is_dir():
                dest = stage / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                with z.open(entry) as source, dest.open("xb") as target:
                    shutil.copyfileobj(source, target)


def android(commit, values, output):
    # Reuse only our own checked build with identical tracked files and Firebase client.
    tree = git("rev-parse", f"{commit}:{MOBILE}")
    client = Path(MOBILE) / "app/google-services.json"
    if client.is_symlink() or not client.is_file():
        raise ReleaseError("Local Firebase client configuration unavailable")
    key = tree + "-" + sha256(client)
    cache = STATE / "android-cache"
    report = cache / "verification.json"
    stamp = STATE / "android-cache.id"
    if stamp.exists() and report.is_file() and stamp.read_text() == key + sha256(report):
        try:
            verify_android(cache, values)
        except ValueError:
            log(commit, "Cached Android files changed. Rebuilding")
        else:
            shutil.copytree(cache, output, symlinks=True)
            return
    log(commit, "Building signed APK and AAB locally")
    subprocess.run(["/bin/bash", HERE / "android/Build-LocalAndroid.sh", commit, output,
                    values["mobile"], str(values["androidVersionCode"])],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1800)
    if verify_android(output, values) != commit or key != tree + "-" + sha256(client):
        raise ReleaseError("Android source or client configuration changed")
    if cache.exists():
        shutil.rmtree(cache)
    shutil.copytree(output, cache)
    stamp.write_text(key + sha256(report))


def label_for(base, commit, root):
    if not os.path.lexists(root / ("v" + base)):
        return base
    return base + "-" + commit[:12]


def assemble(run, root):
    commit = run["head_sha"]
    values = versions(git("show", f"{commit}:{PROPS}"), git("show", f"{commit}:{GRADLE}"))
    base = max((values[k] for k in ("api", "portal", "mobile")), key=parse_version)
    if root.is_symlink():
        raise ReleaseError("Release root may not be a symlink")
    root.mkdir(exist_ok=True)
    for suffix in ("", "-" + commit[:12]):
        directory = root / ("v" + base + suffix)
        manifest = directory / "release-manifest.json"
        if (not directory.is_symlink() and manifest.is_file() and not manifest.is_symlink()
                and json.loads(manifest.read_text()).get("web", {}).get("commit") == commit
                and (directory / "SHA256SUMS").is_file()):
            log(commit, f"Already packaged in {directory.name}")
            return directory
    if shutil.disk_usage(root).free < 3 * 1024**3:
        raise ReleaseError("Less than 3 GiB free on the Mac")
    file = find_package(run)
    label = label_for(base, commit, root)
    destination = root / ("v" + label)
    if os.path.lexists(destination):
        raise ReleaseError("Existing release preserved. Check the folder name")
    log(commit, "Downloading and checking the IIS package")
    with tempfile.TemporaryDirectory(prefix=".nags-", dir=root) as tmp:
        archive, stage = Path(tmp) / "iis.zip", Path(tmp) / "release"
        download(file, archive)
        unpack(archive, stage)
        release = json.loads((stage / "release.json").read_text())
        if release["commitSha"] != commit or release["versions"] != values:
            raise ReleaseError("IIS commit or versions do not match local sources")
        android(commit, values, stage / "android")
        package(stage, commit, run["id"], label, artifact={
            "name": file["name"], "digest": file["digest"], "artifactId": file["id"]})
        if os.path.lexists(destination):
            raise ReleaseError("New destination appeared during packaging")
        stage.rename(destination)
    log(commit, f"Ready in {destination.name}")
    return destination


def process(ticket):
    commit = ticket.name
    with ticket.open() as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        log(commit, "Waiting for main CI")
        for attempt in range(90):
            try:
                run = find_run(commit)
                if run and run["status"] == "completed":
                    if run["conclusion"] != "success":
                        log(commit, "CI did not succeed. Skipping release")
                    else:
                        with (STATE / "packaging.lock").open("a") as guard:
                            fcntl.flock(guard, fcntl.LOCK_EX)
                            assemble(run, RELEASES)
                    ticket.unlink()
                    return
            except (URLError, TimeoutError, ConnectionError) as error:
                if attempt % 10 == 0:
                    log(commit, f"Network or GitHub error ({getattr(error, 'code', 'offline')}). Retrying")
            time.sleep(90)
        log(commit, "Still pending. Will resume on the next push or manual retry")


def local_push(commit):
    return (SHA.fullmatch(commit) and
            git("reflog", "show", "-1", "--format=%H %gs", MAIN) == commit + " update by push")


def enqueue(commit, retry=False):
    PENDING.mkdir(exist_ok=True)
    if local_push(commit):
        (PENDING / commit).touch()
    elif not retry:
        return
    # A later push also resumes any worker interrupted by logout or shutdown.
    with (STATE / "release.log").open("a") as output:
        for ticket in PENDING.iterdir():
            if not SHA.fullmatch(ticket.name) or ticket.is_symlink():
                continue
            subprocess.Popen(["/usr/bin/python3", "-I", "-B", __file__, "work", ticket.name],
                             start_new_session=True, stdin=subprocess.DEVNULL, close_fds=True,
                             stdout=output, stderr=subprocess.STDOUT,
                             env={"HOME": str(Path.home()), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                                  "LANG": "en_US.UTF-8", "GIT_TERMINAL_PROMPT": "0"})


def main():
    os.umask(0o077)
    command = sys.argv[1]
    if command == "push":
        enqueue(sys.argv[2])
    elif command == "work" and SHA.fullmatch(sys.argv[2]):
        process(PENDING / sys.argv[2])
    elif command == "retry":
        enqueue(git("rev-parse", MAIN), retry=True)
    elif command == "verify":
        commit = git("rev-parse", MAIN)
        if not local_push(commit):
            raise ReleaseError("Expected a local push as the latest remote update")
        run = find_run(commit)
        if not run or run["conclusion"] != "success":
            raise ReleaseError("The latest main push is not green")
        STATE.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory() as tmp, (STATE / "packaging.lock").open("a") as guard:
            fcntl.flock(guard, fcntl.LOCK_EX)
            folder = assemble(run, Path(tmp))
            for path in [folder / "SHA256SUMS", *folder.glob("*.zip.sha256")]:
                for line in path.read_text().splitlines():
                    digest, name = line.split("  ", 1)
                    if sha256(folder / name) != digest:
                        raise ReleaseError("Checksum verification failed")
            log(commit, "Verified temporary release and checksums")
    else:
        raise ReleaseError("Expected push, work, retry or verify")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        detail = str(exc) if isinstance(exc, ReleaseError) else type(exc).__name__
        log(sys.argv[2] if len(sys.argv) > 2 else "mac-release", "Release stopped. " + detail)
        sys.exit(1)
