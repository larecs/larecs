"""Build standalone Mojo fixtures and verify their declared expectations."""

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


TEST_DIRECTORY = Path(__file__).resolve().parents[1]
SOURCE_DIRECTORY = TEST_DIRECTORY.parent / "src"
COMPILE_DIRECTORY = TEST_DIRECTORY / "compile"
CACHE_SAMPLE_DIRECTORY = COMPILE_DIRECTORY / "resource" / "cache_sample"
PASS = "# COMPILE-PASS"
FAIL = "# COMPILE-FAIL:"
DIAGNOSTIC = re.compile(r"^(?:.+:\d+:\d+: )?(?:error|note): (.+)$", re.MULTILINE)


def check_fixture(fixture: Path, temporary: Path, build_args: list[str]) -> None:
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
            "mojo", "build", "--emit", "llvm", *build_args,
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


def run_fixtures(fixtures: list[Path], build_args: list[str]) -> int:
    """Run a group of fixtures that share compiler arguments."""
    # The published Mogo Tester in the lockfile predates compile-only markers.
    if runner := os.environ.get("MOGO_TESTER_BIN"):
        command = [runner]
        for arg in build_args:
            command.extend(("--mojo-build-arg", arg))
        return subprocess.run([*command, *map(str, fixtures)]).returncode

    failed = False
    for fixture in fixtures:
        try:
            with tempfile.TemporaryDirectory(prefix="larecs-compile-") as directory:
                check_fixture(fixture, Path(directory), build_args)
        except (OSError, ValueError, subprocess.TimeoutExpired) as error:
            print(f"FAIL {fixture}: {error}", file=sys.stderr, flush=True)
            failed = True
        else:
            print(f"PASS {fixture}", flush=True)
    return int(failed)


def main() -> int:
    """Run the requested files or directories and report each verdict."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("fixtures", type=Path, nargs="*")
    args = parser.parse_args()
    fixtures = []
    for path in args.fixtures or [COMPILE_DIRECTORY]:
        fixtures.extend(sorted(path.rglob("*.mojo")) if path.is_dir() else [path])
    if not fixtures:
        parser.error("no .mojo fixtures found")

    host_fixtures = []
    device_fixtures = []
    for fixture in fixtures:
        if fixture.resolve().is_relative_to(CACHE_SAMPLE_DIRECTORY):
            device_fixtures.append(fixture)
        else:
            host_fixtures.append(fixture)
    build_args = ["-I", str(SOURCE_DIRECTORY), "-I", str(TEST_DIRECTORY)]
    failed = False
    try:
        if host_fixtures:
            failed = run_fixtures(host_fixtures, build_args) != 0
        if device_fixtures:
            # DeviceContext needs an explicit target on hosts without a GPU.
            accelerator = "apple-m1" if sys.platform == "darwin" else "sm_80"
            device_args = [*build_args, "--target-accelerator", accelerator]
            failed |= run_fixtures(device_fixtures, device_args) != 0
    except OSError as error:
        parser.error(str(error))
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
