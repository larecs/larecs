# MOJO_BUILD_ARGS: -g1

"""Tests for upserting components with `World.set_or_add`."""

from std.testing import (
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
    TestSuite,
)

from larecs import (
    ComponentTypes,
    Entity,
    Components,
    Filter,
    Scheduler,
    RowLayoutMode,
    RowLayoutPolicy,
    System,
    World,
    WorldAccessor,
)
from larecs.entity import EntityAccessor
from larecs.error import EntityError, WorldError
from larecs.lock import LockManager

from utils.component_lifecycle import LifecycleCounters, TrackedComponent


@fieldwise_init
struct Position(Copyable, Movable):
    """Integer position used to identify rows."""

    var value: Int


@fieldwise_init
struct Velocity(Copyable, Movable):
    """Integer velocity upserted by the tests."""

    var value: Int


@fieldwise_init
struct Trail(Copyable, Movable):
    """Heap-owning component that exposes lifetime errors."""

    var values: List[Int]


@fieldwise_init
struct ByPosition(RowLayoutPolicy):
    """Groups entities by their position value."""

    comptime mode = RowLayoutMode.GROUPING
    comptime Accessor = EntityAccessor[Components.read[Position]()]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Returns the position as the cluster key.

        Args:
            entity: Read-only input row.

        Raises:
            Error: If the component access fails.

        Returns:
            The entity's cluster key.
        """
        return UInt64(entity.get[Position]().value)


struct Upsert(System):
    """Upserts single entities and batches through a `WorldAccessor`."""

    def __init__(out self):
        """Creates the stateless system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Upserts one new entity, then every position.

        Args:
            context: Scheduler-provided world access.

        Raises:
            Error: If an operation or assertion fails.
        """
        var entity = context.add_entity(Position(1))
        context.set_or_add(entity, Position(2), Velocity(3))
        with context.set_or_add[Components.read[Position]()](
            Velocity(4)
        ) as batch:
            assert_equal(len(batch), 1)


struct LockProbe(Copyable, Movable):
    """Component recording whether the world is locked when it is copied."""

    var locks: Pointer[LockManager, MutUntrackedOrigin]
    var copied_while_locked: Pointer[Bool, MutUntrackedOrigin]

    def __init__(
        out self,
        locks: Pointer[LockManager, MutUntrackedOrigin],
        copied_while_locked: Pointer[Bool, MutUntrackedOrigin],
    ):
        """Creates a probe observing one lock manager.

        Args:
            locks: Lock manager of the observed world.
            copied_while_locked: Receives the lock state seen by each copy.
        """
        self.locks = locks
        self.copied_while_locked = copied_while_locked

    def __init__(out self, *, copy: Self):
        """Copies the probe and records the current lock state.

        Args:
            copy: Probe to copy.
        """
        self.locks = copy.locks
        self.copied_while_locked = copy.copied_while_locked
        self.copied_while_locked[] = self.locks[].is_locked()


def prepare_clusters() raises -> (
    World[ComponentTypes[Position, Velocity, Trail]]
):
    """Builds a maintained grouped world keyed by position.

    Raises:
        Error: If setup or maintenance fails.

    Returns:
        A world with two `{Position, Velocity}` entities in cluster 1 and one
        `{Position}` entity in cluster 2, with no pending maintenance.
    """
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    _ = world.add_entity(Position(1), Velocity(0))
    _ = world.add_entity(Position(1), Velocity(0))
    _ = world.add_entity(Position(2))
    world.register_row_layout[Components.read[Position]()](ByPosition())
    world.maintain_row_layout()
    return world^


def assert_location(
    world: World[ComponentTypes[Position, Velocity, Trail]], entity: Entity
) raises:
    """Asserts that the entity's recorded row holds that entity.

    Args:
        world: World owning the entity.
        entity: Live entity to look up.

    Raises:
        Error: If the location table points at another entity.
    """
    var location = world.storage._entity_locations[entity.get_id()]
    assert_true(
        world.storage._archetypes[location.archetype_index].get_entity(
            location.entity_index
        )
        == entity
    )


def test_single_entity_adds_missing_components() raises:
    """Missing components are added and the others are retained."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var first = world.add_entity(Position(1))
    var second = world.add_entity(Position(2))

    world.set_or_add(first, Velocity(10), Trail([11, 12]))

    assert_equal(world.storage.get[Position](first).value, 1)
    assert_equal(world.storage.get[Velocity](first).value, 10)
    assert_equal(world.storage.get[Trail](first).values, [11, 12])
    assert_equal(world.storage.get[Position](second).value, 2)
    assert_false(world.storage.has[Velocity](second))


def test_single_entity_overwrites_present_components() raises:
    """Present components are overwritten without moving the entity."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var first = world.add_entity(Position(1), Trail([1]))
    var second = world.add_entity(Position(2), Trail([2]))
    var location = world.storage._entity_locations[first.get_id()]

    world.set_or_add(first, Trail([13, 14]), Position(3))

    assert_equal(world.storage.get[Position](first).value, 3)
    assert_equal(world.storage.get[Trail](first).values, [13, 14])
    assert_false(world.storage.has[Velocity](first))
    var new_location = world.storage._entity_locations[first.get_id()]
    assert_equal(new_location.archetype_index, location.archetype_index)
    assert_equal(new_location.entity_index, location.entity_index)
    assert_equal(world.storage.get[Position](second).value, 2)
    assert_equal(world.storage.get[Trail](second).values, [2])


def test_single_entity_overwrites_and_adds_in_one_call() raises:
    """A mix of present and missing components moves the entity once."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var first = world.add_entity(Position(1), Trail([1]))
    var second = world.add_entity(Position(2), Trail([2]))

    world.set_or_add(first, Velocity(10), Trail([13, 14]))

    assert_equal(world.storage.get[Position](first).value, 1)
    assert_equal(world.storage.get[Velocity](first).value, 10)
    assert_equal(world.storage.get[Trail](first).values, [13, 14])
    # The row that filled the gap keeps its values and location.
    assert_equal(world.storage.get[Position](second).value, 2)
    assert_equal(world.storage.get[Trail](second).values, [2])
    assert_false(world.storage.has[Velocity](second))


def test_single_entity_on_locked_world_raises_like_add() raises:
    """A structural lock rejects upserts, even pure overwrites."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var entity = world.add_entity(Position(1))

    var query = world.query[Filter()]()
    with assert_raises(contains=WorldError.world_is_locked.msg()):
        world.set_or_add(entity, Position(2))
    with assert_raises(contains=WorldError.world_is_locked.msg()):
        world.set_or_add(entity, Velocity(2))
    _ = query^

    assert_equal(world.storage.get[Position](entity).value, 1)
    assert_false(world.storage.has[Velocity](entity))


def test_single_entity_rejects_removed_entity() raises:
    """A stale handle does not modify the entity recycling its ID."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var removed = world.add_entity(Position(1))
    world.remove_entity(removed)
    var recycled = world.add_entity(Position(2))

    with assert_raises(contains=EntityError.non_existent_entity.msg()):
        world.set_or_add(removed, Position(3))

    assert_equal(world.storage.get[Position](recycled).value, 2)


def test_batch_merges_source_into_matched_target() raises:
    """`{Position}` rows join the `{Position, Velocity}` rows they match."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    # The moving archetype is created first, so it is visited before its target.
    var entities = List[Entity]()
    for i in range(3):
        entities.append(world.add_entity(Position(i)))
    for i in range(3, 5):
        entities.append(world.add_entity(Position(i), Velocity(-1)))
    var unmatched = world.add_entity(Trail([7]))

    var batch = world.set_or_add[Components.read[Position]()](Velocity(10))
    assert_equal(len(batch), 5)
    # Mutating the batch reaches exactly its member rows, each of them once.
    batch.add(Trail([8]))
    assert_equal(len(batch), 5)
    batch^.release()

    for i in range(len(entities)):
        var entity = entities[i]
        assert_location(world, entity)
        assert_equal(world.storage.get[Position](entity).value, i)
        assert_equal(world.storage.get[Velocity](entity).value, 10)
        assert_equal(world.storage.get[Trail](entity).values, [8])
    assert_location(world, unmatched)
    assert_false(world.storage.has[Velocity](unmatched))
    assert_equal(world.storage.get[Trail](unmatched).values, [7])
    assert_equal(len(world), 6)


def test_batch_merges_sources_into_new_target() raises:
    """Three compositions collapse into one that did not exist before."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var entities = List[Entity]()
    for i in range(2):
        entities.append(world.add_entity(Position(i)))
    for i in range(2, 4):
        entities.append(world.add_entity(Position(i), Velocity(-1)))
    for i in range(4, 6):
        entities.append(world.add_entity(Position(i), Trail([-1])))

    var batch = world.set_or_add[Components.read[Position]()](
        Velocity(10), Trail([20, 21])
    )
    assert_equal(len(batch), 6)
    batch.remove[Position]()
    assert_equal(len(batch), 6)
    batch^.release()

    for entity in entities:
        assert_location(world, entity)
        assert_false(world.storage.has[Position](entity))
        assert_equal(world.storage.get[Velocity](entity).value, 10)
        assert_equal(world.storage.get[Trail](entity).values, [20, 21])


def test_batch_keeps_unmatched_rows_of_the_target() raises:
    """Rows the filter excludes stay untouched and outside the batch."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var excluded = world.add_entity(Position(0), Velocity(1))
    var first = world.add_entity(Position(1))
    var second = world.add_entity(Position(2))

    var batch = world.set_or_add[Components.read[Position].exclude[Velocity]()](
        Velocity(10)
    )
    assert_equal(len(batch), 2)
    batch.remove[Velocity]()
    batch^.release()

    assert_equal(world.storage.get[Velocity](excluded).value, 1)
    for entity in [excluded, first, second]:
        assert_location(world, entity)
    assert_false(world.storage.has[Velocity](first))
    assert_false(world.storage.has[Velocity](second))


def test_batch_destroys_each_replaced_value_once() raises:
    """Overwritten values are destroyed whether or not their rows move."""
    var old = LifecycleCounters()
    var new = LifecycleCounters()
    var world = World[ComponentTypes[TrackedComponent, Position]]()
    _ = world.add_entity(old.component(), Position(0))
    _ = world.add_entity(old.component())
    var value = new.component()
    var old_dels = old.del_counter()
    var new_copies = new.copy_counter()
    var new_dels = new.del_counter()

    var batch = world.set_or_add[Filter()](value, Position(1))
    assert_equal(len(batch), 2)
    batch^.release()

    assert_equal(old.del_counter() - old_dels, 2)
    assert_equal(new.copy_counter() - new_copies, 2)
    assert_equal(new.del_counter() - new_dels, 0)

    # Both counted values are alive until here.
    _ = value^
    assert_equal(len(world), 2)


def test_batch_without_matches_returns_an_empty_locked_batch() raises:
    """An empty result still holds the structural lock until release."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var entity = world.add_entity(Position(1))

    var batch = world.set_or_add[Components.read[Trail]()](Velocity(2))
    assert_equal(len(batch), 0)
    assert_true(world.storage.is_locked())
    batch^.release()

    assert_false(world.storage.is_locked())
    assert_false(world.storage.has[Velocity](entity))


def test_upserting_no_components_changes_nothing() raises:
    """Both forms leave rows and row layout state alone without components."""
    var world = prepare_clusters()
    var entity = Entity()
    for row in world.query[Components.read[Position].exclude[Velocity]()]():
        entity = row.get_entity()
    var location = world.storage._entity_locations[entity.get_id()]

    world.set_or_add(entity)
    with world.set_or_add[Filter()]() as batch:
        assert_equal(len(batch), 0)
        assert_true(world.storage.is_locked())

    var new_location = world.storage._entity_locations[entity.get_id()]
    assert_equal(new_location.archetype_index, location.archetype_index)
    assert_equal(new_location.entity_index, location.entity_index)
    # Selecting a cluster raises while any maintenance is pending.
    with world.select_cluster(UInt64(2)) as cluster:
        assert_equal(len(cluster), 1)

    var query = world.query[Filter()]()
    with assert_raises(contains=WorldError.world_is_locked.msg()):
        _ = world.set_or_add[Filter()]()
    _ = query^


def test_overwrites_of_other_components_keep_clusters_clean() raises:
    """Without a moved row or a row layout input there is nothing to rebuild."""
    var world = prepare_clusters()

    var batch = world.set_or_add[Components.read[Velocity]()](Velocity(7))
    assert_equal(len(batch), 2)
    batch^.release()
    # Selecting a cluster raises while any maintenance is pending.
    var cluster = world.select_cluster(UInt64(1))
    assert_equal(len(cluster), 2)
    var entity = Entity()
    for row in world.query[Components.read[Velocity]()]():
        entity = row.get_entity()
    cluster^.release()

    world.set_or_add(entity, Velocity(8))
    with world.select_cluster(UInt64(1)) as unchanged:
        assert_equal(len(unchanged), 2)


def test_overwrites_of_row_layout_inputs_mark_only_written_rows() raises:
    """An in-place write marks its rows instead of requesting a full rebuild."""
    var world = prepare_clusters()

    var batch = world.set_or_add[Components.read[Velocity]()](Position(3))
    batch^.release()
    assert_false(world.storage._row_layout_full)
    assert_equal(len(world.storage._row_layout_dirty), 2)
    world.maintain_row_layout()
    with world.select_cluster(UInt64(3)) as cluster:
        assert_equal(len(cluster), 2)

    var entity = Entity()
    for row in world.query[Components.read[Velocity]()]():
        entity = row.get_entity()
    world.set_or_add(entity, Position(4))
    assert_false(world.storage._row_layout_full)
    assert_equal(len(world.storage._row_layout_dirty), 1)
    world.maintain_row_layout()
    with world.select_cluster(UInt64(4)) as cluster:
        assert_equal(len(cluster), 1)


def test_batch_holds_the_world_lock_while_writing() raises:
    """Values are copied into rows only after the batch locked the world."""
    var copied_while_locked = False
    var world = World[ComponentTypes[LockProbe, Position]]()
    var probe = LockProbe(
        Pointer(to=world.storage._locks).unsafe_origin_cast[
            MutUntrackedOrigin
        ](),
        Pointer(to=copied_while_locked).unsafe_origin_cast[
            MutUntrackedOrigin
        ](),
    )
    _ = world.add_entity(Position(0))

    # Once for a row that moves, then for a row that is overwritten.
    for _ in range(2):
        copied_while_locked = False
        var batch = world.set_or_add[Components.read[Position]()](probe)
        batch^.release()
        assert_true(copied_while_locked)


def test_batch_on_locked_world_raises_like_add() raises:
    """A structural lock rejects batch upserts without changing rows."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var entity = world.add_entity(Position(1))

    var query = world.query[Filter()]()
    with assert_raises(contains=WorldError.world_is_locked.msg()):
        _ = world.set_or_add[Filter()](Velocity(2))
    _ = query^

    assert_false(world.storage.has[Velocity](entity))


def test_batch_merges_cluster_stores_and_requests_new_keys() raises:
    """Grouped rows keep their values and get new keys."""
    var world = World[ComponentTypes[Position, Velocity, Trail]]()
    var entities = List[Entity]()
    for i in range(4):
        entities.append(world.add_entity(Position(i % 2), Trail([i])))
        entities.append(
            world.add_entity(Position(i % 2), Trail([i]), Velocity(-1))
        )
    world.register_row_layout[Components.read[Position]()](ByPosition())
    world.maintain_row_layout()

    var batch = world.set_or_add[Components.read[Position]()](Velocity(10))
    assert_equal(len(batch), 8)
    batch^.release()

    for i in range(len(entities)):
        var entity = entities[i]
        assert_location(world, entity)
        assert_equal(world.storage.read[Position](entity).value, (i // 2) % 2)
        assert_equal(world.storage.read[Trail](entity).values, [i // 2])
        assert_equal(world.storage.read[Velocity](entity).value, 10)
    world.maintain_row_layout()
    with world.select_cluster(UInt64(1)) as cluster:
        assert_equal(len(cluster), 4)

    # An overwrite that moves no row still has to recompute its keys.
    var overwritten = world.set_or_add[Components.read[Position]()](Position(5))
    overwritten^.release()
    world.maintain_row_layout()
    with world.select_cluster(UInt64(5)) as cluster:
        assert_equal(len(cluster), 8)
    world.set_or_add(entities[0], Position(6))
    world.maintain_row_layout()
    with world.select_cluster(UInt64(6)) as cluster:
        assert_equal(len(cluster), 1)


def test_systems_upsert_through_the_world_accessor() raises:
    """Scheduled systems reach both forms."""
    var scheduler = Scheduler[ComponentTypes[Position, Velocity, Trail]]()
    scheduler.add_system(Upsert())
    scheduler.update()

    assert_equal(len(scheduler.world), 1)
    assert_false(scheduler.world.storage.is_locked())
    var velocities = List[Int]()
    for entity in scheduler.world.query[
        Components.read[Position, Velocity]()
    ]():
        assert_equal(entity.get[Position]().value, 2)
        velocities.append(entity.get[Velocity]().value)
    assert_equal(velocities, [4])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
