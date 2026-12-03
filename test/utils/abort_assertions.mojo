"""Assertions for tests that deliberately terminate a child process."""

from std.os.process import Process
from std.sys import argv
from std.tempfile import NamedTemporaryFile
from std.testing import assert_true
from std.time import perf_counter_ns, sleep


comptime probe_flag = "--larecs-abort-probe"


def probe_operation() -> Optional[String]:
    """Returns the requested child operation, or None in the test parent."""
    var args = argv()
    if len(args) == 3 and args[1] == probe_flag:
        return Optional(String(args[2]))
    return None


def _shell_quote(value: String) -> String:
    """Quotes one argument for the POSIX shell.

    Args:
        value: Argument to escape.

    Returns:
        The argument as one shell word.
    """
    return String("'", value.replace("'", "'\\''"), "'")


def assert_probe_aborts(operation: String, diagnostic: String) raises:
    """Runs the test binary in probe mode and checks how it terminates.

    Args:
        operation: Probe operation to run in the child.
        diagnostic: Text expected in the child's abort diagnostic.

    Raises:
        Error: If the child cannot be started, times out, or fails either check.
    """
    var output = NamedTemporaryFile(mode="rw")
    # Replace the shell so the status records the probe's termination signal.
    var command = String(
        "ulimit -c 0; exec ",
        _shell_quote(String(argv()[0])),
        " ",
        probe_flag,
        " ",
        _shell_quote(operation),
        " > ",
        _shell_quote(output.name),
        " 2>&1",
    )
    var child = Process.run("/bin/sh", ["-c", command])
    var deadline = Int(perf_counter_ns()) + 30_000_000_000
    while not child.poll().has_exited():
        if Int(perf_counter_ns()) >= deadline:
            _ = child.kill()
            raise Error("Abort probe timed out: ", operation)
        sleep(0.01)

    var status = child.wait()
    var log = output.read()
    assert_true(
        Bool(status.term_signal), String("Expected a termination signal: ", log)
    )
    assert_true(
        diagnostic in log, String("Expected diagnostic ", diagnostic, ": ", log)
    )
