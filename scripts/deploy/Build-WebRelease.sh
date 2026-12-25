#!/usr/bin/env bash
# Run from a main checkout. Publish exactly the selected commit, never a developer's local files.
set -euo pipefail

if [[ $# != 1 || -z $1 ]]; then
    echo "Usage: $0 NEW_OUTPUT_DIRECTORY | --fingerprint" >&2
    exit 2
fi
output="$1"
[[ $output = /* ]] || output="$PWD/$output"
cd "$(dirname "$0")/../.."

commit=$(git rev-parse --verify HEAD)
if [[ -n ${GITHUB_SHA:-} && $commit != "$GITHUB_SHA" ]]; then
    echo "The checkout does not match the triggering commit." >&2
    exit 1
fi

# Fingerprint Git's path and blob records. Checkout line endings cannot change the baseline.
fingerprint=$(git ls-tree -r -z "$commit" -- src | python3 -c '
import hashlib, sys
entries = [row for row in sys.stdin.buffer.read().split(b"\0") if b"/Migrations/" in row]
if not entries:
    sys.exit("No database migrations found.")
print(hashlib.sha256(b"\0".join(entries)).hexdigest())')
if [[ $1 = --fingerprint ]]; then
    echo "$fingerprint"
    exit 0
fi

mkdir -p "$(dirname "$output")"
mkdir "$output"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
git diff --quiet "$commit" -- Directory.Build.props src/Host/OperationsSystem.Mobile/app/build.gradle.kts || {
    echo 'Commit version changes before packaging the release.' >&2
    exit 1
}
python3 -B scripts/deploy/release_versions.py report ${PREVIOUS_RELEASE_SHA:+"$PREVIOUS_RELEASE_SHA"} > "$scratch/versions.json"
git archive "$commit" -- global.json Directory.Build.props Directory.Packages.props NuGet.Config \
    src/BuildingBlocks src/Modules src/Host/OperationsSystem.Api src/Host/OperationsSystem.Blazor \
    src/Host/OperationsSystem.Mobile/app/src/main/res/drawable-nodpi/nags_logo.png |
    tar -xf - -C "$scratch"
cd "$scratch"

publish_host() {
    local project=$1 dest=$2
    dotnet publish "$project" --configuration Release --no-self-contained --output "$dest" \
        -p:SourceRevisionId="$commit" -p:UseAppHost=false -p:IisServerManagedSettings=true \
        -p:DebugType=None -p:DebugSymbols=false --nologo --verbosity minimal
    # Treat site configuration, rewrite rules and credentials as server-owned.
    rm -f "$dest"/appsettings*.json "$dest/web.config"
}
publish_host src/Host/OperationsSystem.Api/OperationsSystem.Api.csproj "$output/api"
publish_host src/Host/OperationsSystem.Blazor/OperationsSystem.Blazor/OperationsSystem.Blazor.csproj "$output/portal"

python3 - "$output" "$commit" "$fingerprint" <<'PY'
import json, sys
from pathlib import Path

root = Path(sys.argv[1])
for folder, app in (("api", "OperationsSystem.Api"), ("portal", "OperationsSystem.Blazor")):
    for suffix in (".dll", ".deps.json", ".runtimeconfig.json"):
        if not (root / folder / (app + suffix)).is_file():
            sys.exit(f"Missing {app}{suffix}.")
manifest = root / "portal/wwwroot/OperationsSystem.Blazor.modules.json"
if not isinstance(json.loads(manifest.read_text(encoding="utf-8-sig")), list):
    sys.exit("Invalid Blazor initializer list.")

for path in root.rglob("*"):
    name = path.name.lower()
    if (path.is_symlink() or name in {"app_data", "web.config", "app_offline.htm", "firebase-admin.json"}
            or name.startswith((".env", "appsettings.")) or name.endswith((
                ".pfx", ".pem", ".key", ".p12", ".jks", ".keystore", ".bak", ".sql", ".mdf", ".ldf"))):
        sys.exit("Server data, settings or a link was found in the published output.")
(root / "release.json").write_text(json.dumps({
    "commitSha": sys.argv[2], "migrationFingerprint": sys.argv[3],
    "versions": json.loads(Path("versions.json").read_text(encoding="utf-8"))
}) + "\n", encoding="utf-8")
PY
