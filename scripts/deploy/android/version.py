"""Select releases by the versionCode in the Android app module."""

import re
import sys
from pathlib import Path


def version_code(source):
    codes = re.findall(r"^\s*versionCode\s*=\s*([1-9][0-9]*)\s*$", source, re.MULTILINE)
    if len(codes) != 1:
        raise ValueError("Expected one literal Android versionCode in app/build.gradle.kts")
    return int(codes[0])


if __name__ == "__main__":
    code = version_code(Path(sys.argv[1]).read_text())
    previous = version_code(Path(sys.argv[2]).read_text()) if len(sys.argv) > 2 else 0
    if code < previous:
        sys.exit("Android versionCode decreased. Check the app version before release.")
    if code == previous:
        print(f"Android versionCode {code} did not change. Skipping Play.", file=sys.stderr)
    else:
        print(f"code={code}")
