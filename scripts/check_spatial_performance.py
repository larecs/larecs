#!/usr/bin/env python3
"""Compatibility entry point for the spatial-only PR performance check."""

from pathlib import Path
import subprocess
import sys

# This module is also loaded by path in the original spatial guard tests.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_performance as performance

BOOTSTRAP = performance.BOOTSTRAP
RATIO_LIMIT = performance.RATIO_LIMIT
ABSOLUTE_LIMIT_NS = performance.ABSOLUTE_LIMIT_NS


def expected_cases():
    """Return the original six-field spatial manifest.

    Returns:
        Integer scenario tuples supported by the current driver.
    """
    return {tuple(map(int, case.split("/"))) for case in performance.SUITES["spatial"].cases}


def parse_report(output):
    """Validate a complete spatial timing report.

    Args:
        output: Captured driver stdout.

    Raises:
        ValueError: If records are invalid or incomplete.

    Returns:
        Nanoseconds per frame indexed by original integer scenario tuples.
    """
    return {tuple(map(int, case.split("/"))): ns
            for case, ns in performance.parse_report(output, performance.SUITES["spatial"]).items()}


def regressions(base, head):
    """Apply the shared paired regression policy to legacy spatial reports.

    Args:
        base: Five baseline reports with tuple scenario keys.
        head: Five corresponding current reports.

    Raises:
        ValueError: If sample counts or manifests differ.

    Returns:
        Integer scenario tuples with sustained slowdowns.
    """
    def convert(reports):
        """Convert legacy keys to the shared report schema.

        Args:
            reports: Tuple-key timing reports.

        Returns:
            String-key timing reports.
        """
        return [{"/".join(map(str, case)): ns for case, ns in report.items()}
                for report in reports]

    evidence = performance.analyze(convert(base), convert(head), performance.SUITES["spatial"].cases)
    return [tuple(map(int, case.split("/"))) for case, data in evidence.items() if data["candidate"]]


def run(binary, timeout=120):
    """Execute one spatial driver batch.

    Args:
        binary: Executable path.
        timeout: Seconds before the batch is stopped.

    Raises:
        subprocess.SubprocessError: If execution fails or times out.

    Returns:
        The completed process with captured stdout.
    """
    return subprocess.run([str(binary)], check=True, text=True, capture_output=True, timeout=timeout)


def toolchain_change(revision):
    """Compare the Mojo pin of a baseline with the current one.

    Args:
        revision: Resolved baseline commit.

    Raises:
        OSError: If the current manifest cannot be read.
        KeyError: If a manifest does not pin Mojo.
        subprocess.CalledProcessError: If the baseline has no manifest.

    Returns:
        The baseline and current pins, or None if they are equal."""
    base = run("git", "show", f"{revision}:pixi.toml", capture_output=True).stdout
    head = (ROOT / "pixi.toml").read_text()
    pins = tuple(tomllib.loads(text)["dependencies"]["mojo"] for text in (base, head))
    return None if pins[0] == pins[1] else pins


def build(source, program, binary):
    """Compile a spatial driver against one version of the library.

    Args:
        source: Directory containing the larecs package.
        program: Driver source file.
        binary: Output executable path.

    Raises:
        subprocess.CalledProcessError: If compilation fails.
        subprocess.TimeoutExpired: If compilation exceeds its deadline."""
    before = time.monotonic()
    run("mojo", "build", "-I", str(source), str(program), "-o", str(binary), timeout=180)
    print(f"Compiled {binary.name} in {time.monotonic() - before:.1f}s", flush=True)


def baseline_driver(revision):
    """Read the driver that a baseline ships for its own API.

    Args:
        revision: Resolved baseline commit.

    Returns:
        The driver source, or None if the baseline has no driver."""
    result = subprocess.run(
        ["git", "show", f"{revision}:{DRIVER}"], cwd=ROOT, text=True, capture_output=True,
    )
    return result.stdout if result.returncode == 0 else None


def build_baseline(revision, source, program, binary):
    """Compile the baseline, tolerating failure only across a Mojo upgrade.

    Both versions normally run the current driver, so they measure the same
    workload. If a breaking API change keeps the baseline from compiling it,
    the baseline runs its own driver instead.

    Args:
        revision: Resolved baseline commit.
        source: Directory containing the baseline's larecs package.
        program: Driver source file for the baseline.
        binary: Output executable path.

    Raises:
        subprocess.CalledProcessError: If neither driver compiles with an unchanged pin.
        subprocess.TimeoutExpired: If compilation exceeds its deadline.

    Returns:
        Whether a baseline executable is available for comparison."""
    try:
        try:
            build(source, program, binary)
        except subprocess.CalledProcessError:
            own_source = baseline_driver(revision)
            if own_source is None:
                raise
            print("The baseline does not compile the current driver; "
                  "building it with its own driver.", flush=True)
            own_program = binary.with_name("spatial_smoke_own.mojo")
            own_program.write_text(own_source)
            build(source, own_program, binary)
    except subprocess.CalledProcessError:
        pins = toolchain_change(revision)
        if pins is None:
            raise
        # A workflow command makes the missing comparison visible on the PR.
        prefix = "::notice title=Spatial comparison skipped::" if (
            os.environ.get("GITHUB_ACTIONS") == "true") else ""
        print(f"{prefix}Spatial comparison skipped: the Mojo pin changed from "
              f"{pins[0]} to {pins[1]} and the baseline does not compile with "
              "the current toolchain.", flush=True)
        return False
    return True


def sample(binary):
    """Execute one bounded batch and validate its complete report.

    Args:
        binary: Executable path.

    Raises:
        ValueError: If the report is invalid.
        subprocess.SubprocessError: If execution fails or times out.

    Returns:
        A complete scenario timing report."""
    return parse_report(run(str(binary), capture_output=True, timeout=30).stdout)


def compare(base_binary, head_binary, *, initial_failures=None):
    """Sample one round of paired spatial timings and print every case's verdict.

    Args:
        base_binary: Baseline executable path.
        head_binary: Current executable path.
        initial_failures: Cases flagged in the initial round, when confirming.

    Raises:
        ValueError: If a report is invalid.
        subprocess.SubprocessError: If execution fails or times out.

    Returns:
        Integer scenario tuples flagged for recheck or confirmed critical.
    """
    class Runner:
        """Adapts `run` to the shared sampler's runner interface."""

        def run(self, binary):
            return run(binary).stdout

    suite = performance.SUITES["spatial"]
    evidence = performance.sample_round(suite, (base_binary, head_binary), Runner())
    flagged = {case for case, data in evidence.items() if data["candidate"]}
    if initial_failures is not None:
        flagged &= {"/".join(map(str, case)) for case in initial_failures}
    performance.print_round(suite, evidence, flagged, confirming=initial_failures is not None)
    return {tuple(map(int, case.split("/"))) for case in flagged}


if __name__ == "__main__":
    sys.exit(performance.main(["--suite", "spatial", *sys.argv[1:]]))
