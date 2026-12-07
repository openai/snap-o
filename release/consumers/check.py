#!/usr/bin/env python3
"""Build independent apps against the same locally staged Android libraries."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

APPS = Path(__file__).resolve().parent
ROOT = APPS.parents[1]
WRAPPER = ROOT / "gradlew"
REFERENCE = APPS / "reference.json"
GROUP = "com.openai.snapo:"


def run(*args):
    print(" ".join(map(str, args)), flush=True)
    subprocess.run(args, cwd=ROOT, check=True)


def snapshot(command, directory):
    run(*command, "snapshot", f"-PsnapshotDirectory={directory}")
    result = {}
    for path in directory.glob("*.txt"):
        for line in path.read_text().splitlines():
            classpath, module, version = line.split()
            # Compare Snap-O coordinates across releases, including live and no-op modules.
            result[path.stem, classpath, module] = "present" if module.startswith(GROUP) else version
    return result


def changes(before, after):
    return {
        " ".join(key): f"{before.get(key, 'absent')} -> {after.get(key, 'absent')}"
        for key in sorted(before.keys() | after.keys())
        if before.get(key) != after.get(key)
    }


def report(stack, host, candidate, delta, release):
    classpaths = {(app, scope) for app, scope, _ in candidate}
    lines = [
        f"## {stack.capitalize()} apps",
        "",
        f"Compared {len(classpaths)} classpaths with Snap-O {release}. Found {len(delta)} differences.",
    ]
    if delta:
        lines.extend(["", "```", json.dumps(delta, indent=2), "```"])
    effects = sorted({
        (key[2], host[key], candidate[key])
        for key in host.keys() & candidate.keys()
        if host[key] != candidate[key]
    })
    if effects:
        lines.extend(["", "| Dependency | App alone | With Snap-O |", "| --- | --- | --- |"])
        lines.extend(f"| {module} | {old} | {new} |" for module, old, new in effects)
    else:
        lines.extend(["", "Adding Snap-O preserved all versions the apps already used."])
    summary = "\n".join(lines) + "\n\n"
    print(summary, flush=True)
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a") as output:
            output.write(summary)


def check(repository, baseline_gradle):
    run(WRAPPER, "publishAllPublicationsToAuthoringRepository", "-Psnapo.localAuthoring=true",
        f"-Psnapo.authoringRepository={repository}")
    artifacts = list(repository.rglob("*.aar"))
    version, = {aar.parent.name for aar in artifacts}
    libraries = {GROUP + aar.parents[1].name for aar in artifacts}
    expected = json.loads(REFERENCE.read_text())
    release = expected["release"]
    actual = {"release": release}
    builds = []
    for stack, gradle in [("baseline", baseline_gradle), ("current", WRAPPER)]:
        command = [gradle, "-p", APPS, f"-Pstack={stack}"]
        staged = [*command, f"-PsnapoVersion={version}", f"-PsnapoRepository={repository}"]
        path = repository.parent
        host = snapshot(command, path)
        published = snapshot([*command, f"-PsnapoVersion={release}"], path)
        candidate = snapshot(staged, path)
        missing = libraries - {module for _, _, module in candidate}
        if missing:
            raise SystemExit(f"Consumer apps are missing staged libraries {sorted(missing)}")
        actual[stack] = changes(published, candidate)
        report(stack, host, candidate, actual[stack], release)
        builds.append(staged)

    if actual != expected:
        path = APPS / "build" / REFERENCE.name
        path.parent.mkdir(exist_ok=True)
        path.write_text(json.dumps(actual, indent=2) + "\n")
        raise SystemExit(f"App dependencies differ from {REFERENCE}. Review the changes in {path}.")

    for staged in builds:
        run(*staged, "assembleDebug", "assembleRelease", "testDebugUnitTest", "testReleaseUnitTest")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline-gradle", default="gradle", help="Path to Gradle 9.1.0")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        check(Path(temp) / "maven", args.baseline_gradle)
