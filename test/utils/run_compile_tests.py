"""Run Mojo compile fixtures with Mogo Tester."""

import argparse
import os
from pathlib import Path
import subprocess
import sys


TEST_DIRECTORY = Path(__file__).resolve().parents[1]
PROJECT_DIRECTORY = TEST_DIRECTORY.parent
SOURCE_DIRECTORY = PROJECT_DIRECTORY / "src"
COMPILE_DIRECTORY = TEST_DIRECTORY / "compile"
CACHE_SAMPLE_DIRECTORY = COMPILE_DIRECTORY / "resource" / "cache_sample"


def run_fixtures(runner: str, fixtures: list[Path], build_args: list[str]) -> int:
    """Run a group of fixtures that share compiler arguments."""
    command = [runner]
    for arg in build_args:
        command.extend(("--mojo-build-arg", arg))
    return subprocess.run([*command, *map(str, fixtures)]).returncode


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
        runner = os.environ.get("MOGO_TESTER_BIN")
        if not runner:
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
    except (OSError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
