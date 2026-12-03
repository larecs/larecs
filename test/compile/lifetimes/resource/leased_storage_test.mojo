# MOJO_BUILD_ARGS: -DASSERT=none

from std.testing import TestSuite

from larecs.resource import ResourceStorage, Resources, _ResourceInvocation
from utils.abort_assertions import assert_probe_aborts, probe_operation
from utils.resource_access_fixtures import Plain


def attempt_leased_operation(copy_storage: Bool) raises:
    """Attempts a forbidden operation on leased resource storage.

    Args:
        copy_storage: Copy the storage when true, or replace it when false.

    Raises:
        Error: If setting up the leased resource fails.
    """
    var resources = ResourceStorage()
    resources.add(Plain(1))
    var escaped = Pointer[ResourceStorage, MutUntrackedOrigin](
        unsafe_from_address=Int(Pointer(to=resources))
    )
    var binding = _ResourceInvocation[
        Resources().read[Plain](), origin_of(resources)
    ](resources)
    if copy_storage:
        var copied = escaped[].copy()
    else:
        escaped[] = ResourceStorage()
    binding.release()


def test_copy_leased_storage() raises:
    """Requires copying leased storage to abort with its diagnostic.

    Raises:
        Error: If the child fails the abort checks.
    """
    assert_probe_aborts("copy", "Cannot copy leased or unusable resources")


def test_destroy_leased_storage() raises:
    """Requires destruction of leased storage to abort with its diagnostic.

    Raises:
        Error: If the child fails the abort checks.
    """
    assert_probe_aborts("destroy", "Cannot destroy leased resources")


def main() raises:
    """Runs the selected child probe or the resource lifetime tests.

    Raises:
        Error: If an operation is unrecognized or a test fails.
    """
    var operation = probe_operation()
    if operation:
        if operation.value() == "copy":
            attempt_leased_operation(True)
        elif operation.value() == "destroy":
            attempt_leased_operation(False)
        else:
            raise Error("Unknown resource probe: ", operation.value())
        return

    TestSuite.discover_tests[__functions_in_module()]().run()
