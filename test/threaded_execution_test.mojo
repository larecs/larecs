# MOJO_BUILD_ARGS: -g1

"""Exact threaded membership, fallback, resources, preparation, and concurrency."""

from std.testing import (
    assert_equal,
    assert_true,
    assert_false,
    assert_raises,
    TestSuite,
)
from std.ffi import external_call
from std.time import perf_counter_ns
from std.subprocess import run
from std.utils import StaticTuple
from larecs import (
    EntityAccessor,
    ExecutionBackend,
    World,
    Scheduler,
    System,
    WorldAccessor,
    KernelContext,
    Components,
    Resources,
    ResourceType,
    Entity,
    EntityRange,
    ThreadedExecutionConfig,
    RowLayoutPolicy,
    RowLayoutMode,
    DevicePassableResource,
    ResourceAdapter,
    ResourceDeviceCache,
    PlainValue,
)
from larecs.bitmask import BitMask


@fieldwise_init
struct Observation(Copyable, Movable):
    """Per-row values expose chunk-local indices and invocation lengths."""

    var value: Int32
    var local: Int32
    var length: Int32


@fieldwise_init
struct Heap(Copyable, Movable):
    """Unaccessed owning components must not prohibit threading."""

    var values: List[Int32]


@fieldwise_init
struct Step(ResourceType):
    """Small ordinary read-only resource."""

    var value: Int32


@fieldwise_init
struct SamplesView(TrivialRegisterPassable):
    """Immutable pointer to host-owned samples shared across all jobs."""

    var samples: Pointer[Int32, ImmUntrackedOrigin]


@fieldwise_init
struct Samples(DevicePassableResource):
    """Instrumented source, with caller-only binding diagnostics."""

    comptime Adapter = SamplesAdapter
    var values: List[Int32]
    var binds: Pointer[Int, MutUntrackedOrigin]
    var fail: Bool


struct SamplesAdapter(ResourceAdapter):
    """Binds once on the caller; workers only read immutable sample memory."""

    comptime Source = Samples
    comptime View[mut: Bool] = SamplesView

    @staticmethod
    def validate(source: Self.Source) raises:
        """Requires one sample before any descriptor is prepared.

        Args:
            source: Current owning source.

        Raises:
            Error: If sample storage is empty.
        """
        if len(source.values) == 0:
            raise Error("missing sample")

    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
        """Records caller preparation and borrows stable samples.

        Args:
            source: Leased sample owner and preparation diagnostics.

        Raises:
            Error: If the source requests a preparation failure.

        Returns:
            Shared read-only sample descriptor.
        """
        source.binds[] += 1
        if source.fail:
            raise Error("injected host binding failure")
        return {
            Pointer[Int32, ImmUntrackedOrigin](
                unsafe_from_address=Int(source.values.unsafe_ptr())
            )
        }

    @staticmethod
    def prepare_device(
        source: Self.Source, mut cache: ResourceDeviceCache
    ) raises -> Self.View[False]:
        """Rejects device preparation in this host-only test adapter.

        Args:
            source: Current source.
            cache: Device allocation cache.

        Raises:
            Error: Always, because this test has no device implementation.

        Returns:
            No descriptor is produced.
        """
        raise Error("host-only test adapter")


comptime access = Components.read_write[Observation].exclude[Float32]()
comptime reads = Resources.read[Step, Samples]()


def observe(rows: KernelContext[access, reads]):
    """Records local chunk boundaries while updating each eligible row.

    Args:
        rows: Exact disjoint range and shared read-only bindings.
    """
    var increment = (
        rows.resources.get[Step]().value
        + rows.resources.get[Samples]().samples[]
    )
    var local = Int32(0)
    for row in rows:
        ref value = row.get[Observation]()
        value.value += increment
        value.local = local
        value.length = rows.length
        local += 1


def _check_ranges[
    selected: Bool, threaded: Bool
](workers: Int, cutoff: Int) raises:
    """Checks once-only writes, filters, tails, and chunk/fallback granularity.

    Parameters:
        selected: Execute disjoint saved ranges with unselected gaps.
        threaded: Explicitly select the new engine or the sequential control.

    Args:
        workers: Configured worker-task budget.
        cutoff: Configured matched-row cutoff.

    Raises:
        Error: If setup or exact per-row validation fails.
    """
    var config = ThreadedExecutionConfig(
        workers=workers, min_parallel_rows=cutoff
    )
    var world = World[Observation, Float32, Heap]()
    var binds = 0
    world.resources.add(Step(2))
    world.resources.add(
        Samples(
            [Int32(3)],
            Pointer[Int, MutUntrackedOrigin](
                unsafe_from_address=Int(Pointer(to=binds))
            ),
            False,
        )
    )
    var entities = List[Entity]()
    for i in range(67):
        entities.append(world.storage.add_entity(Observation(Int32(i), -1, -1)))
    for i in range(5):
        entities.append(
            world.storage.add_entity(
                Observation(Int32(i + 67), -1, -1), Heap([Int32(i)])
            )
        )
    var excluded = world.storage.add_entity(
        Observation(999, -1, -1), Float32(0)
    )
    var total = 72
    comptime if selected:
        total = 20
        var selection = world._empty_batch()
        var index = world.storage._entity_locations[
            entities[0].get_id()
        ].archetype_index
        selection._ranges.append(EntityRange(index, 3, 17))
        selection._ranges.append(EntityRange(index, 31, 3))
        selection._ranges.append(EntityRange(index, 0, 0))
        for _ in range(2):
            selection.run[
                observe,
                backend=(
                    ExecutionBackend.HOST_THREADED if threaded else ExecutionBackend.HOST
                ),
            ](execution_config=config)
        assert_true(selection._is_world_locked())
        selection^.release()
    else:
        for _ in range(2):
            world.run[
                observe,
                backend=(
                    ExecutionBackend.HOST_THREADED if threaded else ExecutionBackend.HOST
                ),
            ](execution_config=config)
    assert_equal(binds, 2)
    assert_false(world.storage.is_locked())
    assert_false(world._execution_active)
    var parallel = threaded and workers > 1 and total >= cutoff
    var chunk = max(1, total // (workers * 4) + Int(total % (workers * 4) != 0))
    for i in range(72):
        var eligible = True
        var first = 0 if i < 67 else 67
        var count = 67 if i < 67 else 5
        comptime if selected:
            eligible = (i >= 3 and i < 20) or (i >= 31 and i < 34)
            first = 3 if i < 20 else 31
            count = 17 if i < 20 else 3
        ref value = world.storage.get[Observation](entities[i])
        assert_equal(value.value, Int32(i + (10 if eligible else 0)))
        if eligible:
            var local = i - first
            var length = count
            if parallel:
                length = min(chunk, count - (local // chunk) * chunk)
                local = local % chunk
            assert_equal(value.local, Int32(local))
            assert_equal(value.length, Int32(length))
        else:
            assert_equal(value.local, -1)
    assert_equal(world.storage.get[Observation](excluded).value, 999)
    assert_equal(world.resources.get[Samples]().values[0], 3)


def test_ranges_resources_and_fallback() raises:
    """Checks exact selections and ordinary dispatch at 1/2/4 worker tasks.

    Raises:
        Error: If threaded or sequential range semantics differ from the contract.
    """
    for workers in [1, 2, 4]:
        for cutoff in [0, 1000]:
            _check_ranges[False, True](workers, cutoff)
            _check_ranges[True, True](workers, cutoff)
        _check_ranges[False, False](workers, 0)
        _check_ranges[True, False](workers, 0)


def test_invalid_settings() raises:
    """Rejects invalid bounds and multiplication overflow.

    Raises:
        Error: If any invalid configuration is accepted.
    """
    for workers in [0, -1]:
        with assert_raises():
            _ = ThreadedExecutionConfig(workers=workers)
    with assert_raises():
        _ = ThreadedExecutionConfig(workers=2, chunks_per_worker=0)
    with assert_raises():
        _ = ThreadedExecutionConfig(workers=2, min_parallel_rows=-1)
    with assert_raises():
        _ = ThreadedExecutionConfig(workers=Int(Int64.max), chunks_per_worker=2)
    assert_equal(ThreadedExecutionConfig().workers(), 1)


def test_preparation_failure_and_empty_validation() raises:
    """Missing sources and failed binding leave rows untouched and guards released.

    Raises:
        Error: If preparation executes rows, skips validation, or leaks a guard.
    """
    var world = World[Observation, Float32]()
    var config = ThreadedExecutionConfig(workers=4, min_parallel_rows=0)
    with assert_raises():
        world.run[observe, backend=ExecutionBackend.HOST_THREADED](
            execution_config=config
        )
    var entity = world.storage.add_entity(Observation(7, -1, -1))
    var binds = 0
    world.resources.add(Step(2))
    world.resources.add(
        Samples(
            [Int32(3)],
            Pointer[Int, MutUntrackedOrigin](
                unsafe_from_address=Int(Pointer(to=binds))
            ),
            True,
        )
    )
    with assert_raises():
        world.run[observe, backend=ExecutionBackend.HOST_THREADED](
            execution_config=config
        )
    assert_equal(world.storage.get[Observation](entity).value, 7)
    assert_false(world.storage.is_locked())
    assert_false(world._execution_active)
    world.resources.get[Samples]().fail = False
    world.run[observe, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    assert_equal(world.storage.get[Observation](entity).value, 12)


def empty_kernel(rows: KernelContext[Components.read_write[Int32]()]):
    """Fails if an empty match incorrectly invokes a kernel.

    Args:
        rows: Invalid empty invocation that must never be constructed.
    """
    from std.os import abort

    abort("Empty matches must not invoke kernels")


def test_empty_matches_and_single_job() raises:
    """Handles zero jobs and clamps a large worker budget to a single job.

    Raises:
        Error: If empty execution invokes a kernel or a single row is missed.
    """
    var world = World[Int32]()
    var config = ThreadedExecutionConfig(workers=128, min_parallel_rows=0)
    world.run[empty_kernel, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    var selection = world._empty_batch()
    selection.run[empty_kernel, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    selection^.release()
    var entity = world.storage.add_entity(Int32(4))
    world.run[increment, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    assert_equal(world.storage.get[Int32](entity), 5)


def check_range_preparation[backend: ExecutionBackend]() raises:
    """Invalid or overlapping ranges cannot partially execute valid rows.

    Parameters:
        backend: The backend that must reject the ranges.

    Raises:
        Error: If preparation partially executes or retains invocation guards.
    """
    var world = World[Int32]()
    var entity = world.storage.add_entity(Int32(7))
    var config = ThreadedExecutionConfig(workers=4, min_parallel_rows=0)
    var selection = world._empty_batch()
    var index = world.storage._entity_locations[entity.get_id()].archetype_index
    selection._ranges.append(EntityRange(index, 0, 1))
    selection._ranges.append(EntityRange(index, 1, 1))
    with assert_raises(contains="Entity range is outside its archetype"):
        selection.run[increment, backend=backend](execution_config=config)
    assert_equal(world.storage.get[Int32](entity), 7)
    selection._ranges[1] = EntityRange(index, 0, 1)
    with assert_raises(contains="Entity ranges overlap"):
        selection.run[increment, backend=backend](execution_config=config)
    assert_equal(world.storage.get[Int32](entity), 7)
    assert_false(world._execution_active)
    selection^.release()
    assert_false(world.storage.is_locked())


def test_range_preparation_is_transactional() raises:
    """Host backends reject invalid ranges before they run a kernel.

    Raises:
        Error: If a backend accepts an invalid range or runs partially.
    """
    check_range_preparation[ExecutionBackend.HOST]()
    check_range_preparation[ExecutionBackend.HOST_THREADED]()


@fieldwise_init
struct Policy[layout_mode: RowLayoutMode = RowLayoutMode.ORDERING](
    RowLayoutPolicy
):
    """Groups rows by their integer component modulo three."""

    comptime mode = Self.layout_mode
    comptime Accessor = EntityAccessor[Components.read[Int32]()]

    def row_layout_key(self, row: Self.Accessor) raises -> UInt64:
        """Returns a bounded cluster key.

        Args:
            row: Read-only policy inputs.

        Returns:
            Input modulo three.
        """
        return UInt64(row.get[Int32]() % 3)


def increment(rows: KernelContext[Components.read_write[Int32]()]):
    """Updates policy input to exercise caller-side row layout invalidation.

    Args:
        rows: One disjoint prepared range.
    """
    for row in rows:
        row.get[Int32]() += 1


def test_partition_staging_and_cluster_selection() raises:
    """Visits partition/staging rows once, repairs keys, and respects exact clusters.

    Raises:
        Error: If spatial maintenance, membership, or row values are incorrect.
    """
    var world = World[Int32]()
    var entities = List[Entity]()
    for i in range(97):
        entities.append(world.storage.add_entity(Int32(i)))
    world.register_row_layout[Components.read[Int32]()](
        Policy[RowLayoutMode.GROUPING]()
    )
    world.maintain_row_layout()
    entities.append(world.storage.add_entity(Int32(97)))
    var config = ThreadedExecutionConfig(workers=4, min_parallel_rows=0)
    world.run[increment, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    for i in range(98):
        assert_equal(world.storage.get[Int32](entities[i]), Int32(i + 1))
    world.maintain_row_layout()
    var selection = world.select_cluster(UInt64(1))
    selection.run[increment, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    selection^.release()
    for i in range(98):
        assert_equal(
            world.storage.get[Int32](entities[i]),
            Int32(i + 1 + Int((i + 1) % 3 == 1)),
        )
    world.maintain_row_layout()


def test_failed_context_preparation_preserves_spatial_state() raises:
    """A later column-lookup failure must not dirty an earlier prepared store.

    Raises:
        Error: If preparation writes rows, invalidates spatial state, or leaks locks.
    """
    var world = World[Int32, Float32]()
    _ = world.storage.add_entity(Int32(1))
    var damaged = world.storage.add_entity(Int32(2), Float32(0))
    world.register_row_layout[Components.read[Int32]()](Policy())
    world.maintain_row_layout()
    var index = world.storage._entity_locations[
        damaged.get_id()
    ].archetype_index
    var saved_mask = world.storage._archetypes[
        index
    ]._storage._active_component_mask.copy()
    var config = ThreadedExecutionConfig(workers=4, min_parallel_rows=0)
    try:
        # Inject inconsistent column metadata to fail after the first world.
        world.storage._archetypes[
            index
        ]._storage._active_component_mask = BitMask()
        with assert_raises():
            world.run[increment, backend=ExecutionBackend.HOST_THREADED](
                execution_config=config
            )
    finally:
        world.storage._archetypes[
            index
        ]._storage._active_component_mask = saved_mask
    assert_false(world.storage._row_layout_full)
    assert_equal(len(world.storage._row_layout_dirty), 0)
    assert_false(world.storage.is_locked())
    assert_false(world._execution_active)
    var total = Int32(0)
    for row in world.storage.query[Components.read[Int32]()]():
        total += row.get[Int32]()
    assert_equal(total, 3)


def test_public_batch_selections() raises:
    """Creation and component-mutation selections exclude preexisting rows.

    Raises:
        Error: If public selections visit unrelated rows or lose their lock.
    """
    for cutoff in [0, 1000]:
        var world = World[Int32, Float32]()
        var existing = world.storage.add_entity(Int32(100))
        var tagged = world.storage.add_entity(Int32(200), Float32(0))
        var config = ThreadedExecutionConfig(
            workers=4, min_parallel_rows=cutoff
        )
        var created = world.add_entities(Int32(1), count=67)
        created.run[increment, backend=ExecutionBackend.HOST_THREADED](
            execution_config=config
        )
        assert_equal(len(created), 67)
        created^.release()
        var modified = world.add[
            Float32, filter=Components.read[Int32].exclude[Float32]()
        ](Float32(1))
        assert_equal(len(modified), 68)
        modified.run[increment, backend=ExecutionBackend.HOST_THREADED](
            execution_config=config
        )
        modified^.release()
        assert_false(world.storage.is_locked())
        assert_equal(world.storage.get[Int32](existing), 101)
        assert_equal(world.storage.get[Int32](tagged), 200)
        var count = 0
        for row in world.storage.query[Components.read[Int32]()]():
            var value = row.get[Int32]()
            if value != 101 and value != 200:
                assert_equal(value, 3)
                count += 1
        assert_equal(count, 67)


@fieldwise_init
struct ConcurrencyWindow(ResourceType):
    """Bounded retry duration for read-only concurrency-test instrumentation."""

    var nanoseconds: Int


@fieldwise_init
struct Interval(Copyable, Movable):
    """One chunk's thread identity and measured execution interval."""

    var thread: UInt64
    var start: Int
    var end: Int


def overlap_kernel(
    rows: KernelContext[
        Components.read_write[Interval](), Resources.read[ConcurrencyWindow]()
    ]
):
    """Records overlapping execution without mutable shared bindings or a barrier.

    Args:
        rows: Disjoint row receiving this invocation's timing diagnostics.
    """
    var thread = external_call["pthread_self", UInt64]()
    var start = Int(perf_counter_ns())
    while (
        Int(perf_counter_ns()) - start
        < rows.resources.get[ConcurrencyWindow]().nanoseconds
    ):
        pass
    var end = Int(perf_counter_ns())
    for row in rows:
        row.set(Interval(thread, start, end))


def test_actual_concurrency() raises:
    """Requires actual overlap, with bounded adaptive retries on multicore hosts.

    Raises:
        Error: If CPU capacity cannot be probed or all jobs execute serially.
    """
    # Like the test runner, this probe runs from the repository root.
    var available = Int(run("python test/utils/available_cpu_count.py"))
    if available < 2:
        print(
            "SKIP: actual threaded overlap requires at least two available CPUs"
        )
        return
    var world = World[Interval]()
    _ = world.storage.add_entities(Interval(0, 0, 0), count=4)
    world.resources.add(ConcurrencyWindow(2_000_000))
    var config = ThreadedExecutionConfig(
        workers=min(4, available), chunks_per_worker=1, min_parallel_rows=0
    )
    var overlap = False
    for attempt in range(6):
        world.resources.get[ConcurrencyWindow]().nanoseconds = (
            2_000_000 << attempt
        )
        world.run[overlap_kernel, backend=ExecutionBackend.HOST_THREADED](
            execution_config=config
        )
        var intervals = List[Interval]()
        for row in world.storage.query[Components.read[Interval]()]():
            intervals.append(row.get[Interval]().copy())
        for i in range(4):
            for j in range(i):
                if intervals[i].thread != intervals[j].thread and max(
                    intervals[i].start, intervals[j].start
                ) < min(intervals[i].end, intervals[j].end):
                    overlap = True
        if overlap:
            break
    assert_true(overlap)


@fieldwise_init
struct Directions(Copyable, Movable, PlainValue):
    """Scalar array field that reflection cannot inspect, declared plain."""

    var values: StaticTuple[Float32, 4]


@fieldwise_init
struct DirectionRow(Copyable, Movable):
    """Nested declared field inside an otherwise reflected component."""

    var height: Float32
    var directions: Directions


def fill_directions(rows: KernelContext[Components.read_write[DirectionRow]()]):
    """Writes every array element from the row's own height.

    Args:
        rows: Disjoint host range with chunk-local indices.
    """
    for row in rows:
        ref value = row.get[DirectionRow]()
        comptime for i in range(4):
            value.directions.values[i] = value.height * Float32(i + 1)


def test_declared_plain_array_component() raises:
    """Runs a component with a declared `StaticTuple` field in parallel chunks.

    Raises:
        Error: If any chunk misses a row or element.
    """
    var world = World[DirectionRow]()
    var entities = List[Entity]()
    for i in range(257):
        entities.append(
            world.storage.add_entity(
                DirectionRow(Float32(i), Directions(StaticTuple[Float32, 4](0)))
            )
        )
    var config = ThreadedExecutionConfig(workers=4, min_parallel_rows=0)
    world.run[fill_directions, backend=ExecutionBackend.HOST_THREADED](
        execution_config=config
    )
    for i in range(len(entities)):
        ref value = world.storage.get[DirectionRow](entities[i])
        comptime for j in range(4):
            assert_equal(value.directions.values[j], Float32(i * (j + 1)))


def record_chunk_length[
    accumulate: Bool = False
](rows: KernelContext[Components.read_write[Int32]()]):
    """Records the length of the kernel's chunk in each row.

    Parameters:
        accumulate: Add the length to the current value when true.

    Args:
        rows: The chunk assigned to this kernel invocation.
    """
    for row in rows:
        comptime if accumulate:
            row.get[Int32]() += rows.length
        else:
            row.get[Int32]() = rows.length


struct RecordChunks(System):
    """Records chunk lengths for both scheduler dispatch paths."""

    def __init__(out self):
        """Creates the stateless recording system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Records chunk lengths for existing rows and a newly selected batch.

        Args:
            context: Scheduler context with the configured worker budget.

        Raises:
            Error: If dispatch or selection preparation fails.
        """
        context.run[
            record_chunk_length[False], backend=ExecutionBackend.HOST_THREADED
        ]()
        with context.add_entities(Int32(0), count=4) as selection:
            selection.run[
                record_chunk_length[False],
                backend=ExecutionBackend.HOST_THREADED,
            ]()
            selection.run[
                record_chunk_length[True],
                backend=ExecutionBackend.HOST_THREADED,
            ](execution_config=ThreadedExecutionConfig(workers=1))
            selection.run[
                record_chunk_length[True],
                backend=ExecutionBackend.HOST_THREADED,
            ]()


def test_scheduler_configures_populated_world() raises:
    """Checks that a batch override applies once and preserves scheduler defaults.

    Raises:
        Error: If either dispatch uses the default chunk size or misses a row.
    """
    var world = World[Int32]()
    _ = world.storage.add_entities(Int32(0), count=8)
    var scheduler = Scheduler[Int32](
        world^,
        execution_config=ThreadedExecutionConfig(
            workers=2, chunks_per_worker=2, min_parallel_rows=0
        ),
    )
    scheduler.add_system(RecordChunks())
    scheduler.update()
    var full_rows = 0
    var selected_rows = 0
    for row in scheduler.world.storage.query[Components.read[Int32]()]():
        var length = row.get[Int32]()
        full_rows += Int(length == 2)
        selected_rows += Int(length == 6)
    assert_equal(full_rows, 8)
    assert_equal(selected_rows, 4)


def test_world_batch_uses_library_threading_defaults() raises:
    """Checks that direct batches use defaults after a configured world run.

    Raises:
        Error: If execution or a chunk length assertion fails.
    """
    var world = World[Int32]()
    _ = world.add_entities(Int32(0), count=4)
    world.run[
        record_chunk_length[False], backend=ExecutionBackend.HOST_THREADED
    ](
        execution_config=ThreadedExecutionConfig(
            workers=2, chunks_per_worker=2, min_parallel_rows=0
        )
    )
    with world.add_entities(Int32(0), count=4) as batch:
        batch.run[
            record_chunk_length[False], backend=ExecutionBackend.HOST_THREADED
        ]()
    var threaded_rows = 0
    var default_rows = 0
    for row in world.query[Components.read[Int32]()]():
        threaded_rows += Int(row.get[Int32]() == 1)
        default_rows += Int(row.get[Int32]() == 4)
    assert_equal(threaded_rows, 4)
    assert_equal(default_rows, 4)


comptime functions = __functions_in_module()


def main() raises:
    """Runs threaded host contract checks.

    Raises:
        Error: If any contract check fails.
    """
    TestSuite.discover_tests[functions]().run()
