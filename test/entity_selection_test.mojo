# MOJO_BUILD_ARGS: -g1

"""Tests for locked, exact-range entity selections."""

from std.testing import (
    assert_equal,
    assert_false,
    assert_true,
    assert_raises,
    TestSuite,
)

from larecs import (
    ResourceTypes,
    Entity,
    ComponentTypes,
    EntityRange,
    Components,
    KernelContext,
    ResourceType,
    Resources,
    World,
)
from larecs.experimental import (
    Captures,
    MutCapture,
    mut_capture,
)
from larecs.error import WorldError


@fieldwise_init
struct Counter(Copyable, Movable):
    """Integer component used by selection tests."""

    var value: Int


@fieldwise_init
struct Tag(Copyable, Movable):
    """Marker-like integer component used by selection tests."""

    var value: Int


@fieldwise_init
struct HeapValues(Copyable, Movable):
    """Heap-owning component used to verify partial-row moves."""

    var values: List[Int]


@fieldwise_init
struct Visits(ResourceType):
    """Shared visit counter used by selected execution tests."""

    var value: Int


comptime selected_cpu_bindings = Captures[MutCapture["visits", Int]]()
"""Mutable count copied back from a selected host thin kernel."""


def increment_selected(
    context: KernelContext[
        Components.read_write[Counter](), Resources.read_write[Visits]()
    ],
):
    """Increments selected counters and records each visited row.

    Args:
        context: Selected counter rows and the shared visit resource.
    """
    ref visits = context.resources.get[Visits]()
    for entity in context:
        entity.get[Counter]().value += 1
        visits.value += 1


def increment_selected_without_resources(
    context: KernelContext[Components.read_write[Counter]()],
):
    """Increments counters without a resource or capture binding.

    Args:
        context: Selected counter rows.
    """
    for entity in context:
        entity.get[Counter]().value += 1


def count_selected_tags(
    context: KernelContext[
        Components.read_write[Counter, Tag](), Resources.read_write[Visits]()
    ],
):
    """Records selected rows carrying both counter and tag components.

    Args:
        context: Selected counter-and-tag rows and the visit resource.
    """
    ref visits = context.resources.get[Visits]()
    for _ in context:
        visits.value += 1


def count_selected_capture(
    context: KernelContext[
        Components.read_write[Counter](), captures=selected_cpu_bindings
    ],
):
    """Counts selected rows through an explicit mutable binding.

    Args:
        context: Selected counter rows and the bound count.
    """
    for _ in context:
        context.capture.get["visits"]() += 1


def test_selection_move_release_and_empty_lifecycle() raises:
    """A move transfers one guard and explicit release unlocks the world.

    Raises:
        Error: If acquiring the test guard or an assertion fails.
    """
    var world = World[ComponentTypes[Int]]()
    var selection = world._empty_batch()
    assert_true(selection._is_world_locked())
    assert_equal(len(selection), 0)

    var moved = selection^
    assert_true(moved._is_world_locked())
    moved^.release()
    assert_false(world.storage.is_locked())


def test_selection_destruction_releases_once() raises:
    """Destruction releases a nonempty selection's guard exactly once.

    Raises:
        Error: If acquiring the test guard or an assertion fails.
    """
    var world = World[ComponentTypes[Int]]()
    var ranges: List[EntityRange] = [EntityRange(0, 2, 3)]
    var selection = world._empty_batch()
    selection._ranges = ranges^
    assert_equal(len(selection), 3)
    assert_true(selection._is_world_locked())
    _ = selection^
    assert_false(world.storage.is_locked())


def test_failed_selection_mutations_preserve_membership_and_lock() raises:
    """Validation errors preserve the selection for subsequent operations.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var selection = world.add_entities(Counter(1), count=2)
    var raised = False
    try:
        selection.add(Counter(2))
    except:
        raised = True

    assert_true(raised)
    assert_equal(len(selection), 2)
    assert_true(selection._authorizes_structural_change())
    raised = False
    try:
        selection.remove[Tag]()
    except:
        raised = True
    assert_true(raised)
    assert_equal(len(selection), 2)
    raised = False
    try:
        selection.replace[ComponentTypes[Tag]()](Counter(9))
    except:
        raised = True
    assert_true(raised)
    assert_equal(len(selection), 2)
    assert_true(selection._authorizes_structural_change())
    selection.add(Tag(4))
    selection.remove[Tag]()
    selection^.release()
    assert_false(world.storage.is_locked())
    var count = 0
    for row in world.storage.query[Components.read_write[Counter]()]():
        assert_equal(row.get[Counter]().value, 1)
        count += 1
    assert_equal(count, 2)


def test_create_add_replace_remove_chain() raises:
    """Repeated in-place mutations retain exact membership and one lock.

    Raises:
        Error: If an operation or assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var selection = world.add_entities(Counter(1), count=4)
    assert_equal(len(selection), 4)
    selection.add(Tag(7))
    assert_equal(len(selection), 4)
    selection.replace[ComponentTypes[Counter]()](Counter(9))
    assert_equal(len(selection), 4)
    selection.remove[Tag]()
    assert_equal(len(selection), 4)
    selection^.release()

    var count = 0
    for row in world.storage.query[Components.read_write[Counter]()]():
        assert_equal(row.get[Counter]().value, 9)
        assert_false(row.has[Tag]())
        count += 1
    assert_equal(count, 4)


def test_world_filtered_add_returns_only_modified_rows() raises:
    """Filtered world mutations exclude nonmatching and preexisting destination rows.

    Raises:
        Error: If an operation or assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    _ = world.storage.add_entity(Counter(1))
    _ = world.storage.add_entity(Counter(2))
    _ = world.storage.add_entity(Counter(100), Tag(3))
    var selection = world.add[
        Tag, filter=Components.read_write[Counter].exclude[Tag]()
    ](Tag(8))
    assert_equal(len(selection), 2)
    selection^.release()

    var tagged = 0
    for row in world.storage.query[Components.read_write[Counter, Tag]()]():
        if row.get[Counter]().value < 100:
            assert_equal(row.get[Tag]().value, 8)
        tagged += 1
    assert_equal(tagged, 3)


def test_internal_authorization_rejects_wrong_owner_and_conflict() raises:
    """The narrow runtime check rejects another manager and another lock.

    Raises:
        Error: If acquiring locks or assertions fail.
    """
    var first = World[ComponentTypes[Int]]()
    var second = World[ComponentTypes[Int]]()
    var first_lock = first.storage._lock()
    with assert_raises(contains=WorldError.world_is_locked.msg()):
        first.storage._assert_selection_authorized(
            Int(Pointer(to=second.storage._locks)), first_lock
        )
    var other_lock = first.storage._lock()
    with assert_raises(contains=WorldError.world_is_locked.msg()):
        first.storage._assert_selection_authorized(
            Int(Pointer(to=first.storage._locks)), first_lock
        )
    first.storage._unlock(other_lock)
    first.storage._assert_selection_authorized(
        Int(Pointer(to=first.storage._locks)), first_lock
    )
    first.storage._unlock(first_lock)


def test_selected_cpu_execution_is_bounded_reusable_and_filtered() raises:
    """Host kernels visit only selected matching rows across repeated calls.

    Raises:
        Error: If execution or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag], ResourceTypes[Visits]]()
    world.resources.add(Visits(0))
    var untouched = world.storage.add_entity(Counter(50))
    var selection = world.add_entities(Counter(1), count=3)
    selection.run[increment_selected]()
    selection.run[increment_selected]()
    var bound_visits = 0
    selection.run[count_selected_capture](mut_capture["visits"](bound_visits))

    var lexical_visits = 0

    def add_ten(
        kernel_context: KernelContext[Components.read_write[Counter]()],
    ) {mut lexical_visits}:
        """Adds ten through a lexical host closure.

        Args:
            kernel_context: Selected counter rows.
        """
        for entity in kernel_context:
            entity.get[Counter]().value += 10
            lexical_visits += 1

    selection.run(add_ten)
    var before_no_match = lexical_visits
    selection.run[count_selected_tags]()
    assert_equal(lexical_visits, before_no_match)
    selection^.release()

    assert_equal(world.storage.get[Counter](untouched).value, 50)
    assert_equal(world.resources.get[Visits]().value, 6)
    assert_equal(lexical_visits, 3)
    assert_equal(bound_visits, 3)
    var changed = 0
    for row in world.storage.query[Components.read_write[Counter]()]():
        if row.get_entity() != untouched:
            assert_equal(row.get[Counter]().value, 13)
            changed += 1
    assert_equal(changed, 3)


def test_disjoint_partial_ranges_preserve_unselected_rows_and_locations() raises:
    """Partial swap-removal mutates only selected IDs and keeps lookups valid.

    Raises:
        Error: If mutation, lookup, or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var entities = List[Entity]()
    for i in range(6):
        entities.append(world.storage.add_entity(Counter(i)))

    var selection = world._empty_batch()
    selection._ranges.append(EntityRange(1, 4, 1))
    selection._ranges.append(EntityRange(1, 1, 1))
    selection.add(Tag(5))
    assert_equal(len(selection), 2)
    selection^.release()

    for i in range(6):
        assert_equal(world.storage.get[Counter](entities[i]).value, i)
        if i == 1 or i == 4:
            assert_equal(world.storage.get[Tag](entities[i]).value, 5)
        else:
            assert_false(world.storage.has[Tag](entities[i]))


def test_selection_deletes_exact_rows_and_retains_lock() raises:
    """Deleting disjoint selected rows preserves unselected heap-owned values.

    Raises:
        Error: If setup, deletion, or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, HeapValues]]()
    var entities = List[Entity]()
    for i in range(6):
        entities.append(world.storage.add_entity(Counter(i), HeapValues([i])))

    var selected = world._empty_batch()
    var store = world.storage._entity_locations[
        entities[0].get_id()
    ].archetype_index
    selected._ranges.append(EntityRange(store, 4, 1))
    selected._ranges.append(EntityRange(store, 1, 2))

    var other = world._empty_batch()
    with assert_raises():
        selected.remove_entities()
    assert_equal(len(selected), 3)
    assert_equal(len(world), 6)
    other^.release()

    selected.remove_entities()
    selected.remove_entities()
    assert_equal(len(selected), 0)
    assert_true(selected._is_world_locked())
    selected^.release()
    assert_false(world.storage.is_locked())
    assert_equal(len(world), 3)
    for i in range(6):
        if i == 1 or i == 2 or i == 4:
            assert_false(world.storage.is_alive(entities[i]))
        else:
            assert_equal(
                world.storage.get[HeapValues](entities[i]).values[0], i
            )

    for _ in range(3):
        var recycled = world.storage.add_entity(Counter(10), HeapValues([10]))
        assert_true(recycled.get_id() <= 6)
    for i in [1, 2, 4]:
        assert_false(world.storage.is_alive(entities[i]))


def test_scoped_batch_deletion_retains_its_owner_guard() raises:
    """A scoped batch can delete its rows once the competing query ends.

    Raises:
        Error: If setup, deletion, or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    var survivor = world.add_entity(Counter(8))

    with world.add_entities(Counter(3), count=2) as selected:
        var query = world.query[Components.read[Counter]()]()
        with assert_raises():
            selected.remove_entities()
        assert_equal(len(query), 3)
        assert_equal(len(selected), 2)
        _ = query^

        selected.remove_entities()
        assert_equal(len(selected), 0)
        assert_true(selected._is_world_locked())

    assert_false(world.storage.is_locked())
    assert_equal(len(world), 1)
    assert_equal(world.storage.get[Counter](survivor).value, 8)


def test_exited_batch_cannot_use_a_later_query_guard() raises:
    """An exited batch cannot delete rows while a later query is live.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    var batch = world.add_entities(Counter(3), count=2)
    batch.__exit__()

    var query = world.query[Components.read[Counter]()]()
    with assert_raises(
        contains="Entity batch has released its structural lock"
    ):
        batch.remove_entities()
    assert_equal(len(query), 2)
    assert_equal(len(world), 2)


def test_world_creates_and_deletes_single_entities() raises:
    """World single-entity operations preserve ownership and lock checks.

    Raises:
        Error: If setup, mutation, or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, HeapValues]]()
    var empty = world.add_entity()
    var populated = world.add_entity(Counter(3), HeapValues([7]))
    assert_equal(world.storage.get[Counter](populated).value, 3)
    assert_equal(world.storage.get[HeapValues](populated).values[0], 7)

    with world.add_entities(count=0):
        with assert_raises():
            _ = world.add_entity(Counter(4))
        with assert_raises():
            world.remove_entity(populated)
    assert_equal(len(world), 2)
    assert_true(world.storage.is_alive(populated))

    world.remove_entity(populated)
    var recycled = world.add_entity()
    assert_equal(recycled.get_id(), populated.get_id())
    with assert_raises():
        world.remove_entity(populated)
    assert_true(world.storage.is_alive(recycled))
    world.remove_entity(empty)
    assert_equal(len(world), 1)


def test_world_deletes_filtered_entities() raises:
    """Filtered world deletion respects component exclusions and active locks.

    Raises:
        Error: If setup, deletion, or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var deleted = world.storage.add_entity(Counter(0))
    var kept = world.storage.add_entity(Counter(1), Tag(1))
    comptime filter = Components.read[Counter].exclude[Tag]()
    with world.add_entities(Counter(2), count=2) as selected:
        with assert_raises():
            world.remove_entities[filter]()
        selected.remove_entities()
        assert_equal(len(selected), 0)
    world.remove_entities[filter]()
    assert_false(world.storage.is_alive(deleted))
    assert_true(world.storage.is_alive(kept))
    assert_equal(len(world), 1)


def test_overlapping_selection_ranges_fail_before_mutation() raises:
    """Rejects overlapping out-of-order ranges without changing entities.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var entities = List[Entity]()
    for i in range(6):
        entities.append(world.storage.add_entity(Counter(i)))

    var selection = world._empty_batch()
    selection._ranges.append(EntityRange(1, 2, 2))
    selection._ranges.append(EntityRange(1, 1, 2))
    with assert_raises():
        selection.add(Tag(5))
    with assert_raises():
        selection.remove_entities()
    assert_equal(len(selection), 4)
    assert_equal(len(world), 6)
    assert_true(selection._authorizes_structural_change())
    selection^.release()
    for entity in entities:
        assert_false(world.storage.has[Tag](entity))


def test_selected_mutation_preserves_heap_owned_components() raises:
    """Partial mutation moves heap-owning values without aliasing or loss.

    Raises:
        Error: If mutation, lookup, or an assertion fails.
    """
    var world = World[ComponentTypes[HeapValues, Tag]]()
    var first = world.storage.add_entity(HeapValues([1, 2]))
    var second = world.storage.add_entity(HeapValues([3, 4]))
    var third = world.storage.add_entity(HeapValues([5, 6]))

    var selection = world._empty_batch()
    selection._ranges.append(EntityRange(1, 1, 1))
    selection.add(Tag(9))
    selection^.release()

    assert_equal(world.storage.get[HeapValues](first).values[1], 2)
    assert_equal(world.storage.get[HeapValues](second).values[1], 4)
    assert_equal(world.storage.get[HeapValues](third).values[1], 6)
    assert_false(world.storage.has[Tag](first))
    assert_equal(world.storage.get[Tag](second).value, 9)
    assert_false(world.storage.has[Tag](third))


def test_world_replace_across_archetypes_and_empty_results() raises:
    """World replacement spans archetypes and an empty batch stays locked.

    Raises:
        Error: If mutation or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var first = world.storage.add_entity(Counter(1))
    var second = world.storage.add_entity(Counter(2), Tag(2))
    var replaced = world.replace[
        ComponentTypes[Counter](),
        matching=Components.read_write[Counter](),
    ](Counter(7))
    assert_equal(len(replaced), 2)
    replaced.replace[
        ComponentTypes[Counter](),
        matching=Components.read_write[Tag](),
    ](Counter(8))
    assert_equal(len(replaced), 1)
    replaced.remove[Tag, filter=Components.read_write[Tag].exclude[Counter]()]()
    assert_equal(len(replaced), 0)
    assert_true(replaced._is_world_locked())
    replaced^.release()
    assert_equal(world.storage.get[Counter](first).value, 7)
    assert_equal(world.storage.get[Counter](second).value, 8)


def test_selection_context_manager() raises:
    """Scoped selections retain one guard and release it on normal exit.

    Raises:
        Error: If selection creation or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag], ResourceTypes[Visits]]()
    world.resources.add(Visits(0))
    with world.add_entities(Counter(1), count=3) as selection:
        assert_true(selection._authorizes_structural_change())
        selection.run[increment_selected]()
        selection.add(Tag(7))
        selection.run[increment_selected]()
        assert_true(selection._authorizes_structural_change())
    assert_false(world.storage.is_locked())
    assert_equal(world.resources.get[Visits]().value, 6)


def test_selection_runs_after_mutations_without_resources() raises:
    """A selection executes a plain kernel after each component change.

    Raises:
        Error: If a mutation, kernel run, or assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    var selection = world.add_entities(Counter(1), count=2)
    selection.add(Tag(7))
    selection.run[increment_selected_without_resources]()
    selection.remove[Tag]()
    selection.run[increment_selected_without_resources]()
    selection.replace[ComponentTypes[Counter]()](Counter(10))
    selection.run[increment_selected_without_resources]()
    selection^.release()
    assert_false(world.storage.is_locked())
    var count = 0
    for entity in world.storage.query[Components.read_write[Counter]()]():
        assert_equal(entity.get[Counter]().value, 11)
        count += 1
    assert_equal(count, 2)


def test_scoped_selection_runs_after_adding_component() raises:
    """A scoped selection runs a resource-free kernel after adding a component.

    Raises:
        Error: If a mutation, kernel run, or assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag]]()
    with world.add_entities(Counter(1), count=2) as selection:
        selection.add(Tag(7))
        selection.run[increment_selected_without_resources]()
        selection.run[increment_selected_without_resources]()
    assert_false(world.storage.is_locked())
    var count = 0
    for entity in world.storage.query[Components.read_write[Counter, Tag]()]():
        assert_equal(entity.get[Counter]().value, 3)
        assert_equal(entity.get[Tag]().value, 7)
        count += 1
    assert_equal(count, 2)


def test_scoped_selection_propagates_kernel_error_after_add() raises:
    """A missing kernel resource propagates and releases the scoped lock.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter, Tag], ResourceTypes[Visits]]()
    var caught = False
    try:
        with world.add_entities(Counter(1), count=2) as selection:
            selection.add(Tag(7))
            selection.run[increment_selected]()
    except:
        caught = True
    assert_true(caught)
    assert_false(world.storage.is_locked())


def test_selection_context_manager_error() raises:
    """A scoped selection releases its guard and propagates a body error.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    var pending = world.add_entities(Counter(1), count=2)
    with assert_raises(contains="selection scope failure"):
        with pending^ as selection:
            assert_equal(len(selection), 2)
            raise Error("selection scope failure")
    assert_false(world.storage.is_locked())
    _ = world.storage.add_entity(Counter(2))


def test_selection_context_manager_failed_mutation() raises:
    """A mutation failure propagating out of a scope releases its guard.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    var caught = False
    try:
        with world.add_entities(Counter(1), count=2) as selection:
            selection.add(Counter(2))
    except:
        caught = True
    assert_true(caught)
    assert_false(world.storage.is_locked())
    _ = world.storage.add_entity(Counter(3))


def test_world_mutation_failure_releases_temporary_batch() raises:
    """Failed world mutations release their locally owned guard.

    Raises:
        Error: If setup or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    _ = world.storage.add_entity(Counter(1))
    var caught = False
    try:
        _ = world.add[Counter, filter=Components.read_write[Counter]()](
            Counter(2)
        )
    except:
        caught = True
    assert_true(caught)
    assert_false(world.storage.is_locked())
    _ = world.storage.add_entity(Counter(3))


def _return_from_selection_scope(
    mut world: World[ComponentTypes[Counter]],
) raises -> Int:
    """Returns early from a scope owning an empty selection.

    Args:
        world: World borrowed for the selection.

    Raises:
        Error: If selection creation fails.

    Returns:
        The empty selection's length.
    """
    var pending = world.add_entities(Counter(1), count=0)
    with pending^ as selection:
        return len(selection)


def test_selection_context_manager_early_return() raises:
    """Entering an existing empty selection and returning releases its lock.

    Raises:
        Error: If selection creation or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    assert_equal(_return_from_selection_scope(world), 0)
    assert_false(world.storage.is_locked())
    _ = world.storage.add_entity(Counter(2))


def test_selection_context_manager_without_binding_and_break() raises:
    """Unbound empty scopes and loop exits release the guard.

    Raises:
        Error: If selection creation or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    with world.add_entities(Counter(0), count=0):
        pass
    assert_false(world.storage.is_locked())
    for _ in range(2):
        with world.add_entities(Counter(1), count=1) as selection:
            assert_true(selection._authorizes_structural_change())
            break
    assert_false(world.storage.is_locked())
    assert_equal(len(world), 1)


def test_selection_context_manager_retains_guard_after_release() raises:
    """Releasing the scoped view does not unlock its still-active manager.

    Raises:
        Error: If selection creation or an assertion fails.
    """
    var world = World[ComponentTypes[Counter]]()
    with world.add_entities(Counter(1), count=1) as selection:
        # Inspect the internal guard after consuming the borrowed view. This
        # unsafe pointer is used only inside its owner's lexical scope.
        var world_pointer = selection._world.as_unsafe_any_origin()
        selection^.release()
        assert_true(world_pointer[].storage.is_locked())
    assert_false(world.storage.is_locked())


def main() raises:
    """Runs entity-selection tests.

    Raises:
        Error: If any discovered test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
