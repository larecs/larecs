# MOJO_BUILD_ARGS: -g1

"""Row layout policies grouping by non-spatial keys, with compile-time modes."""

from std.testing import assert_equal, assert_raises, assert_true, TestSuite

from larecs import (
    World,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    ComponentTypes,
)
from larecs.entity import EntityAccessor


@fieldwise_init
struct Material(Copyable, Movable):
    """Non-spatial grouping input."""

    var id: Int


@fieldwise_init
struct Mass(Copyable, Movable):
    """Payload column that moves together with the material."""

    var value: Int


comptime material_filter = Components.read[Material]()


@fieldwise_init
struct MaterialLayout[layout_mode: RowLayoutMode = RowLayoutMode.ORDERING](
    RowLayoutPolicy
):
    """Groups rows by material ID; reusable across both layout modes."""

    comptime mode = Self.layout_mode
    comptime Accessor = EntityAccessor[material_filter]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Uses the material ID as the cluster key.

        Args:
            entity: Read-only material accessor.

        Raises:
            Error: The policy interface permits errors; this policy does not
                raise.

        Returns:
            The material ID as an unsigned key.
        """
        return UInt64(entity.get[Material]().id)


def test_default_mode_is_ordering() raises:
    """A policy that does not name a mode orders rows within the existing store.

    Raises:
        Error: If ordering or selection semantics differ.
    """
    comptime assert MaterialLayout().mode == RowLayoutMode.ORDERING
    var world = World[ComponentTypes[Material, Mass]]()
    for i in range(12):
        _ = world.add_entity(Material((i * 5) % 3), Mass(i))
    world.register_row_layout[material_filter](MaterialLayout())
    world.maintain_row_layout()
    assert_equal(len(world.storage._archetypes), 2)
    var previous = -1
    var transitions = 0
    for entity in world.query[Components.read[Material]()]():
        var id = entity.get[Material]().id
        assert_true(id >= previous)
        if id != previous:
            transitions += 1
        previous = id
    assert_equal(transitions, 3)
    with assert_raises(contains="GROUPING"):
        _ = world.select_cluster(UInt64(1))


def test_grouping_mode_keeps_one_store_per_material() raises:
    """The same policy keeps clusters apart when parametrized with GROUPING.

    Raises:
        Error: If clusters are not separated or selectable.
    """
    comptime assert (
        MaterialLayout[RowLayoutMode.GROUPING]().mode == RowLayoutMode.GROUPING
    )
    var world = World[ComponentTypes[Material, Mass]]()
    for i in range(12):
        _ = world.add_entity(Material(i % 3), Mass(i))
    world.register_row_layout[material_filter](
        MaterialLayout[RowLayoutMode.GROUPING]()
    )
    world.maintain_row_layout()
    var selected = world.select_cluster(UInt64(2))
    assert_equal(len(selected), 4)
    selected^.release()
    assert_equal(len(world.select_cluster(UInt64(7))), 0)


def main() raises:
    """Run row layout policy tests.

    Raises:
        Error: If a test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
