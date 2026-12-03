# MOJO_BUILD_ARGS: -DASSERT=none

from std.testing import TestSuite

from utils.abort_assertions import assert_probe_aborts, probe_operation
from utils.threaded_lifetime_probe import ProbeWorld, prepare_probe, run_probe


def attempt_world_operation[operation: String]() raises:
    """Attempts the selected operation during threaded execution.

    Parameters:
        operation: The world operation attempted by the probe adapter.

    Raises:
        Error: If world setup or dispatch fails.
    """
    var world = ProbeWorld()
    _ = prepare_probe[operation](world)
    run_probe[operation](world)


def test_copy_executing_world() raises:
    """Requires copying an executing world to abort with its diagnostic.

    Raises:
        Error: If the child fails the abort checks.
    """
    assert_probe_aborts("copy", "Cannot copy an executing world")


def test_replace_executing_world() raises:
    """Requires replacing an executing world to abort with its diagnostic.

    Raises:
        Error: If the child fails the abort checks.
    """
    assert_probe_aborts("replace", "Cannot destroy an executing world")


def main() raises:
    """Runs the selected child probe or the threaded lifetime tests.

    Raises:
        Error: If an operation is unrecognized or a test fails.
    """
    var operation = probe_operation()
    if operation:
        if operation.value() == "copy":
            attempt_world_operation["copy"]()
        elif operation.value() == "replace":
            attempt_world_operation["replace"]()
        else:
            raise Error("Unknown world probe: ", operation.value())
        return

    TestSuite.discover_tests[__functions_in_module()]().run()
