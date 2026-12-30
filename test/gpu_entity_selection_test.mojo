# SKIP_ASAN
# SKIP_DEBUG

"""Hardware tests for packed device execution on entity selections."""

from std.sys import has_accelerator
from std.testing import assert_equal, assert_raises, TestSuite

from max.gpu import global_idx
from std.sys.info import is_gpu

from larecs import (
    ExecutionBackend,
    Entity,
    EntityRange,
    Components,
    KernelContext,
    Resources,
    ResourceType,
    World,
)
from larecs.experimental import (
    Captures,
    MutCapture,
    ReadCapture,
    mut_capture,
    read_capture,
)


@fieldwise_init
struct Position(Copyable):
    """Device-safe scalar position."""

    var value: Float32


@fieldwise_init
struct Tag(Copyable, TrivialRegisterPassable):
    """Device-safe marker component."""

    var value: Int32


@fieldwise_init
struct VisitTotal(ResourceType, TrivialRegisterPassable):
    """Device-safe selected-row visit total."""

    var value: Int32


comptime bindings = Captures[
    ReadCapture["amount", Float32], MutCapture["processed", Int32]
]()
"""Input increment and copied-back selected row count."""


def add_one(context: KernelContext[Components.read_write[Position]()]):
    """Adds one to each packed selected position.

    Args:
        context: Packed selected position rows.
    """
    for entity in context:
        entity.get[Position]().value += 1.0


def update_with_bindings(
    context: KernelContext[
        Components.read_write[Position].write[Tag](),
        Resources.read_write[VisitTotal](),
        bindings,
    ],
):
    """Updates selected components, a resource, and a mutable capture.

    Args:
        context: Packed rows, resource, and explicit capture bindings.
    """
    for entity in context:
        entity.get[Position]().value += context.capture.get["amount"]()
        entity.set(Tag(9))

    comptime if is_gpu():
        if global_idx.x != 0:
            return
    context.resources.get[VisitTotal]().value += context.length
    context.capture.get["processed"]() += context.length


def test_gpu_selection_packs_nonzero_ranges_and_reuses_storage() raises:
    """Device upload and scatter touch only selected rows across changing sizes.

    Raises:
        Error: If device execution or an assertion fails.
    """
    comptime if has_accelerator():
        var world = World[Position, Tag]()
        var untouched = world.storage.add_entity(Position(100.0))

        var first = world.add_entities(Position(1.0), count=4)
        first.run[add_one, backend=ExecutionBackend.DEVICE]()
        first.run[add_one, backend=ExecutionBackend.DEVICE]()
        first^.release()

        var second = world.add_entities(Position(10.0), Tag(1), count=2)
        second.run[add_one, backend=ExecutionBackend.DEVICE]()
        second^.release()

        assert_equal(world.storage.get[Position](untouched).value, 100.0)
        var values_3 = 0
        var values_11 = 0
        for row in world.storage.query[Components.read_write[Position]()]():
            var value = row.get[Position]().value
            if value == 3.0:
                values_3 += 1
            elif value == 11.0:
                values_11 += 1
        assert_equal(values_3, 4)
        assert_equal(values_11, 2)


def test_gpu_selection_preserves_resources_captures_and_write_only() raises:
    """Selected device execution copies resources, captures, and writes back.

    Raises:
        Error: If device execution or an assertion fails.
    """
    comptime if has_accelerator():
        var world = World[Position, Tag]()
        world.resources.add(VisitTotal(0))
        var selection = world.add_entities(Position(2.0), Tag(0), count=3)
        var amount: Float32 = 4.0
        var processed: Int32 = 0
        selection.run[update_with_bindings, backend=ExecutionBackend.DEVICE](
            read_capture["amount"](amount), mut_capture["processed"](processed)
        )
        selection^.release()

        assert_equal(processed, 3)
        assert_equal(world.resources.get[VisitTotal]().value, 3)
        for row in world.storage.query[
            Components.read_write[Position, Tag]()
        ]():
            assert_equal(row.get[Position]().value, 6.0)
            assert_equal(row.get[Tag]().value, 9)


def test_gpu_selection_packs_disjoint_ranges_across_archetypes() raises:
    """One launch packs disjoint spans from multiple archetypes exactly.

    Raises:
        Error: If device execution or an assertion fails.
    """
    comptime if has_accelerator():
        var world = World[Position, Tag]()
        var plain = List[Entity]()
        for i in range(5):
            plain.append(world.storage.add_entity(Position(Float32(i))))
        var tagged = world.storage.add_entity(Position(20.0), Tag(1))

        var selection = world._empty_batch()
        selection._ranges.append(EntityRange(1, 1, 1))
        selection._ranges.append(EntityRange(1, 3, 1))
        selection._ranges.append(EntityRange(2, 0, 1))
        selection.run[add_one, backend=ExecutionBackend.DEVICE]()
        selection^.release()

        for i in range(5):
            var expected = Float32(i)
            if i == 1 or i == 3:
                expected += 1.0
            assert_equal(world.storage.get[Position](plain[i]).value, expected)
        assert_equal(world.storage.get[Position](tagged).value, 21.0)


def test_gpu_selection_rejects_invalid_ranges() raises:
    """Invalid ranges are rejected before any device work is queued.

    Raises:
        Error: If an invalid range is accepted or a row changes.
    """
    comptime if has_accelerator():
        var world = World[Position, Tag]()
        var entity = world.storage.add_entity(Position(7.0))
        var index = world.storage._entity_locations[
            entity.get_id()
        ].archetype_index
        var selection = world._empty_batch()
        selection._ranges.append(EntityRange(index, 0, 1))
        selection._ranges.append(EntityRange(index, 1, 1))
        with assert_raises(contains="Entity range is outside its archetype"):
            selection.run[add_one, backend=ExecutionBackend.DEVICE]()
        selection._ranges[1] = EntityRange(index, 0, 1)
        with assert_raises(contains="Entity ranges overlap"):
            selection.run[add_one, backend=ExecutionBackend.DEVICE]()
        selection^.release()
        assert_equal(world.storage.get[Position](entity).value, 7.0)


def main() raises:
    """Runs device entity-selection tests.

    Raises:
        Error: If any discovered test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
