#!/usr/bin/env bash
# Build from the approved commit using this Mac's SDK, Firebase client and upload key.
set -euo pipefail
umask 077
if [[ $# != 4 ]]; then
    echo "Usage: $0 COMMIT_SHA NEW_OUTPUT_DIRECTORY VERSION VERSION_CODE" >&2
    exit 2
fi
if [[ -z ${JAVA_HOME:-} ]]; then
    JAVA_HOME=$(/usr/libexec/java_home -v 17)
fi
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"

python3 -I - "$@" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


def run(*args, **kwargs):
    # Keep Gradle configuration, local file paths and signing details out of agent logs.
    return subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          check=True, **kwargs).stdout


commit, destination, version, code = sys.argv[1:]
if not (re.fullmatch('[0-9a-f]{40}', commit) and re.fullmatch(r'[0-9]+(?:\.[0-9]+){3}', version)
        and re.fullmatch('[1-9][0-9]*', code)):
    sys.exit('Invalid Android commit, version or version code.')
output = Path(destination).absolute()
if output.exists() or output.is_symlink():
    sys.exit('Android release destination must be new.')
tools = Path(os.environ['ANDROID_HOME']) / 'build-tools/36.1.0'
mobile = 'src/Host/OperationsSystem.Mobile'
root = Path(run('git', 'rev-parse', '--show-toplevel').decode().strip())
firebase = root / mobile / 'app/google-services.json'
if not firebase.is_file() or firebase.is_symlink():
    sys.exit('The Android Firebase client configuration is missing or linked.')

with tempfile.TemporaryDirectory(prefix='nags-android-') as scratch:
    work = Path(scratch)
    tree = f'{commit}:{mobile}'
    if any(row.startswith(b'120000 ') for row in run('git', 'ls-tree', '-r', tree).splitlines()):
        sys.exit('Linked files are not allowed in the mobile source.')
    archive = work / 'source.tar'
    run('git', '-c', 'core.autocrlf=false', 'archive', '-o', archive, tree)
    run('tar', '-xf', archive, '-C', work)
    shutil.copyfile(firebase, work / 'app/google-services.json')

    report = run('bash', 'gradlew', '--no-daemon', '--console=plain', '--quiet',
                 ':app:signingReport', ':app:assembleRelease', ':app:bundleRelease', cwd=work)
    release = re.search(rb'^Variant: release\s*$(.*?)(?=^Variant:|\Z)', report, re.M | re.S)
    fingerprint = re.search(rb'^SHA-256: ([0-9a-fA-F:]+)', release[1], re.M) if release else None
    if not fingerprint:
        sys.exit('Could not verify the configured Android release signer.')
    apk, = (work / 'app/build/outputs/apk/release').glob('*.apk')
    aab, = (work / 'app/build/outputs/bundle/release').glob('*.aab')
    verified = run(tools / 'apksigner', 'verify', '--print-certs-pem', apk)
    digest = re.search(rb'^Signer #1 certificate SHA-256 digest: ([0-9a-fA-F]+)', verified, re.M)
    if not digest or digest[1].lower() != fingerprint[1].replace(b':', b'').lower():
        sys.exit('APK signer differs from the release key.')

    # The temporary trust store contains just the APK's public certificate.
    pem, = re.findall(rb'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----', verified, re.S)
    trust = ['-keystore', work / 'public.jks', '-storepass', 'changeit']
    run('keytool', '-importcert', '-noprompt', '-alias', 'apk', *trust, input=pem)
    run('jarsigner', '-verify', '-strict', *trust, aab, 'apk')

    # aapt2 reads the bundle's protobuf manifest in a base APK layout.
    base = work / 'base.apk'
    with zipfile.ZipFile(aab) as bundle, zipfile.ZipFile(base, 'w') as package:
        package.writestr('AndroidManifest.xml', bundle.read('base/manifest/AndroidManifest.xml'))
        package.writestr('resources.pb', bundle.read('base/resources.pb'))
    app = 'com.nags.operations'
    expected = f"package: name='{app}' versionCode='{code}' versionName='{version}'"
    for package in (apk, base):
        if not run(tools / 'aapt2', 'dump', 'badging', package).startswith(expected.encode()):
            sys.exit('The Android package or version does not match the requested release.')

    output.mkdir(parents=True)
    files = {}
    for artifact in (apk, aab):
        name = f'Operations-Release-v{version}{artifact.suffix}'
        target = output / name
        shutil.copyfile(artifact, target)
        files[name] = dict(bytes=target.stat().st_size, sha256=hashlib.sha256(target.read_bytes()).hexdigest())
    metadata = dict(applicationId=app, versionCode=int(code), versionName=version, sourceCommit=commit,
                    builtLocally=True, apkSignatureVerified=True, aabSignatureVerified=True,
                    aabSignerMatchesApk=True, apkAndAabManifestsVerified=True, deviceUpgradeTested=False,
                    files=files)
    (output / 'verification.json').write_text(json.dumps(metadata, indent=2) + '\n')
PY
