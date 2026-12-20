# MOJO_BUILD_ARGS: -g1

"""Spatial registration, deferred maintenance, and coordinate helpers."""

from std.testing import (
    assert_equal,
    assert_true,
    assert_false,
    assert_raises,
    TestSuite,
)
from larecs import (
    ComponentTypes,
    World,
    Components,
    Filter,
    RowLayoutPolicy,
    RowLayoutMode,
    grid_cell,
    morton_key_3d,
    KernelContext,
)
from larecs.entity import Entity, EntityAccessor
from larecs.host_storage import HostStorage


@fieldwise_init
struct Position(Copyable, Movable):
    """Spatial policy input."""

    var x: Float64


@fieldwise_init
struct Payload(Copyable, Movable):
    """Heap-backed column not read by the policy."""

    var values: List[Int]


@fieldwise_init
struct Excluded(Copyable, Movable):
    """Marks archetypes that must not be classified."""

    pass


comptime spatial_filter = Components.read[Position].exclude[Excluded]()


@fieldwise_init
struct GridPolicy[filter: Filter = spatial_filter](RowLayoutPolicy):
    """Owned grid configuration with checked coordinate encoding."""

    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[Self.filter]
    var size: Float64

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Computes a key from position.

        Args:
            entity: Read-only position accessor.

        Raises:
            Error: If the position or cell size is invalid.

        Returns:
            The encoded planar cell key.
        """
        return morton_key_3d(grid_cell(entity.get[Position]().x, self.size), 0)


def test_spatial_order_preserves_ids_payload_and_membership() raises:
    """Classification reorders all columns and repairs entity locations.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var entities = List[Entity]()
    for value in [3, -2, 3, 0, -2]:
        entities.append(
            world.storage.add_entity(
                Position(Float64(value)), Payload([value, value + 10])
            )
        )
    var excluded = world.storage.add_entity(
        Position(Float64(1.0) / Float64(0.0)), Excluded()
    )
    world.register_row_layout[spatial_filter](GridPolicy(1))
    world.maintain_row_layout()
    var keys = List[UInt64]()
    for row in world.storage.query[spatial_filter]():
        keys.append(morton_key_3d(grid_cell(row.get[Position]().x, 1), 0))
    assert_equal(len(keys), 5)
    for i in range(1, len(keys)):
        assert_true(keys[i - 1] <= keys[i])
    for i in range(len(entities)):
        var value = world.storage.get[Position](entities[i]).x
        assert_equal(
            world.storage.get[Payload](entities[i]).values[0], Int(value)
        )
        assert_equal(
            world.storage.get[Payload](entities[i]).values[1], Int(value) + 10
        )
    assert_true(world.storage.is_alive(excluded))
    assert_equal(len(world), 6)
    world.maintain_row_layout()
    assert_false(world.storage.is_locked())


def test_spatial_registration_lock_and_duplicate() raises:
    """Queries and selections reject maintenance; registration is singular.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[Position, Excluded]]()
    _ = world.storage.add_entity(Position(2))
    var query = world.storage.query[spatial_filter]()
    with assert_raises():
        world.register_row_layout[spatial_filter](GridPolicy(1))
    with assert_raises():
        world.maintain_row_layout()
    _ = query^
    world.register_row_layout[spatial_filter](GridPolicy(1))
    with assert_raises(contains="already registered"):
        world.register_row_layout[spatial_filter](GridPolicy(2))
    var selection = world.add_entities(Position(0), count=1)
    with assert_raises():
        world.maintain_row_layout()
    selection^.release()
    world.maintain_row_layout()


def test_grid_bounds_floor_and_morton_identity() raises:
    """Negative cells floor correctly; out-of-range keys never wrap.

    Raises:
        Error: If coordinate encoding or an assertion fails.
    """
    assert_equal(grid_cell(-0.01, 1), -1)
    assert_equal(grid_cell(-1, 1), -1)
    assert_equal(grid_cell(-1.01, 1), -2)
    assert_equal(grid_cell(3.9, 2), 1)
    assert_equal(morton_key_3d(-1048576, -1048576, -1048576), UInt64(0))
    assert_equal(
        morton_key_3d(1048575, 1048575, 1048575), (UInt64(1) << 63) - 1
    )
    var seen = Dict[UInt64, Bool]()
    for x in range(-3, 4):
        for y in range(-3, 4):
            for z in range(-3, 4):
                var key = morton_key_3d(x, y, z)
                assert_false(key in seen)
                seen[key] = True
    for size in [
        0.0,
        -1.0,
        Float64(1.0) / Float64(0.0),
        Float64(0.0) / Float64(0.0),
    ]:
        with assert_raises():
            _ = grid_cell(1, size)
    for value in [
        Float64(1.0) / Float64(0.0),
        Float64(0.0) / Float64(0.0),
        1048576.0,
        -1048577.0,
    ]:
        with assert_raises():
            _ = grid_cell(value, 1)
    with assert_raises():
        _ = morton_key_3d(1048576, 0)
    with assert_raises():
        _ = morton_key_3d(0, -1048577)
    with assert_raises():
        _ = morton_key_3d(0, 0, 1048576)


@fieldwise_init
struct RecordingPolicy(RowLayoutPolicy):
    """Counts policy invocations through a test-owned counter."""

    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[spatial_filter]
    var calls: Pointer[Int, MutUntrackedOrigin]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Records a classification and computes its key.

        Args:
            entity: Position to classify.

        Raises:
            Error: If coordinate encoding fails.

        Returns:
            A position-based cluster key.
        """
        self.calls[] += 1
        return morton_key_3d(grid_cell(entity.get[Position]().x, 1), 0)


def reverse_positions(
    context: KernelContext[Components.read_write[Position]()],
):
    """Changes policy inputs without requesting maintenance.

    Args:
        context: Position columns to update.
    """
    for entity in context:
        entity.get[Position]().x = -entity.get[Position]().x


def test_dirty_key_computation_and_no_implicit_maintenance() raises:
    """Clean boundaries skip classification; writes and kernels only invalidate.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[Position, Excluded]]()
    var calls = 0
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    var a = world.storage.add_entity(Position(2))
    var b = world.storage.add_entity(Position(-1))
    _ = world.storage.add_entity(Position(10), Excluded())
    assert_equal(calls, 0)
    world.maintain_row_layout()
    assert_equal(calls, 2)
    world.maintain_row_layout()
    assert_equal(calls, 2)
    var index = world.storage._entity_locations[a.get_id()].archetype_index
    assert_equal(world.storage._archetypes[index].get_entity(0), b)
    world.storage.get[Position](a).x = 5
    world.run[reverse_positions]()
    assert_equal(calls, 2)
    assert_equal(world.storage._archetypes[index].get_entity(0), b)
    world.maintain_row_layout()
    assert_equal(calls, 4)
    assert_equal(world.storage._archetypes[index].get_entity(0), a)


def test_policy_failure_preserves_all_archetypes_and_unlocks() raises:
    """A later archetype failure leaves earlier unordered archetypes intact.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var a = world.storage.add_entity(Position(3))
    var b = world.storage.add_entity(Position(0))
    var c = world.storage.add_entity(Position(2), Payload([2]))
    var invalid = world.storage.add_entity(Position(1048576), Payload([9]))
    world.register_row_layout[spatial_filter](GridPolicy(1))
    with assert_raises(contains="signed 21-bit"):
        world.maintain_row_layout()
    assert_false(world.storage.is_locked())
    var index = world.storage._entity_locations[a.get_id()].archetype_index
    assert_equal(world.storage._archetypes[index].get_entity(0), a)
    assert_equal(world.storage._archetypes[index].get_entity(1), b)
    index = world.storage._entity_locations[c.get_id()].archetype_index
    assert_equal(world.storage._archetypes[index].get_entity(0), c)
    assert_equal(world.storage._archetypes[index].get_entity(1), invalid)
    world.storage.get[Position](invalid).x = -3
    world.maintain_row_layout()
    assert_equal(world.storage._archetypes[index].get_entity(0), invalid)
    assert_equal(world.storage.get[Payload](invalid).values[0], 9)


def test_exclusive_empty_and_owned_world_copy() raises:
    """Exclusive matching, empty archetypes, and copied policy configuration work.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    comptime only_position = Components.read[Position].exclusive()
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    world.maintain_row_layout()  # No registration and no entities.
    var dead = world.storage.add_entity(Position(1))
    world.storage.remove_entity(dead)  # Keep an empty eligible archetype.
    _ = world.storage.add_entity(Position(1048576), Payload([1]))
    world.register_row_layout[only_position](GridPolicy[only_position](2))
    world.maintain_row_layout()  # Nonmatching invalid inputs must never be read.
    _ = world.storage.add_entity(
        Position(1048576)
    )  # Valid only with cell size 2.
    var copy = world.copy()
    _ = world^
    copy.maintain_row_layout()
    assert_equal(len(copy), 2)


@fieldwise_init
struct OwnedGridPolicy(RowLayoutPolicy):
    """Heap-backed policy configuration owned by the world."""

    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[spatial_filter]
    var sizes: List[Float64]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Classifies using an owned cell width.

        Args:
            entity: Position input for the policy.

        Raises:
            Error: If coordinate encoding fails.

        Returns:
            The encoded position key.
        """
        return morton_key_3d(
            grid_cell(entity.get[Position]().x, self.sizes[0]), 0
        )


def test_heap_policy_copy_and_move_ownership() raises:
    """Policy configuration remains valid after copying and destroying a world.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[Position, Excluded]]()
    _ = world.storage.add_entity(Position(1048576))
    world.register_row_layout[spatial_filter](OwnedGridPolicy([2.0]))
    var copy = world.copy()
    _ = world^
    var moved = copy^
    moved.maintain_row_layout()
    assert_equal(len(moved), 1)


@fieldwise_init
struct ReentrantPolicy(RowLayoutPolicy):
    """Intentionally invalid policy used to check callback structural locking.
    """

    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[spatial_filter]
    var storage: Pointer[
        HostStorage[*World[ComponentTypes[Position, Excluded]].component_types],
        MutUntrackedOrigin,
    ]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Attempts forbidden entity creation during a policy callback.

        Args:
            entity: Unused borrowed policy accessor.

        Raises:
            Error: Preserves the expected locked-world diagnostic.

        Returns:
            Zero if the forbidden operation unexpectedly succeeds.
        """
        try:
            _ = self.storage[].add_entity(Position(0))
        except err:
            raise Error(String(err))
        return 0


def test_policy_callback_rejects_structural_reentrancy() raises:
    """Classification holds and releases its structural lock on callback errors.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[Position, Excluded]]()
    var entity = world.storage.add_entity(Position(3))
    world.register_row_layout[spatial_filter](
        ReentrantPolicy(
            Pointer(to=world.storage).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    with assert_raises(contains="locked world"):
        world.maintain_row_layout()
    assert_false(world.storage.is_locked())
    assert_equal(len(world), 1)
    assert_equal(world.storage.get[Position](entity).x, 3)


@fieldwise_init
struct UnsignedPolicy(RowLayoutPolicy):
    """Uses the entire unsigned key range without spatial encoding."""

    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[Components.read[UInt64]()]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Returns an application key directly.

        Args:
            entity: Read-only key component accessor.

        Raises:
            Error: The row layout policy interface permits errors; this policy does
                not raise recoverable errors.

        Returns:
            The full-width unsigned key.
        """
        return entity.get[UInt64]()


def test_full_unsigned_key_order() raises:
    """Keys above the signed range still sort in ascending unsigned order.

    Raises:
        Error: If setup, maintenance, or an assertion fails.
    """
    var world = World[ComponentTypes[UInt64]]()
    for key in [(UInt64(0) - 1), UInt64(0), UInt64(1) << 63, UInt64(7)]:
        _ = world.storage.add_entity(key)
    world.register_row_layout[Components.read[UInt64]()](UnsignedPolicy())
    world.maintain_row_layout()
    var expected = [UInt64(0), UInt64(7), UInt64(1) << 63, (UInt64(0) - 1)]
    var index = 0
    for row in world.storage.query[Components.read[UInt64]()]():
        assert_equal(row.get[UInt64](), expected[index])
        index += 1
    assert_equal(index, len(expected))


def test_repeated_reference_writes_final_values_and_unrelated_access() raises:
    """Repeated writes deduplicate and classify only final eligible inputs.

    Raises:
        Error: If setup, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var calls = 0
    var a = world.storage.add_entity(Position(0), Payload([10]))
    var b = world.storage.add_entity(Position(1), Payload([20]))
    var excluded = world.storage.add_entity(Position(1048576), Excluded())
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    world.maintain_row_layout()
    assert_equal(calls, 2)
    world.storage.get[Payload](a).values[0] = 11
    world.storage.get[Position](excluded).x = 1048577
    world.maintain_row_layout()
    assert_equal(calls, 2)
    world.storage.get[Position](a).x = 1048576  # Intermediate invalid value.
    world.storage.set(a, Position(3))
    world.storage.set(a, Position(2), Payload([12]))
    assert_equal(calls, 2)
    world.maintain_row_layout()
    assert_equal(calls, 3)
    var index = world.storage._entity_locations[a.get_id()].archetype_index
    assert_equal(world.storage._archetypes[index].get_entity(0), b)
    assert_equal(world.storage.get[Payload](a).values[0], 12)
    world.maintain_row_layout()
    assert_equal(calls, 3)
    # Even read use of a mutable input reference conservatively invalidates.
    _ = world.storage.get[Position](a).x
    world.maintain_row_layout()
    assert_equal(calls, 4)


def test_structural_eligibility_recycling_and_selected_creation() raises:
    """Structural rebuilds cover new identities, eligibility, and exact selections.

    Raises:
        Error: If setup, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var calls = 0
    var a = world.storage.add_entity(Position(2), Payload([2]))
    var b = world.storage.add_entity(Position(3), Excluded())
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    world.maintain_row_layout()
    assert_equal(calls, 1)
    world.storage.get[Position](a).x = 4
    world.storage.remove_entity(a)
    var replacement = world.storage.add_entity(Position(0), Payload([9]))
    assert_equal(a.get_id(), replacement.get_id())
    assert_true(a != replacement)
    world.storage.remove[Excluded](b)
    world.maintain_row_layout()
    assert_equal(calls, 3)
    assert_equal(world.storage.get[Payload](replacement).values[0], 9)
    with assert_raises():
        world.storage.mark_row_layout_dirty(a)
    world.storage.add(b, Excluded())
    world.maintain_row_layout()
    assert_equal(calls, 4)
    var selected = world.add_entities(Position(5), count=2)
    selected.run[reverse_positions]()
    selected^.release()
    world.maintain_row_layout()
    assert_equal(calls, 7)
    world.maintain_row_layout()
    assert_equal(calls, 7)


def test_dirty_failure_retry_and_copied_pending_state() raises:
    """Failed dirty callbacks preserve keys and marks, including in copied worlds.

    Raises:
        Error: If setup, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var calls = 0
    var a = world.storage.add_entity(Position(0))
    var b = world.storage.add_entity(Position(1), Payload([1]))
    var untouched = world.storage.add_entity(Position(2))
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    world.maintain_row_layout()
    assert_equal(calls, 3)
    var unchanged_key = world.storage._row_layout_keys[untouched.get_id()]
    var index = world.storage._entity_locations[a.get_id()].archetype_index
    world.storage.set(a, Position(3))
    world.storage.set(b, Position(1048576))
    with assert_raises():
        world.maintain_row_layout()
    assert_false(world.storage.is_locked())
    assert_false(world.storage._row_layout_full)
    assert_equal(calls, 5)
    assert_equal(
        world.storage._row_layout_keys[a.get_id()], morton_key_3d(0, 0)
    )
    assert_equal(
        world.storage._row_layout_keys[b.get_id()], morton_key_3d(1, 0)
    )
    assert_equal(
        world.storage._row_layout_keys[untouched.get_id()], unchanged_key
    )
    assert_equal(world.storage._archetypes[index].get_entity(0), a)
    assert_equal(len(world.storage._row_layout_dirty), 2)
    world.storage.set(b, Position(2))
    var copied = world.copy()
    copied.maintain_row_layout()
    assert_equal(calls, 7)  # Only two dirty identities, not the untouched one.
    assert_equal(
        copied.storage._row_layout_keys[untouched.get_id()], unchanged_key
    )
    assert_false(copied.storage._row_layout_marked[a.get_id()])
    assert_false(copied.storage._row_layout_marked[b.get_id()])
    assert_equal(copied.storage._archetypes[index].get_entity(0), untouched)
    assert_equal(world.storage._archetypes[index].get_entity(0), a)
    assert_true(world.storage._row_layout_marked[a.get_id()])
    assert_true(world.storage._row_layout_marked[b.get_id()])
    assert_equal(len(copied.storage._row_layout_dirty), 0)
    assert_equal(len(world.storage._row_layout_dirty), 2)
    world.maintain_row_layout()
    assert_equal(calls, 9)
    assert_equal(
        world.storage._row_layout_keys[untouched.get_id()], unchanged_key
    )
    assert_false(world.storage._row_layout_marked[a.get_id()])
    assert_false(world.storage._row_layout_marked[b.get_id()])
    assert_equal(world.storage._archetypes[index].get_entity(0), untouched)
    assert_equal(len(world.storage._row_layout_dirty), 0)
    var before = calls
    world.maintain_row_layout()
    assert_equal(calls, before)


def test_explicit_raw_write_invalidation_and_key_rebuild() raises:
    """Untracked writes can mark one identity or request a complete rebuild.

    Raises:
        Error: If setup, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Excluded]]()
    var calls = 0
    var a = world.storage.add_entity(Position(0))
    var b = world.storage.add_entity(Position(1))
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    world.maintain_row_layout()
    var index = world.storage._entity_locations[a.get_id()].archetype_index
    world.storage._archetypes[index]._storage.get_component_ptr[Position]()[
        unsafe_offset=0
    ].x = 3
    world.storage.mark_row_layout_dirty(a)
    world.storage.mark_row_layout_dirty(a)
    world.maintain_row_layout()
    assert_equal(calls, 3)
    assert_equal(world.storage._archetypes[index].get_entity(0), b)
    world.invalidate_row_layout()
    assert_equal(calls, 3)
    world.maintain_row_layout()
    assert_equal(calls, 5)


def read_positions(kernel: KernelContext[Components.read[Position]()]):
    """Declares immutable access to policy inputs.

    Args:
        kernel: Read-only matching rows.
    """
    for entity in kernel:
        _ = entity.get[Position]().x


def test_readonly_kernels_and_exact_selected_writes() raises:
    """Only matching potential writes invalidate, including lexical host kernels.

    Raises:
        Error: If setup, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var calls = 0
    _ = world.storage.add_entity(Position(0), Payload([0]))
    _ = world.storage.add_entity(Position(1))
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    world.maintain_row_layout()

    var observed = 0
    world.run[read_positions]()
    world.maintain_row_layout()
    assert_equal(calls, 2)
    var selected = world._select[Components.read_write[Payload]()]()
    selected.run[reverse_positions]()
    selected^.release()
    world.maintain_row_layout()
    assert_equal(calls, 3)
    var selected_again = world._select[Components.read_write[Payload]()]()

    def lexical_write(
        kernel: KernelContext[Components.read_write[Position].read[Payload]()],
    ) {mut observed}:
        """Writes through a reference in a selected lexical host kernel.

        Args:
            kernel: Exact selected position range.
        """
        for entity in kernel:
            entity.get[Position]().x = 2
            observed += 1

    selected_again.run(lexical_write)
    selected_again^.release()
    world.maintain_row_layout()
    assert_equal(calls, 4)


def reset_position_x(
    context: KernelContext[Components.read_write[Position]()],
):
    """Mutates a component through a host kernel.

    Args:
        context: Rows with a mutable position.
    """
    for entity in context:
        entity.get[Position]().x = 0


def test_bulk_selected_replacement_and_kernel_invalidation() raises:
    """All structural mutation engines rebuild keys, and host kernel writes reclassify touched rows.

    Raises:
        Error: If mutation, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position, Payload, Excluded]]()
    var calls = 0
    var a = world.storage.add_entity(Position(0), Payload([0]))
    _ = world.storage.add_entity(Position(1), Payload([1]))
    _ = world.storage.add_entity(Position(2), Excluded())
    world.register_row_layout[spatial_filter](
        RecordingPolicy(
            Pointer(to=calls).unsafe_origin_cast[MutUntrackedOrigin]()
        )
    )
    world.maintain_row_layout()
    var added = world.storage.add[
        Excluded, filter=Components.read_write[Position].exclude[Excluded]()
    ](Excluded())
    _ = added^
    world.maintain_row_layout()
    assert_equal(calls, 2)
    var removed = world.storage.remove[
        Excluded, filter=Components.read_write[Excluded]()
    ]()
    _ = removed^
    world.maintain_row_layout()
    assert_equal(calls, 5)
    world.storage.replace[Position]().by(Position(3), entity=a)
    world.maintain_row_layout()
    assert_equal(calls, 8)
    var selected = world._select[Components.read_write[Payload]()]()
    selected.add(Excluded())
    selected^.release()
    world.maintain_row_layout()
    assert_equal(calls, 9)
    var selected_excluded = world._select[Components.read_write[Excluded]()]()
    selected_excluded.remove[Excluded]()
    selected_excluded^.release()
    world.maintain_row_layout()
    assert_equal(calls, 12)

    world.run[reset_position_x]()
    world.maintain_row_layout()
    assert_equal(calls, 15)
    var selected_for_deletion = world._select[Components.read[Payload]()]()
    selected_for_deletion.remove_entities()
    selected_for_deletion^.release()
    world.maintain_row_layout()
    assert_equal(calls, 16)
    world.remove_entities[Components.read[Position]()]()
    world.maintain_row_layout()
    world.maintain_row_layout()
    assert_equal(calls, 16)
    assert_equal(len(world), 0)


def main() raises:
    """Runs spatial regression tests.

    Raises:
        Error: If a test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
