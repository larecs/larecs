#!/usr/bin/env python3
"""Compare a bounded spatial driver against the PR base on the same machine."""

import argparse
import io
import json
import math
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tarfile
import tempfile
import time
import tomllib

ROOT = Path(__file__).resolve().parents[1]
BOOTSTRAP = "42234f3b43d4dda58a674842374115f78ec2f08d"
DRIVER = "benchmark/spatial_smoke.mojo"
# Broad shared-runner guard: require a repeatable >30% and >500ns slowdown.
RATIO_LIMIT = 1.30
ABSOLUTE_LIMIT_NS = 500


def legacy_driver(source):
    """Translate the driver to the spatial classifier API of older baselines.

    Args:
        source: Driver source written against row layout policies.

    Returns:
        Source using the earlier names, with the layout mode declaration removed.
    """
    for new, old in (
        ("RowLayoutPolicy", "SpatialClassifier"),
        ("row_layout_key", "classify"),
        ("register_row_layout", "register_spatial_classifier"),
        ("maintain_row_layout", "maintain_spatial"),
    ):
        source = source.replace(new, old)
    source = re.sub(r"^ *comptime mode = RowLayoutMode\.\w+\n", "", source, flags=re.M)
    return source.replace(", RowLayoutMode", "")


def run(*args, **kwargs):
    """Run an argument-vector command in the repository.

    Args:
        args: Executable and separate command arguments.
        kwargs: Additional subprocess options, including capture and timeout.

    Raises:
        subprocess.CalledProcessError: If the command fails.
        subprocess.TimeoutExpired: If its deadline expires.

    Returns:
        The completed process and any requested captured output."""
    try:
        return subprocess.run(args, cwd=ROOT, check=True, text=True, **kwargs)
    except subprocess.CalledProcessError as error:
        # Captured driver diagnostics must remain visible when CI fails.
        for output in (error.stdout, error.stderr):
            if output:
                print(output, file=sys.stderr, flush=True)
        raise


def expected_cases():
    """Return the complete driver manifest, including both layout controls.

    Returns:
        The set of six-field scenario identifiers."""
    return {
        (rows, group, stride, cadence, ordered, maintenance)
        for rows in (512, 2048)
        for ordered in (0, 1)
        for group, stride, cadence, maintenance in (
            (8, 1, 0, 0), (64, 1, 0, 0), (8, 1024, 0, 0),
            (8, 1, 0, 1), (64, 1, 0, 1), (8, 1024, 0, 1),
            (8, 1, 1, 0), (8, 1, 4, 0),
        )
    }


def parse_report(output):
    """Validate a complete driver report.

    Args:
        output: Captured driver stdout.

    Raises:
        ValueError: If records are missing, malformed, duplicated, or invalid.

    Returns:
        Nanoseconds per frame indexed by scenario identifier."""
    result = {}
    for line in output.splitlines():
        if not line.startswith("SPATIAL "):
            continue
        fields = line.split()
        if len(fields) != 8:
            raise ValueError(f"Malformed timing record: {line}")
        case = tuple(map(int, fields[1:7]))
        ns = float(fields[7])
        if case in result or not math.isfinite(ns) or ns <= 0:
            raise ValueError(f"Invalid timing record: {line}")
        result[case] = ns
    if result.keys() != expected_cases():
        raise ValueError("Spatial driver did not report the complete scenario matrix")
    return result


def regressions(base, head):
    """Require median slowdown and at least four of five paired slowdowns.

    Args:
        base: Five complete baseline reports.
        head: Five complete current reports in corresponding pair order.

    Returns:
        Scenarios with sustained relative and absolute slowdowns."""
    failures = []
    for case in sorted(expected_cases()):
        ratios = [new[case] / old[case] for old, new in zip(base, head)]
        deltas = [new[case] - old[case] for old, new in zip(base, head)]
        sustained = sum(
            ratio > RATIO_LIMIT and delta > ABSOLUTE_LIMIT_NS
            for ratio, delta in zip(ratios, deltas)
        )
        if (statistics.median(ratios) > RATIO_LIMIT
                and statistics.median(deltas) > ABSOLUTE_LIMIT_NS
                and sustained >= 4):
            failures.append(case)
    return failures


def base_revision(explicit):
    """Resolve the actual PR base; local runs compare against committed HEAD.

    Args:
        explicit: Optional command-line baseline override.

    Raises:
        OSError: If an advertised GitHub event file cannot be read.
        ValueError: If the event file is invalid JSON.

    Returns:
        A git revision or full PR base commit ID."""
    if explicit:
        return explicit
    event_path = os.environ.get("GITHUB_EVENT_PATH")
    if event_path:
        event = json.loads(Path(event_path).read_text())
        if "pull_request" in event:
            return event["pull_request"]["base"]["sha"]
    return "HEAD"


def ensure_commit(revision):
    """Resolve local refs, fetching only an unavailable full commit ID.

    Args:
        revision: Requested baseline revision.

    Raises:
        ValueError: If a missing revision is not a full commit ID.
        subprocess.SubprocessError: If fetching fails or times out.

    Returns:
        The resolved full commit ID."""
    resolved = subprocess.run(
        ["git", "rev-parse", "--verify", f"{revision}^{{commit}}"],
        cwd=ROOT, text=True, capture_output=True,
    )
    if resolved.returncode == 0:
        return resolved.stdout.strip()
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError(f"Baseline revision is unavailable: {revision}")
    # Public HTTPS also works in local checkouts whose origin uses SSH.
    run("git", "fetch", "--no-tags", "--depth=1",
        "https://github.com/larecs/larecs.git", revision, timeout=120)
    return revision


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
    """Warm both binaries, then alternate five paired samples and report medians.

    Args:
        base_binary: Baseline executable path.
        head_binary: Current executable path.
        initial_failures: Cases flagged in the initial comparison, when confirming.

    Raises:
        ValueError: If a report is invalid.
        subprocess.SubprocessError: If execution fails or times out.

    Returns:
        Scenarios flagged for recheck or confirmed critical."""
    sample(base_binary)
    sample(head_binary)
    base, head = [], []
    for pair in range(5):
        if pair % 2:
            new, old = sample(head_binary), sample(base_binary)
        else:
            old, new = sample(base_binary), sample(head_binary)
        base.append(old)
        head.append(new)
    failures = set(regressions(base, head))
    if initial_failures is not None:
        failures.intersection_update(initial_failures)
    flagged_status = "RECHECK" if initial_failures is None else "CRITICAL"
    round_name = "Initial" if initial_failures is None else "Confirmation"
    print(
        f"\n{round_name} spatial comparison (median µs/frame, positive change is slower)",
        flush=True,
    )
    print(
        f"{'Workload':<13}  Configuration (rows/cell/key step/cadence/order)  "
        f"{'Before':>10} {'After':>10} "
        f"{'Change':>8}  Verdict",
        flush=True,
    )
    for case in sorted(expected_cases()):
        old = statistics.median(item[case] for item in base)
        new = statistics.median(item[case] for item in head)
        rows, group, stride, cadence, ordered, maintenance = case
        mode = "Maintenance" if maintenance else "Moving gather" if cadence else "Static gather"
        layout = "ordered" if ordered else "scrambled"
        interval = cadence or "off"
        configuration = f"{rows}/{group}/{stride}/{interval}/{layout}"
        verdict = flagged_status if case in failures else "ACCEPTABLE"
        print(
            f"{mode:<13}  {configuration:<48}  {old / 1000:>10.3f} {new / 1000:>10.3f} "
            f"{(new / old - 1) * 100:>+7.1f}%  {verdict}",
            flush=True,
        )
    print("\nCurrent ordered / scrambled frame time (lower is faster):", flush=True)
    for case in sorted(expected_cases()):
        rows, group, stride, cadence, ordered, maintenance = case
        if not ordered or maintenance:
            continue
        control = (rows, group, stride, cadence, 0, maintenance)
        ratio = statistics.median(item[case] / item[control] for item in head)
        print(f"  rows={rows} group={group} stride={stride} cadence={cadence}: "
              f"{ratio:.2f}x", flush=True)
    return failures


def main():
    """Build the current driver against both libraries and enforce the guard.

    Raises:
        SystemExit: If arguments are invalid or regressions recur.
        ValueError: If the baseline or a timing report is invalid.
        OSError: If source extraction or file operations fail.
        subprocess.SubprocessError: If git, compilation, or execution fails."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", help="Baseline git revision (default: PR base or HEAD)")
    args = parser.parse_args()
    started = time.monotonic()
    revision = ensure_commit(base_revision(args.base))
    has_spatial = subprocess.run(
        ["git", "cat-file", "-e", f"{revision}:src/larecs/spatial.mojo"],
        cwd=ROOT, capture_output=True,
    ).returncode == 0
    if not has_spatial:
        print("Base predates spatial API; using first implementation as bootstrap.", flush=True)
        revision = ensure_commit(BOOTSTRAP)
    print(f"Spatial baseline: {revision}; 512/2048 rows, 32 cases, five paired samples",
          flush=True)
    print(
        f"A case is critical if it slows down by more than "
        f"{(RATIO_LIMIT - 1) * 100:.0f}% and {ABSOLUTE_LIMIT_NS} ns "
        "in at least four of five pairs and in the paired medians, in both rounds.",
        flush=True,
    )
    print("Cadence is the maintenance interval in frames for ordered moving cases. "
          "Scrambled cases are controls with no maintenance at that interval.",
          flush=True)
    with tempfile.TemporaryDirectory(prefix="larecs-spatial-") as directory:
        scratch = Path(directory)
        archive = subprocess.run(
            ["git", "archive", revision, "src"], cwd=ROOT,
            check=True, capture_output=True,
        ).stdout
        # Extract only regular source files beneath src, never links or traversal.
        with tarfile.open(fileobj=io.BytesIO(archive)) as source:
            for member in source:
                path = Path(member.name)
                if (not member.isfile() or not path.parts or path.parts[0] != "src"
                        or ".." in path.parts or path.is_absolute()):
                    continue
                target = scratch / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(source.extractfile(member).read())
        binaries = [scratch / "base", scratch / "head"]
        driver = ROOT / DRIVER
        base_driver = driver
        if not (scratch / "src/larecs/row_layout.mojo").exists():
            base_driver = scratch / "spatial_smoke_base.mojo"
            base_driver.write_text(legacy_driver(driver.read_text()))
        has_baseline = build_baseline(
            revision, scratch / "src", base_driver, binaries[0])
        build(ROOT / "src", driver, binaries[1])
        if not has_baseline:
            sample(binaries[1])
            print("Current driver report is valid; no timings were compared.", flush=True)
            return
        failures = compare(*binaries)
        if failures:
            print(f"\nRechecking {len(failures)} flagged case(s) with a new set of pairs.",
                  flush=True)
            failures = compare(*binaries, initial_failures=failures)
        if failures:
            raise SystemExit(
                f"Spatial performance check failed. {len(failures)} confirmed "
                "regression(s) marked CRITICAL in the confirmation table."
            )
    print(f"Spatial performance check passed in {time.monotonic() - started:.1f}s", flush=True)


if __name__ == "__main__":
    main()
