"""Build standalone Mojo fixtures and verify their declared expectations."""

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


TEST_DIRECTORY = Path(__file__).resolve().parent
SOURCE_DIRECTORY = TEST_DIRECTORY.parent / "src"
PASS = "# COMPILE-PASS"
FAIL = "# COMPILE-FAIL:"
DIAGNOSTIC = re.compile(r"^(?:.+:\d+:\d+: )?(?:error|note): (.+)$", re.MULTILINE)


def check_fixture(fixture: Path, temporary: Path) -> None:
    """Check one fixture or raise an error describing the failed expectation."""
    code = fixture.read_text(encoding="utf-8")
    headers = [
        line.strip()
        for line in code.splitlines()
        if line.strip().startswith((PASS, "# COMPILE-FAIL"))
    ]
    if len(headers) != 1:
        raise ValueError("expected exactly one COMPILE-PASS or COMPILE-FAIL header")

    header = headers[0]
    diagnostic = header.removeprefix(FAIL).strip()
    if header != PASS and (not header.startswith(FAIL) or not diagnostic):
        raise ValueError("use # COMPILE-PASS or # COMPILE-FAIL: <diagnostic text>")

    result = subprocess.run(
        [
            "mojo", "build", "--emit", "llvm", "-I", str(SOURCE_DIRECTORY),
            str(fixture), "-o", str(temporary / "fixture.ll"),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=120,
    )
    if header == PASS:
        if result.returncode == 0:
            return
        expected = "expected compilation to succeed"
    else:
        messages = DIAGNOSTIC.findall(result.stdout)
        if result.returncode == 1 and any(diagnostic in message for message in messages):
            return
        expected = f"expected compilation to fail with {diagnostic!r}"
    raise ValueError(f"{expected} (Mojo exited with {result.returncode})\n{result.stdout}")


def main() -> int:
    """Run all compile fixtures or the requested files and report each verdict."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("fixtures", type=Path, nargs="*")
    args = parser.parse_args()
    fixtures = args.fixtures or sorted((TEST_DIRECTORY / "compile").glob("*.mojo"))
    if not fixtures:
        parser.error("no .mojo fixtures found in test/compile")

    # The published Mogo Tester in the lockfile predates compile-only markers.
    if runner := os.environ.get("MOGO_TESTER_BIN"):
        try:
            return subprocess.call(
                [
                    runner, "--mojo-build-arg", "-I", "--mojo-build-arg",
                    str(SOURCE_DIRECTORY), *map(str, fixtures),
                ],
            )
        except OSError as error:
            parser.error(str(error))

    failed = False
    for fixture in fixtures:
        try:
            with tempfile.TemporaryDirectory(prefix="larecs-compile-") as directory:
                check_fixture(fixture, Path(directory))
        except (OSError, ValueError, subprocess.TimeoutExpired) as error:
            print(f"FAIL {fixture}: {error}", file=sys.stderr, flush=True)
            failed = True
        else:
            print(f"PASS {fixture}", flush=True)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
