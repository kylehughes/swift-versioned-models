#!/usr/bin/env python3
"""Verify positive and negative compile-time guarantees in Swift 5 and Swift 6 modes."""

from __future__ import annotations

import pathlib
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
FIXTURES_DIR = REPO_ROOT / "Tests" / "CompileFailures"

CASES: list[dict[str, object]] = [
    {
        "file": "PositiveValidUsage.swift",
        "expect_success": True,
        "require": [],
        "forbid": [],
    },
    {
        "file": "NegativeNonVersionablePrevious.swift",
        "expect_success": False,
        "require": [
            "'Previous' must be a 'Versionable' model with the same 'Version' type",
        ],
        "forbid": [
            "add stubs for conformance",
        ],
    },
    {
        "file": "NegativeCrossFamilyPrevious.swift",
        "expect_success": False,
        "require": [
            "'Previous' must be a 'Versionable' model with the same 'Version' type",
        ],
        "forbid": [
            "add stubs for conformance",
        ],
    },
    {
        "file": "NegativeNonDecodablePrevious.swift",
        "expect_success": False,
        "require": [
            "'Previous' must conform to 'DecodableVersionable' with the same 'Version' type",
        ],
        "forbid": [
            "add stubs for conformance",
        ],
    },
    {
        "file": "NegativeCrossFamilyMigrationCall.swift",
        "expect_success": False,
        "require": [],
        "forbid": [],
    },
    {
        "file": "NegativeEnvelopeNonDecodable.swift",
        "expect_success": False,
        "require": [],
        "forbid": [],
    },
    {
        "file": "NegativeRedundantCodableVersionable.swift",
        "expect_success": False,
        "require": [
            "redundant conformance",
        ],
        "forbid": [],
    },
]


def main() -> int:
    subprocess.run(
        ["swift", "build", "--target", "VersionedModels"],
        cwd=REPO_ROOT,
        check=True,
    )

    bin_path = subprocess.check_output(
        ["swift", "build", "--show-bin-path"],
        cwd=REPO_ROOT,
        text=True,
    ).strip()

    failures: list[str] = []
    checks = 0

    for swift_version in ("5", "6"):
        for case in CASES:
            checks += 1
            fixture = FIXTURES_DIR / str(case["file"])
            result = subprocess.run(
                [
                    "swiftc",
                    "-typecheck",
                    "-swift-version",
                    swift_version,
                    "-I",
                    bin_path,
                    str(fixture),
                ],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            output = result.stdout + "\n" + result.stderr
            expect_success = bool(case["expect_success"])

            if expect_success and result.returncode != 0:
                failures.append(
                    f"[Swift {swift_version}] {fixture.name} unexpectedly failed:\n{output}"
                )
                continue

            if not expect_success and result.returncode == 0:
                failures.append(
                    f"[Swift {swift_version}] {fixture.name} unexpectedly compiled"
                )
                continue

            for required in case["require"]:
                if str(required) not in output:
                    failures.append(
                        f"[Swift {swift_version}] {fixture.name} missing expected diagnostic {required!r}:\n{output}"
                    )

            for forbidden in case["forbid"]:
                if str(forbidden) in output:
                    failures.append(
                        f"[Swift {swift_version}] {fixture.name} emitted forbidden diagnostic {forbidden!r}:\n{output}"
                    )

    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1

    print(f"Passed {checks} compile-failure checks across Swift 5 and Swift 6.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
