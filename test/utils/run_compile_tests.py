"""Run Mojo compile fixtures and lifetime probes."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile


TEST_DIRECTORY = Path(__file__).resolve().parents[1]
PROJECT_DIRECTORY = TEST_DIRECTORY.parent
SOURCE_DIRECTORY = PROJECT_DIRECTORY / "src"
COMPILE_DIRECTORY = TEST_DIRECTORY / "compile"
CACHE_SAMPLE_DIRECTORY = COMPILE_DIRECTORY / "resource" / "cache_sample"
LIFETIME_DIRECTORY = COMPILE_DIRECTORY / "lifetimes"
ABORT_MARKER = "# EXPECT-ABORT:"


def run_fixtures(runner: str, fixtures: list[Path], build_args: list[str]) -> int:
    """Run a group of fixtures that share compiler arguments."""
    command = [runner]
    for arg in build_args:
        command.extend(("--mojo-build-arg", arg))
    return subprocess.run([*command, *map(str, fixtures)]).returncode


def run_lifetime_fixtures(fixtures: list[Path], build_args: list[str]) -> int:
    """Run lifetime probes and check their exit status and abort messages."""
    failed = False
    with tempfile.TemporaryDirectory(prefix="larecs-lifetimes-") as directory:
        for index, fixture in enumerate(fixtures):
            try:
                with fixture.open(encoding="utf-8") as source:
                    marker = source.readline().strip()
                diagnostic = marker.removeprefix(ABORT_MARKER).strip()
                expects_abort = marker.startswith(ABORT_MARKER)
                if expects_abort and not diagnostic:
                    raise ValueError(f"{ABORT_MARKER} requires a diagnostic")

                binary = Path(directory) / f"probe_{index}"
                build = subprocess.run(
                    ["mojo", "build", "-DASSERT=none", *build_args,
                     str(fixture), "-o", str(binary)],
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
                if expects_abort:
                    passed = result.returncode != 0 and diagnostic in result.stdout
                    expected = f"expected abort containing {diagnostic!r}"
                else:
                    passed = result.returncode == 0
                    expected = "expected successful execution"
                if not passed:
                    raise ValueError(f"{expected} (exit {result.returncode})\n{result.stdout}")
            except (OSError, ValueError, subprocess.TimeoutExpired) as error:
                print(f"FAIL {fixture}: {error}", file=sys.stderr, flush=True)
                failed = True
            else:
                print(f"PASS {fixture} (assertions disabled)", flush=True)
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
    lifetime_fixtures = []
    for fixture in fixtures:
        resolved = fixture.resolve()
        if resolved.is_relative_to(LIFETIME_DIRECTORY):
            lifetime_fixtures.append(fixture)
        elif resolved.is_relative_to(CACHE_SAMPLE_DIRECTORY):
            device_fixtures.append(fixture)
        else:
            host_fixtures.append(fixture)
    build_args = ["-I", str(SOURCE_DIRECTORY), "-I", str(TEST_DIRECTORY)]
    failed = False
    try:
        runner = os.environ.get("MOGO_TESTER_BIN")
        if (host_fixtures or device_fixtures) and not runner:
            subprocess.run(
                ["pixi", "install", "--locked", "-e", "test-runner"],
                cwd=PROJECT_DIRECTORY,
                check=True,
            )
            runner = str(PROJECT_DIRECTORY / ".pixi/envs/test-runner/bin/mogo-tester")
        if host_fixtures:
            failed = run_fixtures(runner, host_fixtures, build_args) != 0
        if device_fixtures:
            # DeviceContext needs an explicit target on hosts without a GPU.
            accelerator = "apple-m1" if sys.platform == "darwin" else "sm_80"
            device_args = [*build_args, "--target-accelerator", accelerator]
            failed |= run_fixtures(runner, device_fixtures, device_args) != 0
        if lifetime_fixtures:
            failed |= run_lifetime_fixtures(lifetime_fixtures, build_args) != 0
    except (OSError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
