# MOJO_BUILD_ARGS: -g1

"""Shared host execution preserves exact ranges and invocation-wide bindings."""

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
    EntityRange,
    Components,
    KernelContext,
    ResourceType,
    Resources,
    World,
)
from larecs.host_storage import HostStorage
from larecs.experimental import (
    Captures,
    MutCapture,
    ReadCapture,
    mut_capture,
    read_capture,
)


@fieldwise_init
struct History(ResourceType):
    """Heap-backed resource recording range lengths and visited values."""

    var lengths: List[Int]
    var values: List[Int32]


comptime slots = Captures[
    ReadCapture["increment", Int32], MutCapture["total", Int32]
]()
"""Increment and running total shared across all execution ranges."""


comptime cpu_filter = Components.read_write[Int32]()
"""Component access shared by the ordinary and selected range checks."""


def update_rows(
    rows: KernelContext[cpu_filter, Resources.read_write[History](), slots]
):
    """Updates a range and records its values through shared host bindings.

    Args:
        rows: One matching range with resources and explicit captures.
    """
    ref history = rows.resources.get[History]()
    history.lengths.append(Int(rows.length))
    for row in rows:
        row.set(row.get[Int32]() + rows.capture.get["increment"]())
        rows.capture.get["total"]() += row.get[Int32]()
        history.values.append(row.get[Int32]())


def _check_ranges[selected: Bool, closure: Bool]() raises:
    """Checks all host entry points against independently expected membership.

    Parameters:
        selected: Whether to run bounded disjoint selected ranges.
        closure: Whether to invoke a lexical closure or thin kernel.

    Raises:
        Error: If setup, execution, or verification fails.
    """
    var world = World[
        ComponentTypes[Int32, Float32, UInt8], ResourceTypes[History]
    ]()
    world.resources.add(History(List[Int](), List[Int32]()))
    var entities = List[Entity]()
    for i in range(6):
        entities.append(world.storage.add_entity(Int32(10 + i)))
    for i in range(3):
        entities.append(world.storage.add_entity(Int32(20 + i), Float32(0)))
    _ = world.storage.add_entity(Float32(0))
    # Keep an empty matching archetype to check that no zero-length call occurs.
    var removed = world.storage.add_entity(Int32(99), UInt8(0))
    world.storage.remove_entity(removed)
    var increment = Int32(2)
    var total = Int32(0)
    var lexical_calls = 0

    def update_closure(
        rows: KernelContext[cpu_filter, Resources.read_write[History](), slots]
    ) {mut lexical_calls}:
        """Checks lexical captures alongside explicit captures and resources.

        Args:
            rows: One matching host range.
        """
        lexical_calls += 1
        update_rows(rows)

    comptime if selected:
        var selection = world._empty_batch()
        var plain_index = world.storage._entity_locations[
            entities[0].get_id()
        ].archetype_index
        var tagged_index = world.storage._entity_locations[
            entities[6].get_id()
        ].archetype_index
        selection._ranges.append(EntityRange(plain_index, 1, 2))
        selection._ranges.append(EntityRange(plain_index, 5, 1))
        selection._ranges.append(EntityRange(tagged_index, 1, 1))
        selection._ranges.append(EntityRange(plain_index, 0, 0))
        for _ in range(2):
            comptime if closure:
                selection.run(
                    update_closure,
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
            else:
                selection.run[update_rows](
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
        assert_equal(len(selection), 4)
        assert_true(selection._is_world_locked())
        selection^.release()
    else:
        for _ in range(2):
            comptime if closure:
                world.run(
                    update_closure,
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
            else:
                world.run[update_rows](
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )

    assert_false(world.storage.is_locked())
    var expected_visits = 0
    var expected_total = Int32(0)
    for i in range(9):
        var eligible = True
        comptime if selected:
            eligible = eligible and (i == 1 or i == 2 or i == 5 or i == 7)
        var initial = Int32(10 + i if i < 6 else 20 + i - 6)
        assert_equal(
            world.storage.get[Int32](entities[i]),
            initial + Int32(4 if eligible else 0),
        )
        if eligible:
            expected_visits += 2
            expected_total += initial * 2 + 6
    assert_equal(total, expected_total)
    assert_equal(increment, 2)
    ref history = world.resources.get[History]()
    assert_equal(len(history.values), expected_visits)
    var expected_ranges = 2
    comptime if selected:
        expected_ranges += 1
    assert_equal(len(history.lengths), expected_ranges * 2)
    for length in history.lengths:
        assert_true(length > 0)
    comptime if closure:
        assert_equal(lexical_calls, expected_ranges * 2)


def test_cpu_ranges_and_bindings() raises:
    """All four host forms preserve disjoint membership and shared bindings.

    Raises:
        Error: If a range, binding, or filter contract is violated.
    """
    comptime for selected in range(2):
        comptime for closure in range(2):
            _check_ranges[Bool(selected), Bool(closure)]()


def _check_empty[closure: Bool, selected: Bool]() raises:
    """Validates missing resources even when no range matches.

    Parameters:
        closure: Whether to use the value-taking host overload.
        selected: Whether to execute through an empty selection.

    Raises:
        Error: If an empty match invokes a kernel or skips resource validation.
    """
    var world = World[ComponentTypes[Int32], ResourceTypes[History]]()
    var calls = 0

    def empty_kernel(
        rows: KernelContext[
            Components.read_write[Int32](),
            Resources.read_write[History](),
            slots,
        ]
    ) {mut calls}:
        """Records unexpected invocation on an empty match.

        Args:
            rows: Empty execution context that must never be constructed.
        """
        calls += 1
        update_rows(rows)

    var increment = Int32(2)
    var total = Int32(17)
    comptime if selected:
        var selection = world._empty_batch()
        with assert_raises():
            comptime if closure:
                selection.run(
                    empty_kernel,
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
            else:
                selection.run[update_rows](
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
        assert_true(selection._is_world_locked())
        selection._world[].resources.add(History(List[Int](), List[Int32]()))
        comptime if closure:
            selection.run(
                empty_kernel,
                read_capture["increment"](increment),
                mut_capture["total"](total),
            )
        else:
            selection.run[update_rows](
                read_capture["increment"](increment),
                mut_capture["total"](total),
            )
        selection^.release()
    else:
        with assert_raises():
            comptime if closure:
                world.run(
                    empty_kernel,
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
            else:
                world.run[update_rows](
                    read_capture["increment"](increment),
                    mut_capture["total"](total),
                )
        world.resources.add(History(List[Int](), List[Int32]()))
        comptime if closure:
            world.run(
                empty_kernel,
                read_capture["increment"](increment),
                mut_capture["total"](total),
            )
        else:
            world.run[update_rows](
                read_capture["increment"](increment),
                mut_capture["total"](total),
            )
    assert_equal(calls, 0)
    assert_equal(total, 17)
    assert_false(world.storage.is_locked())


def test_empty_cpu_matches_validate_resources() raises:
    """Missing resources fail in both host overloads with empty membership.

    Raises:
        Error: If empty-match validation or lock cleanup fails.
    """
    comptime for selected in range(2):
        comptime for closure in range(2):
            _check_empty[Bool(closure), Bool(selected)]()


def excluded_rows(
    rows: KernelContext[
        Components.read_write[Int32].exclude[Float32](), captures=slots
    ]
):
    """Updates only rows that do not carry the excluded component.

    Args:
        rows: Filtered rows and shared explicit captures.
    """
    for row in rows:
        row.get[Int32]() += rows.capture.get["increment"]()
        rows.capture.get["total"]() += row.get[Int32]()


def _check_filtered[selected: Bool]() raises:
    """Checks exclusion and exclusive filters on both host range sources.

    Parameters:
        selected: Whether to intersect a saved selection with the filters.

    Raises:
        Error: If filtering, execution, or an assertion fails.
    """
    var world = World[ComponentTypes[Int32, Float32]]()
    var plain = world.storage.add_entity(Int32(1))
    var tagged = world.storage.add_entity(Int32(10), Float32(0))
    _ = world.storage.add_entity(Float32(0))
    var increment = Int32(2)
    var total = Int32(0)
    var visits = 0

    def exclusive_rows(
        rows: KernelContext[
            Components.read_write[Int32].exclusive(), captures=slots
        ]
    ) {mut visits}:
        """Updates exactly the Int32-only archetype.

        Args:
            rows: Exclusively filtered rows and explicit captures.
        """
        for row in rows:
            row.get[Int32]() += rows.capture.get["increment"]()
            rows.capture.get["total"]() += row.get[Int32]()
            visits += 1

    comptime if selected:
        var selection = world._select[Components()]()
        selection.run[excluded_rows](
            read_capture["increment"](increment), mut_capture["total"](total)
        )
        selection.run(
            exclusive_rows,
            read_capture["increment"](increment),
            mut_capture["total"](total),
        )
        assert_equal(len(selection), 3)
        selection^.release()
    else:
        world.run[excluded_rows](
            read_capture["increment"](increment), mut_capture["total"](total)
        )
        world.run(
            exclusive_rows,
            read_capture["increment"](increment),
            mut_capture["total"](total),
        )
    assert_equal(world.storage.get[Int32](plain), 5)
    assert_equal(world.storage.get[Int32](tagged), 10)
    assert_equal(total, 8)
    assert_equal(visits, 1)
    assert_false(world.storage.is_locked())


def test_cpu_exclusion_and_exclusive_filters() raises:
    """Ordinary and selected host paths preserve filter intersections.

    Raises:
        Error: If either range source executes an ineligible row.
    """
    _check_filtered[False]()
    _check_filtered[True]()


@fieldwise_init
struct GrowthState(ResourceType):
    """Internal callback probe with an explicitly untracked world pointer."""

    var storage: Pointer[
        HostStorage[
            *World[ComponentTypes[Int32, Float32, UInt8]].component_types
        ],
        MutUntrackedOrigin,
    ]
    var calls: Int
    var grown: Bool
    var failed: Bool


def grow_archetypes(
    rows: KernelContext[
        Components.read_write[Int32](), Resources.read_write[GrowthState]()
    ]
):
    """Exercises storage growth without retaining an archetype-list reference.

    This deliberately uses an internal untracked callback for compatibility
    testing; applications must not structurally mutate a captured world.

    Args:
        rows: Existing matching rows and the internal growth probe.
    """
    ref state = rows.resources.get[GrowthState]()
    state.calls += 1
    if not state.grown:
        state.grown = True
        try:
            ref storage = state.storage[]
            storage._archetypes.reserve(storage._archetypes.capacity() + 1)
            _ = storage.add_entity(Int32(99), Float32(0))
        except:
            state.failed = True
            return
    for row in rows:
        row.get[Int32]() += 1


def _check_archetype_growth[closure: Bool]() raises:
    """Checks a fixed host invocation boundary across archetype-list relocation.

    Parameters:
        closure: Whether to invoke the thin or lexical host overload.

    Raises:
        Error: If setup, traversal, or an assertion fails.
    """
    var world = World[
        ComponentTypes[Int32, Float32, UInt8], ResourceTypes[GrowthState]
    ]()
    var first = world.storage.add_entity(Int32(1))
    var second = world.storage.add_entity(Int32(2), UInt8(0))
    world.resources.add(
        GrowthState(
            Pointer(to=world.storage).unsafe_origin_cast[MutUntrackedOrigin](),
            0,
            False,
            False,
        )
    )
    var lexical_calls = 0

    def grow_closure(
        rows: KernelContext[
            Components.read_write[Int32](), Resources.read_write[GrowthState]()
        ]
    ) {mut lexical_calls}:
        """Exercises the same internal growth callback through a closure.

        Args:
            rows: One initial matching archetype's rows.
        """
        lexical_calls += 1
        grow_archetypes(rows)

    comptime if closure:
        world.run(grow_closure)
    else:
        world.run[grow_archetypes]()
    assert_false(world.resources.get[GrowthState]().failed)
    assert_equal(world.resources.get[GrowthState]().calls, 2)
    assert_equal(world.storage.get[Int32](first), 2)
    assert_equal(world.storage.get[Int32](second), 3)
    for row in world.storage.query[Components.read[Int32, Float32]()]():
        assert_equal(row.get[Int32](), 99)
    comptime if closure:
        assert_equal(lexical_calls, 2)
    assert_false(world.storage.is_locked())


def test_cpu_archetype_boundary_survives_list_relocation() raises:
    """Neither host form retains a stale list pointer or visits appended archetypes.

    Raises:
        Error: If internal callback growth invalidates ordinary host traversal.
    """
    _check_archetype_growth[False]()
    _check_archetype_growth[True]()


comptime functions = __functions_in_module()


def main() raises:
    """Runs the host execution contract tests.

    Raises:
        Error: If a contract test fails.
    """
    TestSuite.discover_tests[functions]().run()
