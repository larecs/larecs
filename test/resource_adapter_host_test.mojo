# MOJO_BUILD_ARGS: -g1

"""Host-only adapter checks run with AddressSanitizer and debug information."""

from std.testing import *
from larecs import (
    ComponentTypes,
    World,
    ResourceTypes,
    Components,
    Resources,
    KernelContext,
    BufferResource,
    ResourceType,
)

comptime Samples = BufferResource[DType.int32]
comptime spec = Resources.read[Samples]()


@fieldwise_init
struct Plain(ResourceType):
    var value: Int32


def test_host_view_and_closure_lifetime() raises:
    """Retains descriptors and host samples across multiple closure callbacks.

    Raises:
        Error: If view type, descriptor lifetime, or current source checks fail.
    """
    var world = World[ComponentTypes[Int32, Float32], ResourceTypes[Samples]]()
    world.resources.add(Samples([Int32(7), Int32(8)]))
    for _ in range(17):
        _ = world.storage.add_entity(Int32(1))
    for _ in range(19):
        _ = world.storage.add_entity(Int32(1), Float32(0))
    var calls = 0

    def kernel(
        context: KernelContext[Components.read_write[Int32](), spec]
    ) {mut calls}:
        """Reads the same portable descriptor in each matching host archetype.

        Args:
            context: Matching rows and the source-oriented sample view.
        """
        ref samples = context.resources.get[Samples]()
        comptime assert type_of(samples) == Samples.KernelView
        for entity in context:
            entity.get[Int32]() += samples[1]
        calls += 1

    world.run(kernel)
    assert_equal(calls, 2)
    world.resources.get[Samples]() = Samples([Int32(3), Int32(4)])
    world.run(kernel)
    for entity in world.storage.query[Components.read_write[Int32]()]():
        assert_equal(entity.get[Int32](), 13)
    assert_equal(world.resources.get[Samples]().samples[1], 4)


def test_tagged_buffers_with_the_same_dtype() raises:
    """Reads two independently registered buffers of the same datatype.

    Raises:
        Error: If registration, binding, or the kernel result fails.
    """
    comptime Left = BufferResource[DType.int32, "left"]
    comptime Right = BufferResource[DType.int32, "right"]
    var world = World[ComponentTypes[Int32], ResourceTypes[Left, Right]]()
    world.resources.add(Left([Int32(7)]), Right([Int32(2)]))
    _ = world.storage.add_entities(Int32(0), count=1)

    def kernel(
        context: KernelContext[
            Components.read_write[Int32](), Resources.read[Left, Right]()
        ]
    ):
        """Stores the difference between the two tagged buffers.

        Args:
            context: Matching rows and the two read-only buffer views.
        """
        ref left = context.resources.get[Left]()
        ref right = context.resources.get[Right]()
        for entity in context:
            entity.get[Int32]() = left[0] - right[0]

    world.run[kernel]()
    for entity in world.storage.query[Components.read_write[Int32]()]():
        assert_equal(entity.get[Int32](), 5)


def test_host_write_only_set() raises:
    """Preserves set-only host write semantics for ordinary resources.

    Raises:
        Error: If the replacement fails.
    """
    var world = World[ComponentTypes[Int32], ResourceTypes[Plain]]()
    world.resources.add(Plain(1))
    _ = world.storage.add_entities(Int32(0), count=1)

    def kernel(
        context: KernelContext[
            Components.read_write[Int32](), Resources.write[Plain]()
        ]
    ):
        """Sets the one shared host resource without reading its old value.

        Args:
            context: One matching range and write-only resource access.
        """
        context.resources.set[Plain](Plain(9))

    world.run[kernel]()
    assert_equal(world.resources.get[Plain]().value, 9)


def main() raises:
    """Runs host descriptor and permission checks with memory instrumentation.

    Raises:
        Error: If any test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
