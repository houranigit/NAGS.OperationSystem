"""Report component versions or bump one release in its native build file."""

import argparse
import json
import os
import re
import subprocess
from pathlib import Path

from android.version import version_code


ROOT = Path(__file__).resolve().parents[2]
PROPS = "Directory.Build.props"
GRADLE = "src/Host/OperationsSystem.Mobile/app/build.gradle.kts"
PARTS = ("major", "minor", "patch", "build")
SCOPES = {
    "api": ("src/Modules/", "src/BuildingBlocks/", "src/Host/OperationsSystem.Api/"),
    "portal": ("src/Host/OperationsSystem.Blazor/",),
    "mobile": ("src/Host/OperationsSystem.Mobile/",),
}


def parse_version(value, legacy=False):
    fields = value.split(".")
    if len(fields) == 3 and legacy:
        fields.append("0")
    if len(fields) != 4 or not all(re.fullmatch(r"0|[1-9][0-9]{0,4}", x) for x in fields):
        raise ValueError("Expected a numeric major.minor.patch.build version")
    numbers = tuple(map(int, fields))
    if max(numbers) > 65534 or (not legacy and not numbers[3]):
        raise ValueError("Version fields must fit .NET assembly versions and builds start at 1")
    return numbers


def field(source, key):
    if key == "versionName":
        pattern = r'^[ \t]*versionName[ \t]*=[ \t]*"([^"]*)"'
    elif key == "versionCode":
        pattern = r"^[ \t]*versionCode\s*=\s*([0-9]+)"
    else:
        pattern = rf"^[ \t]*<{key}>([^<]+)</{key}>"
    matches = list(re.finditer(pattern + r"[ \t]*\r?$", source, re.MULTILINE))
    if len(matches) != 1:
        raise ValueError(f"Expected one literal {key}")
    return matches[0]


def replace_field(source, key, new_value):
    start, end = field(source, key).span(1)
    return source[:start] + str(new_value) + source[end:]


def versions(props, gradle, legacy=False):
    shared = legacy and "<ApiVersion>" not in props and "<PortalVersion>" not in props
    values = {
        "api": field(props, "Version" if shared else "ApiVersion").group(1),
        "portal": field(props, "Version" if shared else "PortalVersion").group(1),
        "mobile": field(gradle, "versionName").group(1),
    }
    for value in values.values():
        parse_version(value, legacy)
    code = version_code(gradle)
    if code > 2100000000:
        raise ValueError("Android versionCode exceeds the Google Play limit")
    return {**values, "androidVersionCode": code}


def bump(props, gradle, component, part):
    current = versions(props, gradle)
    index = PARTS.index(part)
    numbers = list(parse_version(current[component]))
    numbers[index] += 1
    numbers[index + 1:] = [0, 0, 0, 1][index + 1:]
    value = ".".join(map(str, numbers))
    if component == "mobile":
        gradle = replace_field(gradle, "versionName", value)
        gradle = replace_field(gradle, "versionCode", current["androidVersionCode"] + 1)
    else:
        props = replace_field(props, component.title() + "Version", value)
    versions(props, gradle)  # Validate limits before writing either file.
    return props, gradle


def change(previous, current):
    if not previous:
        return "Baseline"
    old = parse_version(previous, legacy=True)
    new = parse_version(current)
    if new < old:
        raise ValueError("A component version decreased")
    return next((name.title() for name, a, b in zip(PARTS, old, new) if a != b), "Unchanged")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode("utf-8", errors="replace")


def report(current, before):
    previous = {}
    files = []
    if before and before != "0" * 40:
        if not re.fullmatch("[a-f0-9]{40}", before):
            raise ValueError("Expected a full previous commit SHA")
        previous = versions(git("show", f"{before}:{PROPS}"), git("show", f"{before}:{GRADLE}"), legacy=True)
        files = git("diff", "--no-renames", "--name-only", "-z", before, "HEAD", "--", "src").split("\0")
        if current["androidVersionCode"] < previous["androidVersionCode"]:
            raise ValueError("Android versionCode decreased")

    lines = [
        "## Component versions", "",
        "| Component | Previous | Current | Version change | Source paths changed |",
        "| --- | --- | --- | --- | --- |",
    ]
    for component, roots in SCOPES.items():
        label = "API" if component == "api" else component.title()
        old, new = previous.get(component), current[component]
        touched = "Yes" if any(f.startswith(roots) for f in files) else "No"
        lines.append(f"| {label} | {old or '—'} | {new} | {change(old, new)} | {touched if previous else '—'} |")
    lines += ["", f"Google Play versionCode is {current['androidVersionCode']}. "
              "These are source versions. Check IIS and Play Console for deployment status.", ""]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("report").add_argument("before_sha", nargs="?")
    update = commands.add_parser("bump")
    update.add_argument("component", choices=SCOPES)
    update.add_argument("part", choices=PARTS)
    args = parser.parse_args()
    props, gradle = [(ROOT / path).read_bytes().decode("utf-8") for path in (PROPS, GRADLE)]
    if args.action == "bump":
        props, gradle = bump(props, gradle, args.component, args.part)
        path, data = (GRADLE, gradle) if args.component == "mobile" else (PROPS, props)
        (ROOT / path).write_bytes(data.encode("utf-8"))
    current = versions(props, gradle)
    if args.action == "report":
        summary = report(current, args.before_sha)
        if os.getenv("GITHUB_STEP_SUMMARY"):
            with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as output:
                output.write(summary)
    print(json.dumps(current))


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        raise SystemExit(str(error)) from error
