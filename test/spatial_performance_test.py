"""Exercise the PR performance guard's noise and failure boundaries."""

from contextlib import redirect_stdout
import importlib.util
import io
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "spatial_performance", Path(__file__).resolve().parents[1]
    / "scripts/check_spatial_performance.py",
)
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


class PerformanceGuardTest(unittest.TestCase):
    """Protect the distinction between repeatable regressions and timing noise."""

    def samples(self, multipliers, ns=10_000):
        """Build complete reports with controlled paired slowdowns.

        Args:
            multipliers: Relative times for individual samples.
            ns: Baseline nanoseconds per frame.

        Returns:
            Complete reports with the requested sample times."""
        return [dict.fromkeys(check.expected_cases(), ns * value) for value in multipliers]

    def test_repeatable_regression_fails(self):
        """A sustained slowdown fails even with one faster outlier."""
        base = self.samples([1] * 5)
        self.assertEqual(set(check.regressions(base, self.samples([1.5] * 4 + [0.8]))),
                         check.expected_cases())

    def test_transient_load_passes(self):
        """Three slow pairs cannot fail the four-of-five requirement."""
        self.assertFalse(check.regressions(self.samples([1] * 5),
                                           self.samples([1.5] * 3 + [1, 1])))

    def test_absolute_floor_and_improvements_pass(self):
        """Sub-microsecond noise and faster implementations pass."""
        self.assertFalse(check.regressions(self.samples([1] * 5, 400),
                                           self.samples([2] * 5, 400)))
        self.assertFalse(check.regressions(self.samples([1] * 5),
                                           self.samples([0.5] * 5)))

    def test_report_marks_only_repeated_regressions_critical(self):
        """Every case has a verdict and only repeated failures are critical."""
        cases = sorted(check.expected_cases())
        base = dict.fromkeys(cases, 10_000)
        for initial, slow_cases, flagged, status in (
            (None, cases[:2], cases[:2], "RECHECK"),
            (set(cases[:2]), cases[1:3], cases[1:2], "CRITICAL"),
        ):
            head = base | dict.fromkeys(slow_cases, 15_000)
            reports = {
                name: SimpleNamespace(stdout="\n".join(
                    f"SPATIAL {' '.join(map(str, case))} {value}"
                    for case, value in timings.items()
                ))
                for name, timings in (("base", base), ("head", head))
            }
            output = io.StringIO()
            with patch.object(check, "run", side_effect=lambda binary, **_: reports[binary]):
                with redirect_stdout(output):
                    self.assertEqual(
                        check.compare("base", "head", initial_failures=initial),
                        set(flagged),
                    )
            lines = [
                line for line in output.getvalue().splitlines()
                if line.endswith(("ACCEPTABLE", "RECHECK", "CRITICAL"))
            ]
            self.assertEqual(len(lines), len(cases))
            self.assertIn(
                "Configuration (rows/cell/key step/cadence/order)", output.getvalue()
            )
            self.assertIn("512/8/1/off/scrambled", lines[0])
            self.assertIn("512/8/1/off/ordered", lines[2])
            self.assertIn("512/8/1/4/scrambled", lines[6])
            for case, line in zip(cases, lines):
                after, change = ("15.000", "+50.0%") if case in slow_cases else ("10.000", "+0.0%")
                verdict = status if case in flagged else "ACCEPTABLE"
                self.assertEqual(line.split()[-4:], ["10.000", after, change, verdict])

    def test_baseline_compile_failure_needs_changed_mojo_pin(self):
        """Only a Mojo upgrade excuses a baseline that does not compile."""
        failure = subprocess.CalledProcessError(1, "mojo")
        arguments = ("revision", Path("src"), Path("driver.mojo"), Path("base"))
        output = io.StringIO()
        with (patch.object(check, "build", side_effect=failure),
              patch.object(check, "baseline_driver", return_value=None),
              redirect_stdout(output)):
            with patch.object(check, "toolchain_change", return_value=("1.1", "1.2")):
                self.assertFalse(check.build_baseline(*arguments))
            with patch.object(check, "toolchain_change", return_value=None):
                with self.assertRaises(subprocess.CalledProcessError):
                    check.build_baseline(*arguments)
        self.assertIn("changed from 1.1 to 1.2", output.getvalue())

    def test_baseline_falls_back_to_its_own_driver(self):
        """A baseline with an older API is built from the driver it ships."""
        failure = subprocess.CalledProcessError(1, "mojo")
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "base"
            driver = Path("driver.mojo")
            for results, succeeds in (([failure, None], True), ([failure, failure], False)):
                with (patch.object(check, "build", side_effect=results) as build,
                      patch.object(check, "baseline_driver", return_value="own driver"),
                      patch.object(check, "toolchain_change", return_value=None),
                      redirect_stdout(io.StringIO())):
                    if succeeds:
                        self.assertTrue(
                            check.build_baseline("revision", Path("src"), driver, binary))
                    else:
                        with self.assertRaises(subprocess.CalledProcessError):
                            check.build_baseline("revision", Path("src"), driver, binary)
                programs = [call.args[1] for call in build.call_args_list]
                self.assertEqual(programs[0], driver)
                self.assertEqual(programs[1].read_text(), "own driver")

    def test_toolchain_change_compares_mojo_pins(self):
        """Equal pins report no change and different pins report both."""
        current = (check.ROOT / "pixi.toml").read_text()
        pin = check.tomllib.loads(current)["dependencies"]["mojo"]
        older = '[dependencies]\nmojo = "==0.1"\n'
        for manifest, expected in ((current, None), (older, ("==0.1", pin))):
            with patch.object(check, "run", return_value=SimpleNamespace(stdout=manifest)):
                self.assertEqual(check.toolchain_change("revision"), expected)

    def test_missing_duplicate_nonfinite_records_fail(self):
        """Incomplete reports and invalid timers cannot silently pass CI."""
        lines = ["SPATIAL " + " ".join(map(str, case)) + " 10000"
                 for case in sorted(check.expected_cases())]
        report = "\n".join(lines)
        self.assertEqual(set(check.parse_report(report)), check.expected_cases())
        for malformed in ("\n".join(lines[:-1]), report + "\n" + lines[0],
                          report.replace("10000", "nan", 1),
                          report.replace("10000", "0", 1)):
            with self.assertRaises(ValueError):
                check.parse_report(malformed)


if __name__ == "__main__":
    unittest.main()
