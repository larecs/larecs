# SKIP_ASAN
# SKIP_DEBUG

"""Host/device execution and host copy-back after spatial maintenance."""

from std.sys import has_accelerator
from std.testing import assert_equal, assert_false, TestSuite
from larecs import (
    ComponentTypes,
    ExecutionBackend,
    World,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    KernelContext,
)
from larecs.entity import EntityAccessor


@fieldwise_init
struct Position(Copyable, TrivialRegisterPassable):
    """Device-safe policy input and writable kernel column."""

    var value: Int32


@fieldwise_init
struct Payload(Copyable, TrivialRegisterPassable):
    """Column moved together with positions but not used for classification."""

    var value: Int32


comptime spatial_filter = Components.read[Position]()


@fieldwise_init
struct Policy[layout_mode: RowLayoutMode = RowLayoutMode.ORDERING](
    RowLayoutPolicy
):
    """Nonnegative test positions are ordered by their value."""

    comptime mode = Self.layout_mode
    comptime Accessor = EntityAccessor[spatial_filter]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Returns a value-based key.

        Args:
            entity: Position accessor for one host row.

        Raises:
            Error: The row layout policy interface permits errors; this policy does
                not raise recoverable errors.

        Returns:
            The position as an unsigned ordering key.
        """
        return UInt64(entity.get[Position]().value)


def update(context: KernelContext[Components.read_write[Position, Payload]()]):
    """Reverses positions and updates the associated payload.

    Args:
        context: Component columns on either execution target.
    """
    for entity in context:
        entity.get[Position]().value = 10 - entity.get[Position]().value
        entity.get[Payload]().value += 1


def _check_execution[on_device: Bool, selected: Bool = False]() raises:
    """Maintains rows before and after execution and checks copied-back values.

    Parameters:
        on_device: Whether to run on the actual accelerator.
        selected: Whether to execute through an exact selection.

    Raises:
        Error: If execution, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Payload]]()
    var a = world.storage.add_entity(Position(3), Payload(30))
    var b = world.storage.add_entity(Position(1), Payload(10))
    var untouched = world.storage.add_entity(Position(0))
    world.register_row_layout[spatial_filter](Policy())
    world.maintain_row_layout()
    var index = world.storage._entity_locations[a.get_id()].archetype_index
    assert_equal(world.storage._archetypes[index].get_entity(0), b)
    comptime if selected:
        var selection = world._select[Components.read_write[Payload]()]()
        selection.run[
            update,
            backend=(
                ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
            ),
        ]()
        selection^.release()
    else:
        world.run[
            update,
            backend=(
                ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
            ),
        ]()
    # Read through queries so the test cannot mask missing copy-back invalidation.
    for row in world.query[Components.read[Position, Payload]()]():
        var expected = Int32(7 if row.get_entity() == a else 9)
        assert_equal(row.get[Position]().value, expected)
    assert_equal(world.storage._archetypes[index].get_entity(0), b)
    world.maintain_row_layout()
    assert_equal(world.storage._archetypes[index].get_entity(0), a)
    comptime if selected:
        var selection = world._select[Components.read_write[Payload]()]()
        selection.run[
            update,
            backend=(
                ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
            ),
        ]()
        selection^.release()
    else:
        world.run[
            update,
            backend=(
                ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
            ),
        ]()
    assert_equal(world.storage.get[Position](a).value, 3)
    assert_equal(world.storage.get[Payload](a).value, 32)
    assert_equal(world.storage.get[Position](b).value, 1)
    assert_equal(world.storage.get[Payload](b).value, 12)
    for row in world.query[Components.read[Position].exclude[Payload]()]():
        assert_equal(row.get_entity(), untouched)
        assert_equal(row.get[Position]().value, Int32(0))
    assert_false(world.storage.is_locked())


def test_cpu_execution_after_spatial_maintenance() raises:
    """Runs the same kernel on host before and after reordering.

    Raises:
        Error: If validation fails.
    """
    _check_execution[False]()
    _check_execution[False, True]()


def test_gpu_execution_after_spatial_maintenance() raises:
    """Exercises real device upload and copy-back when an accelerator is available.

    Raises:
        Error: If validation fails.
    """
    comptime if not has_accelerator():
        print("SKIP: spatial GPU execution; no accelerator support")
        return
    else:
        var probe = World[ComponentTypes[Position, Payload]]()
        if not probe._device_storage:
            print("SKIP: spatial GPU execution; no working device")
            return
        _check_execution[True]()
        _check_execution[True, True]()
        print("Executed spatial maintenance integration on actual GPU")


def _check_partition_execution[on_device: Bool, selected: Bool]() raises:
    """Execute across growable cluster stores, then repartition copied-back inputs.

    Parameters:
        on_device: Run on a real accelerator when true.
        selected: Use an exact cluster selection when true.

    Raises:
        Error: If host/device execution, transfers, or membership checks fail.
    """
    var world = World[ComponentTypes[Position, Payload]]()
    for i in range(901):
        _ = world.storage.add_entity(Position(Int32(i % 3)), Payload(Int32(i)))
    _ = world.storage.add_entity(Position(1))
    world.register_row_layout[spatial_filter](Policy[RowLayoutMode.GROUPING]())
    world.maintain_row_layout()
    for frame in range(2):
        comptime if selected:
            var selection = world.select_cluster[
                Components.read_write[Payload]()
            ](UInt64(1 if frame == 0 else 9))
            assert_equal(len(selection), 300)
            selection.run[
                update,
                backend=(
                    ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
                ),
            ]()
            selection^.release()
        else:
            world.run[
                update,
                backend=(
                    ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
                ),
            ]()
        for row in world.query[Components.read[Position, Payload]()]():
            var i = Int(row.get_entity().get_id()) - 1
            var affected = i % 3 == 1 if selected else True
            assert_equal(
                row.get[Payload]().value,
                Int32(i + (frame + 1 if affected else 0)),
            )
            assert_equal(
                row.get[Position]().value,
                Int32(10 - i % 3 if frame == 0 and affected else i % 3),
            )
        assert_equal(
            len(world.storage._row_layout_dirty),
            300 if selected else 901,
        )
        world.maintain_row_layout()
        for row in world.query[Components.read[Position]()]():
            var location = world.storage._entity_locations[
                row.get_entity().get_id()
            ]
            ref block = world.storage._archetypes[location.archetype_index]
            assert_equal(
                block.get_entity(location.entity_index), row.get_entity()
            )
            assert_equal(
                block._partition_key.value(), UInt64(row.get[Position]().value)
            )
    assert_false(world.storage.is_locked())


def test_partition_cpu_and_gpu_execution() raises:
    """Cover ordinary/selected packing and copy-back across cluster stores.

    Raises:
        Error: If execution or validation fails.
    """
    _check_partition_execution[False, False]()
    _check_partition_execution[False, True]()
    comptime if has_accelerator():
        var probe = World[ComponentTypes[Position, Payload]]()
        if probe._device_storage:
            _check_partition_execution[True, False]()
            _check_partition_execution[True, True]()
            print("Executed partitioned storage on actual GPU")
        else:
            print("SKIP: partitioned GPU execution; no working device")
    else:
        print("SKIP: partitioned GPU execution; no accelerator support")


def main() raises:
    """Runs spatial execution integration tests.

    Raises:
        Error: If a test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
