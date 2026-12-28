# MOJO_BUILD_ARGS: -g1

"""Tests for removing entities that match a filter and a value predicate."""

from std.testing import (
    assert_equal,
    assert_false,
    assert_true,
    assert_raises,
    TestSuite,
)

from larecs import (
    ResourceTypes,
    ComponentTypes,
    Entity,
    EntityAccessor,
    Components,
    PredicateContext,
    Resources,
    Scheduler,
    System,
    World,
    WorldAccessor,
)
from larecs.error import WorldError
from larecs.experimental import Captures, ReadCapture, read_capture

from utils.component_lifecycle import LifecycleCounters, TrackedComponent


@fieldwise_init
struct Health(Copyable, Movable):
    """Integer component the predicates inspect."""

    var value: Int


@fieldwise_init
struct Mark(Copyable, Movable):
    """Second component that selects other archetypes."""

    var value: Int


@fieldwise_init
struct Payload(Copyable, Movable):
    """Heap-owning component to check destruction and moves."""

    var values: List[Int]


@fieldwise_init
struct Threshold(Copyable, Movable):
    """Resource holding the lowest health that survives."""

    var value: Int


comptime TestWorld = World[
    ComponentTypes[Health, Mark, Payload], ResourceTypes[Threshold]
]
comptime health_filter = Components.read[Health]()
comptime unmarked_filter = Components.read[Health].exclude[Mark]()
comptime threshold_resource = Resources.read[Threshold]()
comptime threshold_captures = Captures[ReadCapture["threshold", Int32]]()


def odd_health(row: EntityAccessor[health_filter]) -> Bool:
    """Selects odd health values.

    Args:
        row: Read-only view of one entity matched by the filter.

    Returns:
        Whether the entity's health is odd.
    """
    return row.get[Health]().value % 2 == 1


def never(row: EntityAccessor[health_filter]) -> Bool:
    """Keeps every entity.

    Args:
        row: Read-only view of one entity matched by the filter.

    Returns:
        Always `False`.
    """
    return False


def always(row: EntityAccessor[health_filter]) -> Bool:
    """Removes every entity.

    Args:
        row: Read-only view of one entity matched by the filter.

    Returns:
        Always `True`.
    """
    return True


def any_unmarked(row: EntityAccessor[unmarked_filter]) -> Bool:
    """Removes every entity the excluding filter matches.

    Args:
        row: Read-only view of one entity matched by the filter.

    Returns:
        Always `True`.
    """
    return True


def _health_of(mut world: TestWorld, entity: Entity) raises -> Int:
    """Reads an entity's health through a one-off query.

    Args:
        world: The world holding the entity.
        entity: The entity to inspect.

    Returns:
        The entity's health value.
    """
    return world.storage.get[Health](entity).value


def test_removes_some_across_archetypes() raises:
    """Removes matching entities in several archetypes and keeps the rest."""
    var world = TestWorld()
    var kept = List[Entity]()
    var removed = List[Entity]()
    var unmatched = List[Entity]()
    for i in range(10):
        var entity = world.add_entity(Health(i))
        if i % 2 == 1:
            removed.append(entity)
        else:
            kept.append(entity)
    for i in range(10, 20):
        var entity = world.add_entity(Health(i), Mark(i))
        if i % 2 == 1:
            removed.append(entity)
        else:
            kept.append(entity)
    for i in range(5):
        # Odd values, but no Health component: outside the filter.
        unmatched.append(world.add_entity(Mark(2 * i + 1)))

    world.remove_entities[health_filter, odd_health]()

    assert_equal(len(world), len(kept) + len(unmatched))
    for entity in removed:
        assert_false(world.storage.is_alive(entity))
    for entity in kept:
        assert_true(world.storage.is_alive(entity))
        assert_equal(_health_of(world, entity) % 2, 0)
    for entity in unmatched:
        assert_true(world.storage.is_alive(entity))
    # Survivors keep their values, including components in their archetype.
    for i in range(10, 20, 2):
        assert_equal(world.storage.get[Mark](kept[5 + (i - 10) // 2]).value, i)


def test_removes_none() raises:
    """Leaves every entity untouched when the predicate never matches."""
    var world = TestWorld()
    var entities = List[Entity]()
    for i in range(8):
        entities.append(world.add_entity(Health(i)))
    world.remove_entities[health_filter, never]()
    assert_equal(len(world), 8)
    for i in range(8):
        assert_equal(_health_of(world, entities[i]), i)


def test_removes_all_matching() raises:
    """Removes every filtered entity but not those outside the filter."""
    var world = TestWorld()
    for i in range(8):
        _ = world.add_entity(Health(i))
        _ = world.add_entity(Health(i), Mark(i))
    var other = world.add_entity(Mark(1))
    world.remove_entities[health_filter, always]()
    assert_equal(len(world), 1)
    assert_true(world.storage.is_alive(other))


def test_survivor_locations_stay_valid() raises:
    """Every survivor's handle still resolves to its own values."""
    var world = TestWorld()
    var entities = List[Entity]()
    for i in range(64):
        entities.append(world.add_entity(Health(i), Payload([i, i + 1])))
    world.remove_entities[health_filter, odd_health]()
    for i in range(64):
        if i % 2 == 1:
            assert_false(world.storage.is_alive(entities[i]))
        else:
            assert_equal(_health_of(world, entities[i]), i)
            ref payload = world.storage.get[Payload](entities[i])
            assert_equal(payload.values[0], i)
            assert_equal(payload.values[1], i + 1)
    # A second pass finds nothing left to remove.
    world.remove_entities[health_filter, odd_health]()
    assert_equal(len(world), 32)


def one_three_seven_nine(row: EntityAccessor[health_filter]) -> Bool:
    """Selects rows on both sides of the length left after removing them.

    Args:
        row: Read-only view of one entity matched by the filter.

    Returns:
        Whether the health value is 1, 3, 7, or 9.
    """
    var value = row.get[Health]().value
    return value == 1 or value == 3 or value == 7 or value == 9


def test_only_holes_below_the_final_length_are_filled() raises:
    """Moves one survivor per hole and drops removed tail rows in place."""
    var counters = LifecycleCounters()
    var world = World[
        ComponentTypes[Health, TrackedComponent], ResourceTypes[Threshold]
    ]()
    var entities = List[Entity]()
    for i in range(10):
        entities.append(world.add_entity(Health(i), counters.component()))
    var copies = counters.copy_counter()
    var moves = counters.move_counter()
    var dels = counters.del_counter()

    world.remove_entities[health_filter, one_three_seven_nine]()

    # Rows 1 and 3 are holes in the six remaining rows; 7 and 9 are not.
    counters.assert_delta(copies, moves, dels, 0, 2, 4)
    assert_equal(len(world), 6)
    for i in [0, 2, 4, 5, 6, 8]:
        assert_equal(world.storage.get[Health](entities[i]).value, i)
    for i in [1, 3, 7, 9]:
        assert_false(world.storage.is_alive(entities[i]))


def test_removed_ids_are_recycled() raises:
    """Removed entity IDs return to the pool with a new generation."""
    var world = TestWorld()
    var entities = List[Entity]()
    for i in range(6):
        entities.append(world.add_entity(Health(i)))
    world.remove_entities[health_filter, odd_health]()
    var removed_ids = List[Int]()
    for i in range(1, 6, 2):
        removed_ids.append(entities[i].get_id())
    for _ in range(3):
        var created = world.add_entity(Health(100))
        assert_true(created.get_id() in removed_ids)
        assert_equal(created.get_generation(), 1)
    assert_equal(len(world), 6)


def test_locked_world_raises_and_keeps_entities() raises:
    """Raises on a locked world without changing any entity."""
    var world = TestWorld()
    var entity = world.add_entity(Health(1))
    with world.add_entities(Health(3), count=2) as batch:
        with assert_raises(contains=String(WorldError.world_is_locked)):
            world.remove_entities[health_filter, always]()
        assert_equal(len(batch), 2)
    assert_true(world.storage.is_alive(entity))
    assert_equal(len(world), 3)


def test_filter_exclusion_is_respected() raises:
    """Entities excluded by the filter stay even if the predicate matches."""
    var world = TestWorld()
    var plain = world.add_entity(Health(1))
    var marked = world.add_entity(Health(1), Mark(1))
    world.remove_entities[unmarked_filter, any_unmarked]()
    assert_false(world.storage.is_alive(plain))
    assert_true(world.storage.is_alive(marked))


struct RemoveOdd(System):
    """System removing odd-health entities through its accessor."""

    def __init__(out self):
        """Creates the stateless system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Removes odd-health entities and checks the lock error.

        Args:
            context: Scheduler-provided world access.

        Raises:
            Error: If removal or an assertion fails.
        """
        context.remove_entities[health_filter, odd_health]()
        with context.add_entities(Health(1), count=0) as batch:
            with assert_raises(contains=String(WorldError.world_is_locked)):
                context.remove_entities[health_filter, always]()
            assert_equal(len(batch), 0)


def test_world_accessor_forwards() raises:
    """The accessor offers the same operation, including the lock check."""
    var world = TestWorld()
    for i in range(6):
        _ = world.add_entity(Health(i))
    var scheduler = Scheduler[
        ComponentTypes[Health, Mark, Payload], ResourceTypes[Threshold]
    ](world^)
    scheduler.add_system(RemoveOdd())
    scheduler.update()
    assert_equal(len(scheduler.world), 3)


def below_resource(
    row: EntityAccessor[health_filter],
    context: PredicateContext[threshold_resource],
) -> Bool:
    """Selects health below the threshold resource.

    Args:
        row: Read-only view of one entity matched by the filter.
        context: Shared values of the removal call.

    Returns:
        Whether the entity is below the threshold.
    """
    return row.get[Health]().value < context.resources.get[Threshold]().value


def below_capture(
    row: EntityAccessor[health_filter],
    context: PredicateContext[captures=threshold_captures],
) -> Bool:
    """Selects health below the captured threshold.

    Args:
        row: Read-only view of one entity matched by the filter.
        context: Shared values of the removal call.

    Returns:
        Whether the entity is below the threshold.
    """
    return row.get[Health]().value < Int(context.capture.get["threshold"]())


def outside_range(
    row: EntityAccessor[health_filter],
    context: PredicateContext[threshold_resource, threshold_captures],
) -> Bool:
    """Selects health outside the resource and capture bounds.

    Args:
        row: Read-only view of one entity matched by the filter.
        context: Shared values of the removal call.

    Returns:
        Whether the health is below the resource or at least the capture.
    """
    var value = row.get[Health]().value
    return value < context.resources.get[Threshold]().value or value >= Int(
        context.capture.get["threshold"]()
    )


def _health_world() raises -> TestWorld:
    """Creates health values 0 to 9 spread over two archetypes.

    Returns:
        The populated world.
    """
    var world = TestWorld()
    for i in range(10):
        if i % 2 == 0:
            _ = world.add_entity(Health(i))
        else:
            _ = world.add_entity(Health(i), Mark(i))
    return world^


def _remaining_health(mut world: TestWorld) raises -> Int:
    """Sums the health of all living entities.

    Args:
        world: The world to scan.

    Returns:
        The sum of all health values.
    """
    var total = 0
    for row in world.query[health_filter]():
        total += row.get[Health]().value
    return total


def test_predicate_reads_a_resource() raises:
    """Each call reads the resource's current value."""
    var world = _health_world()
    world.resources.add(Threshold(3))
    world.remove_entities[health_filter, below_resource]()
    assert_equal(len(world), 7)
    assert_equal(_remaining_health(world), 42)

    world.resources.set(Threshold(8))
    world.remove_entities[health_filter, below_resource]()
    assert_equal(len(world), 2)
    assert_equal(_remaining_health(world), 17)


def test_predicate_reads_a_capture() raises:
    """Each call reads the value bound for it."""
    var world = _health_world()
    var threshold = Int32(3)
    world.remove_entities[health_filter, below_capture](
        read_capture["threshold"](threshold)
    )
    assert_equal(len(world), 7)
    threshold = 8
    world.remove_entities[health_filter, below_capture](
        read_capture["threshold"](threshold)
    )
    assert_equal(len(world), 2)
    assert_equal(_remaining_health(world), 17)


def test_predicate_reads_a_resource_and_a_capture() raises:
    """One predicate combines both kinds of shared value."""
    var world = _health_world()
    world.resources.add(Threshold(3))
    var upper = Int32(7)
    world.remove_entities[health_filter, outside_range](
        read_capture["threshold"](upper)
    )
    assert_equal(len(world), 4)
    assert_equal(_remaining_health(world), 18)


def test_missing_resource_raises_and_keeps_entities() raises:
    """A missing resource is reported before any entity is removed."""
    var world = _health_world()
    with assert_raises():
        world.remove_entities[health_filter, below_resource]()
    assert_equal(len(world), 10)


def test_locked_world_with_context_raises() raises:
    """The lock check also applies to predicates with shared values."""
    var world = _health_world()
    world.resources.add(Threshold(100))
    with world.add_entities(Health(0), count=0) as batch:
        with assert_raises(contains=String(WorldError.world_is_locked)):
            world.remove_entities[health_filter, below_resource]()
        assert_equal(len(batch), 0)
    assert_equal(len(world), 10)
    # The failed call released its resource lease.
    world.remove_entities[health_filter, below_resource]()
    assert_equal(len(world), 0)


struct RemoveOutside(System):
    """System removing entities outside bounds through its accessor."""

    def __init__(out self):
        """Creates the stateless system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Removes entities using a resource and a captured bound.

        Args:
            context: Scheduler-provided world access.

        Raises:
            Error: If removal fails.
        """
        var upper = Int32(7)
        context.remove_entities[health_filter, outside_range](
            read_capture["threshold"](upper)
        )


def test_world_accessor_forwards_context() raises:
    """The accessor forwards resources and captures."""
    var world = _health_world()
    world.resources.add(Threshold(3))
    var scheduler = Scheduler[
        ComponentTypes[Health, Mark, Payload], ResourceTypes[Threshold]
    ](world^)
    scheduler.add_system(RemoveOutside())
    scheduler.update()
    assert_equal(len(scheduler.world), 4)


def main() raises:
    """Runs removal-by-predicate tests.

    Raises:
        Error: If any discovered test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
