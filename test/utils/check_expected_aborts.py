"""Build lifetime probes and verify deliberate process aborts."""

import argparse
from pathlib import Path
import subprocess
import sys
import tempfile


TEST_DIRECTORY = Path(__file__).resolve().parents[1]
ABORT_MARKER = "# EXPECT-ABORT:"


def check_abort(fixture: Path, binary: Path) -> None:
    """Require the probe to build, fail during execution, and print its diagnostic."""
    with fixture.open(encoding="utf-8") as source:
        header = source.readline().strip()
    diagnostic = header.removeprefix(ABORT_MARKER).strip()
    if not header.startswith(ABORT_MARKER) or not diagnostic:
        raise ValueError(f"{ABORT_MARKER} requires a diagnostic")

    build = subprocess.run(
        [
            "mojo", "build", "-DASSERT=none",
            "-I", str(TEST_DIRECTORY.parent / "src"), "-I", str(TEST_DIRECTORY),
            str(fixture), "-o", str(binary),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=90,
    )
    if build.returncode:
        raise ValueError(f"build failed\n{build.stdout}")

    result = subprocess.run(
        [str(binary)],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        timeout=30,
    )
    if result.returncode == 0 or diagnostic not in result.stdout:
        raise ValueError(
            f"expected abort containing {diagnostic!r} (exit {result.returncode})\n{result.stdout}"
        )


def main() -> int:
    """Report each abort verdict and fail if any expectation is unmet."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("fixtures", type=Path, nargs="+")
    fixtures = parser.parse_args().fixtures

    failed = False
    with tempfile.TemporaryDirectory(prefix="larecs-abort-probes-") as directory:
        for index, fixture in enumerate(fixtures):
            try:
                check_abort(fixture, Path(directory) / f"probe_{index}")
            except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                print(f"FAIL {fixture}: {error}", file=sys.stderr, flush=True)
                failed = True
            else:
                print(f"PASS {fixture} (assertions disabled)", flush=True)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
