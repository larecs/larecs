# MOJO_BUILD_ARGS: -g1

from larecs import Components, KernelContext, ResourceAccess
from std.testing import TestSuite, assert_equal

from larecs._type_list import _TypeChecks
from larecs.component import (
    ComponentManager,
    constrain_components_unique,
    constrain_valid_components,
    constrain_device_safe_components,
)
from larecs.resource import Resources, constrain_device_safe_resources


def test_empty_type_lists() raises:
    """Checks vacuous checks and missing lookup on empty public type lists.

    Raises:
        Error: If a length assertion fails.
    """
    comptime assert constrain_components_unique[]()
    comptime assert not constrain_valid_components[]()
    comptime assert ComponentManager[].contains_components[]()
    comptime assert not ComponentManager[].contains_components[Int]()
    comptime assert Resources.index_of[Int]() == -1
    comptime assert not Resources.contains[Int]()
    comptime assert constrain_device_safe_components[]()
    comptime assert constrain_device_safe_resources[]()
    assert_equal(len(ComponentManager[].get_id_arr[]()), 0)
    assert_equal(len(Resources()), 0)


def test_type_identity_and_lookup() raises:
    """Checks ordering, separated duplicates, and missing types at compile time.

    Raises:
        Error: If a lookup assertion fails.
    """
    assert_equal(Resources.read_write[Int, Float32].index_of[Float32](), 1)
    comptime assert _TypeChecks[Int, Float32, String].unique()
    comptime assert not _TypeChecks[Int, Float32, Int].unique()
    comptime assert constrain_components_unique[Int, Float32, String]()
    comptime assert not constrain_components_unique[Int, Float32, Int]()
    comptime assert Resources.read_write[Int, Float32, Int].index_of[Int]() == 0
    comptime assert (
        Resources.read_write[Int, Float32, Int].index_of[Float32]() == 1
    )
    comptime assert (
        Resources.read_write[Int, Float32, Int].index_of[String]() == -1
    )
    comptime assert Resources.read_write[Int, Float32].contains[Int]()
    comptime assert not Resources.read_write[Int, Float32].contains[String]()
    comptime assert ComponentManager[Int, Float32].contains_components[
        Float32, Int, Float32
    ]()
    comptime assert not ComponentManager[Int, Float32].contains_components[
        Int, String
    ]()


def test_chained_kernel_declarations() raises:
    """Checks the access modes and order of declarations used in a kernel."""
    comptime filter = Components.read[Int32].write[Float32].exclude[String]()
    comptime resources = Resources.read[Int].write[Bool].read_write[Float64]()
    comptime assert filter.reads[Int32] and not filter.writes[Int32]
    comptime assert filter.writes[Float32] and not filter.reads[Float32]
    comptime assert filter.excluded_index_of[String]() == 0
    comptime assert resources.index_of[Int]() == 0
    comptime assert resources.index_of[Bool]() == 1
    comptime assert resources.index_of[Float64]() == 2
    comptime assert resources.access[Int] == ResourceAccess.READ
    comptime assert resources.access[Bool] == ResourceAccess.WRITE
    comptime assert resources.access[Float64] == ResourceAccess.READ_WRITE

    def kernel(context: KernelContext[filter, resources]):
        """Accepts the constructed component and resource declarations.

        Args:
            context: The kernel's component and resource bindings.
        """
        _ = context.resources.get[Int]()
        context.resources.set[Bool](True)
        context.resources.set[Float64](Float64(1.0))

    _ = kernel


def test_component_registry_duplicate_identity() raises:
    """Keeps last-registration IDs coherent with name-based membership.

    Raises:
        Error: If a registry ID assertion fails.
    """
    comptime Manager = ComponentManager[Int, Float32, Int]
    comptime assert Manager.contains_components[Int, Float32]()
    comptime assert (
        _TypeChecks[Int, Float32, Int].index_of[Int, by_name=True]() == 2
    )
    assert_equal(Int(Manager.get_id[Int]()), 2)
    assert_equal(Int(Manager.get_id[Float32]()), 1)
    assert_equal(Manager.get_type_name(2), reflect[Int].name())


def test_gpu_safety() raises:
    """Checks scalar transfer and owning types in each position of a type list.

    Raises:
        Error: If a GPU-safety assertion fails.
    """
    assert_equal(constrain_device_safe_components[Int32, String](), False)
    assert_equal(constrain_device_safe_resources[Int32, String](), False)
    comptime assert constrain_device_safe_components[Int32, Float32]()
    comptime assert constrain_device_safe_resources[Int32, Float32]()
    comptime assert not constrain_device_safe_components[String]()
    comptime assert not constrain_device_safe_resources[String]()
    comptime assert not constrain_device_safe_components[String, Int32]()
    comptime assert not constrain_device_safe_resources[String, Int32]()
    comptime assert not constrain_device_safe_components[Int32, String]()
    comptime assert not constrain_device_safe_resources[Int32, String]()
    comptime assert not constrain_device_safe_components[List[Int]]()
    comptime assert not constrain_device_safe_resources[List[Int]]()


def main() raises:
    """Runs type-list regressions.

    Raises:
        Error: If a test assertion fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
