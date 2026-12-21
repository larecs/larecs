# MOJO_BUILD_ARGS: -g1

"""Cluster-local storage, identity repair, exact membership, and reclamation."""

from std.testing import (
    assert_equal,
    assert_true,
    assert_false,
    assert_raises,
    TestSuite,
)
from larecs import (
    World,
    WorldAccessor,
    Scheduler,
    System,
    Entity,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    KernelContext,
    ComponentTypes,
)
from larecs.entity import EntityAccessor
from larecs.row_layout import _PartitionId


@fieldwise_init
struct Heap(Copyable, Movable):
    """Heap-owned row payload whose values must survive every transfer."""

    var values: List[Int]


@fieldwise_init
struct Tag(Copyable, Movable):
    """Component distinguishing two logical archetypes."""

    var value: Int


@fieldwise_init
struct Policy(RowLayoutPolicy):
    """Key by integer input; negative inputs exercise failure recovery."""

    comptime mode = RowLayoutMode.GROUPING
    comptime Accessor = EntityAccessor[Components.read[Int]()]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Return the exact nonnegative input key.

        Args:
            entity: Read-only input row.

        Raises:
            Error: If the input is negative.

        Returns:
            The entity's cluster identity.
        """
        var key = entity.get[Int]()
        if key < 0:
            raise Error("negative cluster")
        return UInt64(key)


struct EditCluster(System):
    """Exercises locked cluster and filtered batch operations from a system."""

    def __init__(out self):
        """Creates the stateless batch system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Checks exact counts and structural lock release between operations.

        Args:
            context: Scheduler-provided world access.

        Raises:
            Error: If an operation or assertion fails.
        """
        context.maintain_row_layout()
        comptime tagged = Components.read[Tag]()
        with context.select_cluster[tagged](UInt64(1)) as batch:
            assert_equal(len(batch), 1)
            with assert_raises():
                context.remove_entities[tagged]()

        comptime untagged = Components.read[Int].exclude[Tag]()
        with context.add[Tag, filter=untagged](Tag(8)) as batch:
            assert_equal(len(batch), 2)
        with context.replace[ComponentTypes[Tag](), matching=tagged](
            Tag(9)
        ) as batch:
            assert_equal(len(batch), 3)
        with context.remove[Tag, filter=tagged]() as batch:
            assert_equal(len(batch), 3)


def test_scheduled_cluster_and_filtered_batches() raises:
    """Checks that scheduled batch operations delegate to the owned world.

    Raises:
        Error: If setup, a batch operation, or an assertion fails.
    """
    var world = World[ComponentTypes[Int, Tag]]()
    _ = world.add_entity(1, Tag(7))
    _ = world.add_entity(1)
    _ = world.add_entity(2)
    world.register_row_layout[Components.read[Int]()](Policy())
    var scheduler = Scheduler[ComponentTypes[Int, Tag]](world^)
    scheduler.add_system(EditCluster())
    scheduler.update()
    assert_equal(len(scheduler.world), 3)
    assert_equal(len(scheduler.world.query[Components.read[Tag]()]()), 0)
    assert_false(scheduler.world.storage.is_locked())


comptime TestWorld = World[ComponentTypes[Int, Heap, Tag]]


def prepare() raises -> TestWorld:
    """Build two logical archetypes with one growable store per cluster.

    Raises:
        Error: If setup or maintenance fails.

    Returns:
        A partitioned world with stable identity payloads.
    """
    var world = TestWorld()
    for i in range(65):
        if i % 2:
            _ = world.storage.add_entity(i % 3, Heap([i + 1]), Tag(1))
        else:
            _ = world.storage.add_entity(i % 3, Heap([i + 1]))
    world.register_row_layout[Components.read[Int]()](Policy())
    world.maintain_row_layout()
    return world^


def validate(mut world: TestWorld) raises:
    """Check unique query membership, unique homogeneous cluster stores, and locations.

    Args:
        world: Maintained world with identity-valued payloads.

    Raises:
        Error: If any invariant fails.
    """
    var seen = Dict[Entity, Bool]()
    for row in world.storage.query[Components.read[Int, Heap]()]():
        var entity = row.get_entity()
        assert_false(entity in seen)
        seen[entity] = True
        assert_equal(row.get[Heap]().values[0], Int(entity.get_id()))
        var location = world.storage._entity_locations[entity.get_id()]
        ref block = world.storage._archetypes[location.archetype_index]
        assert_equal(block.get_entity(location.entity_index), entity)
        assert_true(Bool(block._partition_key))
        assert_equal(block._partition_key.value(), UInt64(row.get[Int]()))
        assert_true(block.get_node_index() >= 0)
        var staging = world.storage._archetype_map[block.get_node_index()]
        assert_equal(
            world.storage._archetypes[staging].get_mask(), block.get_mask()
        )
        assert_false(Bool(world.storage._archetypes[staging]._partition_key))
    assert_equal(len(seen), len(world))
    var counts = Dict[_PartitionId, Int]()
    for block in world.storage._archetypes:
        if block._partition_key:
            var key = _PartitionId(
                block.get_node_index(), block._partition_key.value()
            )
            if key not in counts:
                counts[key] = 0
            counts[key] += 1
            assert_equal(counts[key], 1)
            assert_true(len(block) > 0)


def bump(context: KernelContext[Components.read_write[Tag]()]):
    """Increment each matching selected row once.

    Args:
        context: host or packed device row context.
    """
    for row in context:
        row.get[Tag]().value += 1


def test_clusters_reclassification_reuse_and_copy() raises:
    """Dirty transfers preserve heap payloads, and empty slots are reclaimed.

    Raises:
        Error: If a mutation or invariant fails.
    """
    var world = prepare()
    validate(world)
    var initial_slots = len(world.storage._archetypes)
    for i in range(1, 66):
        world.storage.set(Entity(i), 7)
    world.maintain_row_layout()
    validate(world)
    for frame in range(5):
        for i in range(1, 66):
            world.storage.set(Entity(i), 8 + frame % 2)
        world.maintain_row_layout()
        validate(world)
        assert_true(len(world.storage._archetypes) <= initial_slots + 10)
    var copied = world.copy()
    copied.storage.set(Entity(1), 100)
    copied.maintain_row_layout()
    validate(copied)
    validate(world)
    assert_equal(world.storage._row_layout_keys[1], UInt64(8))
    for i in range(1, 66):
        world.storage.remove_entity(Entity(i))
    world.maintain_row_layout()
    assert_equal(len(world), 0)
    for block in world.storage._archetypes:
        assert_false(Bool(block._partition_key))
        assert_equal(block._storage._capacity, 0)


def test_cluster_selection_exact_chains_locks_and_existing_destination() raises:
    """Cluster selections span logical archetypes and never include preexisting destination rows.

    Raises:
        Error: If selection semantics or locks fail.
    """
    var world = prepare()
    var selected = world.select_cluster(UInt64(1))
    assert_equal(len(selected), 22)
    with assert_raises():
        world.maintain_row_layout()
    var query = world.query[Components.read[Int]()]()
    with assert_raises():
        selected.remove[Tag, filter=Components.read_write[Tag]()]()
    _ = query^
    selected.add[Tag, filter=Components.exclude[Tag]()](Tag(10))
    assert_equal(len(selected), 11)
    selected.run[bump]()
    selected.replace[ComponentTypes[Tag]()](Tag(20))
    selected.run[bump]()
    selected^.release()
    for row in world.query[Components.read[Int, Tag]()]():
        var id = Int(row.get_entity().get_id())
        var expected = 21 if id % 2 == 1 and (id - 1) % 3 == 1 else 1
        assert_equal(row.get[Tag]().value, expected)
    with assert_raises(contains="clean"):
        var pending = world.select_cluster(UInt64(1))
    world.maintain_row_layout()
    validate(world)
    var empty = world.select_cluster(UInt64(999))
    assert_equal(len(empty), 0)
    empty^.release()


def test_cluster_selection_deletes_across_archetypes() raises:
    """Deleting a cluster preserves other clusters and reclaims empty stores.

    Raises:
        Error: If deletion, maintenance, or an invariant fails.
    """
    var world = prepare()
    with world.select_cluster(UInt64(1)) as selected:
        assert_equal(len(selected), 22)
        selected.remove_entities()
        assert_equal(len(selected), 0)

    world.maintain_row_layout()
    validate(world)
    assert_equal(len(world), 43)
    for i in range(65):
        assert_equal(world.storage.is_alive(Entity(i + 1)), i % 3 != 1)


def test_low_level_bulk_and_same_mask_replacement() raises:
    """Bulk mutations move all source blocks once and preserve iterator membership.

    Raises:
        Error: If bulk transfers or component lifetimes fail.
    """
    var world = prepare()
    world.storage.replace[Tag]().by(Tag(9), entity=Entity(2))
    var changed = world.storage.add[Tag, filter=Components.exclude[Tag]()](
        Tag(5)
    )
    assert_equal(len(changed), 33)
    var seen = Dict[Entity, Bool]()
    for row in changed^:
        var entity = row.get_entity()
        assert_false(entity in seen)
        seen[entity] = True
    assert_equal(len(seen), 33)
    world.maintain_row_layout()
    validate(world)
    var replaced = world.storage.replace[Tag]().by[
        Tag, filter=Components.read_write[Tag]()
    ](Tag(6))
    assert_equal(len(replaced), 65)
    _ = replaced^
    var removed = world.storage.remove[
        Tag, filter=Components.read_write[Tag]()
    ]()
    assert_equal(len(removed), 65)
    _ = removed^
    world.maintain_row_layout()
    validate(world)


def test_classification_failure_preserves_placement_and_retry() raises:
    """Failed classification moves nothing and retains all dirty marks for retry.

    Raises:
        Error: If failure atomicity or retry fails.
    """
    var world = prepare()
    var locations = world.storage._entity_locations.copy()
    world.storage.set(Entity(1), 99)
    world.storage.set(Entity(65), -1)
    with assert_raises(contains="negative cluster"):
        world.maintain_row_layout()
    for i in range(1, 66):
        assert_equal(
            world.storage._entity_locations[i].entity_index,
            locations[i].entity_index,
        )
        assert_equal(
            world.storage._entity_locations[i].archetype_index,
            locations[i].archetype_index,
        )
    world.storage.set(Entity(65), 99)
    world.maintain_row_layout()
    validate(world)
    assert_equal(world.storage._row_layout_keys[1], UInt64(99))
    assert_equal(world.storage._row_layout_keys[65], UInt64(99))


def test_registration_validation_and_unclassified_rows() raises:
    """Repeated registration is rejected and unmatched rows remain unpartitioned.

    Raises:
        Error: If registration or eligibility invariants fail.
    """
    var world = TestWorld()
    var unrelated = world.storage.add_entity(Heap([1]))
    _ = world.storage.add_entity(1, Heap([2]))
    world.register_row_layout[Components.read[Int]()](Policy())
    with assert_raises(contains="already registered"):
        world.register_row_layout[Components.read[Int]()](Policy())
    world.maintain_row_layout()
    var location = world.storage._entity_locations[unrelated.get_id()]
    assert_false(
        Bool(world.storage._archetypes[location.archetype_index]._partition_key)
    )
    assert_equal(world.storage.get[Heap](unrelated).values[0], 1)
    var selection = world.select_cluster(UInt64(1))
    assert_equal(len(selection), 1)
    selection^.release()


def test_partition_lifetimes_without_copy_or_early_destruction() raises:
    """Typed transfers and compaction do not copy or destroy retained components.

    Raises:
        Error: If component lifecycle counts fail.
    """
    from utils.component_lifecycle import LifecycleCounters, TrackedComponent

    var counters = LifecycleCounters()
    var world = World[ComponentTypes[Int, TrackedComponent]]()
    for i in range(25):
        _ = world.storage.add_entity(i % 3, counters.component())
    world.register_row_layout[Components.read[Int]()](Policy())
    var copies = counters.copy_counter()
    var deletes = counters.del_counter()
    world.maintain_row_layout()
    assert_equal(counters.copy_counter(), copies)
    assert_equal(counters.del_counter(), deletes)
    var moves = counters.move_counter()
    world.maintain_row_layout()
    assert_equal(counters.move_counter(), moves)
    for i in range(1, 26):
        world.storage.set(Entity(i), 7)
    world.maintain_row_layout()
    assert_equal(counters.copy_counter(), copies)
    assert_equal(counters.del_counter(), deletes)
    for i in range(1, 26):
        world.storage.remove_entity(Entity(i))
    world.maintain_row_layout()
    assert_equal(counters.del_counter() - deletes, 25)
    _ = world^
    assert_equal(counters.del_counter() - deletes, 25)


def test_query_copy_cursors_and_cpu_closure_across_blocks() raises:
    """Copied queries retain independent cursors/locks and host closures visit all rows.

    Raises:
        Error: If cursor, lock, or execution membership checks fail.
    """
    var world = prepare()
    var query = world.storage.query[Components.read[Int, Heap]()]()
    var first = query.__next__().get_entity()
    var copied = query.copy()
    var remaining = List[Entity]()
    for row in query^:
        remaining.append(row.get_entity())
    assert_equal(len(remaining), 64)
    assert_true(world.storage.is_locked())
    with assert_raises():
        world.maintain_row_layout()
    var index = 0
    for row in copied^:
        assert_equal(row.get_entity(), remaining[index])
        assert_true(row.get_entity() != first)
        index += 1
    assert_equal(index, 64)
    assert_false(world.storage.is_locked())
    var visits = 0

    def count(rows: KernelContext[Components.read[Int, Heap]()]) {mut}:
        """Count the rows in one physical host range.

        Args:
            rows: Read-only block rows.
        """
        for _ in rows:
            visits += 1

    world.run(count)
    assert_equal(visits, 65)
    assert_equal(len(world.storage._row_layout_dirty), 0)


def test_mask_lookup_after_recycling_and_new_logical_transition() raises:
    """Exact masks resolve canonical graph stores even when blocks reuse earlier slots.

    Raises:
        Error: If mask lookup or new logical transitions lose their identities.
    """
    var world = prepare()
    for id in range(1, 66):
        world.storage.set(Entity(id), 7)
    world.maintain_row_layout()
    world.storage.remove[Heap](Entity(1))
    world.maintain_row_layout()
    var location = world.storage._entity_locations[1]
    var node = world.storage._archetypes[
        location.archetype_index
    ].get_node_index()
    var mask = (
        world.storage._archetypes[location.archetype_index].get_mask().copy()
    )
    var staging = world.storage._get_archetype_index_by_mask(mask^)
    assert_equal(staging, world.storage._archetype_map[node])
    assert_equal(
        len(
            world.storage._archetypes[staging]._storage.get_component_span[
                Int
            ]()
        ),
        0,
    )
    assert_false(Bool(world.storage._archetypes[staging]._partition_key))
    world.storage.add(Entity(1), Heap([1]))
    world.maintain_row_layout()
    validate(world)


def test_single_cluster_growth_through_staging_movement_and_copy() raises:
    """Large clusters grow one store while preserving payloads and locations.

    Raises:
        Error: If cluster uniqueness, payloads, or membership fail.
    """
    var world = TestWorld()
    world.register_row_layout[Components.read[Int]()](Policy())
    var original_store = -1
    for phase in range(4):
        for _ in range(300):
            var id = len(world) + 1
            _ = world.storage.add_entity(0, Heap([id]))
        world.maintain_row_layout()
        validate(world)
        var location = world.storage._entity_locations[1]
        if phase == 0:
            original_store = location.archetype_index
        assert_equal(location.archetype_index, original_store)
        assert_equal(
            len(world.storage._archetypes[original_store]), (phase + 1) * 300
        )
    var copied = world.copy()
    validate(copied)
    for id in range(1, 1201):
        copied.storage.set(Entity(id), id % 2)
    copied.maintain_row_layout()
    validate(copied)
    for id in range(1, 1201):
        copied.storage.set(Entity(id), 0)
    copied.maintain_row_layout()
    validate(copied)
    var selected = copied.select_cluster(UInt64(0))
    assert_equal(len(selected), 1200)
    selected^.release()
    validate(world)


def main() raises:
    """Run partition invariants and integration tests.

    Raises:
        Error: If a test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
