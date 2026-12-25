"""Submit this app's signed bundle to the existing Google Play internal track."""

import hashlib
import http.client
import json
import os
import sys
from pathlib import Path
from urllib.parse import quote


EDITS = "/androidpublisher/v3/applications/com.nags.operations/edits"


def request(method, path, data=None):
    headers = {"Authorization": "Bearer " + os.environ["PLAY_ACCESS_TOKEN"]}
    if isinstance(data, bytes):
        headers["Content-Type"] = "application/octet-stream"
    elif data is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(data).encode()

    connection = http.client.HTTPSConnection("androidpublisher.googleapis.com", timeout=180)
    try:
        connection.request(method, path, data, headers)
        response = connection.getresponse()
        if not 200 <= response.status < 300:
            # Keep Google response bodies and authorization data out of public logs.
            raise RuntimeError(f"Google Play {method} {path} failed with HTTP {response.status}")
        return json.loads(response.read() or b"{}")
    finally:
        connection.close()


def publish(bundle, code, *, check_only=False):
    edit = request("POST", EDITS, {})["id"]
    path = EDITS + "/" + quote(edit, safe="")
    committed = False
    try:
        tracks = request("GET", path + "/tracks").get("tracks", [])
        internal = next((track for track in tracks if track["track"] == "internal"), None)
        if internal is None:
            raise RuntimeError("Set up the internal testing track in Play Console first.")

        active_codes = {
            int(value)
            for track in tracks
            for release in track.get("releases", [])
            for value in release.get("versionCodes", [])
        }
        known_codes = {int(item["versionCode"]) for item in request("GET", path + "/bundles").get("bundles", [])}
        if check_only:
            print("Play Internal Testing track and bundle list accessible. No upload or release requested.")
            return
        if code in active_codes:
            print(f"Google Play already references versionCode {code}. No release changed.")
            return
        if code <= max(active_codes | known_codes, default=0):
            raise RuntimeError("This versionCode is stale or has already been uploaded. Check Play Console.")
        if any(release["status"] != "completed" for release in internal.get("releases", [])):
            raise RuntimeError("Resolve the existing unfinished internal release in Play Console first.")

        uploaded = request("POST", "/upload" + path + "/bundles?uploadType=media", bundle)
        if int(uploaded["versionCode"]) != code or uploaded["sha256"] != hashlib.sha256(bundle).hexdigest():
            raise RuntimeError("Google Play returned an unexpected versionCode or bundle digest.")

        release = {"versionCodes": [str(code)], "status": "completed"}
        updated = request("PUT", path + "/tracks/internal", {"track": "internal", "releases": [release]})
        if updated.get("track") != "internal" or not any(
            item.get("versionCodes") == [str(code)] and item["status"] == "completed"
            for item in updated.get("releases", [])
        ):
            raise RuntimeError("Unexpected internal track response. Refusing to commit.")
        request("POST", path + ":commit")
        committed = True
        print(f"Submitted versionCode {code} to Internal Testing. Verify availability in Play Console.")
    finally:
        if not committed:
            try:
                request("DELETE", path)
            except (OSError, RuntimeError, http.client.HTTPException):
                print("Play edit cleanup could not be confirmed. Check Play Console before retrying.", file=sys.stderr)


if __name__ == "__main__":
    if sys.argv[1:] == ["--check-only"]:
        publish(None, None, check_only=True)
    elif len(sys.argv) == 3:
        publish(Path(sys.argv[1]).read_bytes(), int(sys.argv[2]))
    else:
        sys.exit("Expected --check-only or BUNDLE VERSION_CODE")
