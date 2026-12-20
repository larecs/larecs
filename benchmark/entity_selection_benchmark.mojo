"""Benchmarks exact selected execution and mutation in a large world."""

from std.benchmark import Bench, BenchId, Bencher, keep
from std.os import abort
from std.sys import has_accelerator

from custom_benchmark import DefaultBench
from larecs import (
    ComponentTypes,
    Entity,
    ExecutionBackend,
    EntityRange,
    Components,
    KernelContext,
    World,
)


@fieldwise_init
struct Value(Copyable, TrivialRegisterPassable):
    """Device-safe benchmark value."""

    var value: Float32


@fieldwise_init
struct SelectedTag(Copyable, TrivialRegisterPassable):
    """Component toggled by the selected mutation benchmark."""

    var value: Int32


comptime WORLD_SIZE = 100_000
"""Number of unselected rows in each benchmark world."""

comptime SELECTION_SIZE = 64
"""Number of rows in the small selected batch."""


def increment(context: KernelContext[Components.read_write[Value]()]):
    """Increments every execution row.

    Args:
        context: Value rows for this execution range or packed device launch.
    """
    for entity in context:
        entity.get[Value]().value += 1.0


def _populate(mut world: World[ComponentTypes[Value, SelectedTag]]) raises:
    """Populates the large unselected prefix.

    Args:
        world: World to populate.

    Raises:
        Error: If batch creation fails.
    """
    for _ in world.storage.add_entities(Value(0.0), count=WORLD_SIZE):
        pass


def _bench_full_world(mut bencher: Bencher):
    """Measures the unchanged ordinary full-world host path.

    Args:
        bencher: Benchmark driver.

    """
    try:
        var world = World[ComponentTypes[Value, SelectedTag]]()
        _populate(world)

        def run_once() {mut world}:
            """Runs one full-world CPU pass."""
            try:
                world.run[increment]()
            except e:
                print(e)
                abort("Entity selection benchmark workload failed")

        bencher.iter(run_once)
    except e:
        print(e)
        abort("Entity selection benchmark setup failed")


@fieldwise_init
struct ArchetypeTag[index: Int](Copyable, TrivialRegisterPassable):
    """Creates distinct archetypes without changing kernel work."""

    var value: Int32


def _bench_many_archetypes[closure: Bool](mut bencher: Bencher):
    """Measures lazy host discovery across matching and nonmatching archetypes.

    Parameters:
        closure: Whether to invoke a lexical closure or thin kernel.

    Args:
        bencher: Benchmark driver; setup and verification are outside timing.
    """
    try:
        var world = World[
            ComponentTypes[
                Value,
                ArchetypeTag[0],
                ArchetypeTag[1],
                ArchetypeTag[2],
                ArchetypeTag[3],
                ArchetypeTag[4],
                ArchetypeTag[5],
            ],
        ]()
        comptime for i in range(6):
            for _ in world.storage.add_entities(
                Value(0.0), ArchetypeTag[i](0), count=512
            ):
                pass
            for _ in world.storage.add_entities(ArchetypeTag[i](0), count=512):
                pass
        for _ in world.storage.add_entities(Value(0.0), count=512):
            pass
        var calls = 0

        def lexical_kernel(
            rows: KernelContext[Components.read_write[Value]()],
        ) {mut calls}:
            """Runs identical row work and retains one lexical invocation count.

            Args:
                rows: One matching archetype's Value column.
            """
            calls += 1
            increment(rows)

        def run_once() {mut world, imm lexical_kernel}:
            """Runs one filtered host invocation, aborting on unexpected failure.
            """
            try:
                comptime if closure:
                    world.run(lexical_kernel)
                else:
                    world.run[increment]()
            except e:
                print(e)
                abort("Multi-archetype host benchmark workload failed")

        bencher.iter(run_once)
        var count = 0
        var expected_value = Float32(bencher.num_iters)
        var total = Float32(0)
        for row in world.storage.query[Components.read[Value]()]():
            count += 1
            var value = row.get[Value]().value
            if value != expected_value:
                abort("Multi-archetype host benchmark skipped or repeated rows")
            total += value
        if count != 3584 or total <= 0:
            abort("Multi-archetype host benchmark validation failed")
        comptime if closure:
            if calls != bencher.num_iters * 7 or total != Float32(calls * 512):
                abort("Multi-archetype closure benchmark visit count failed")
        keep(total)
    except e:
        print(e)
        abort("Multi-archetype host benchmark setup failed")


def _bench_contiguous_selection[
    on_device: Bool, closure: Bool = False
](mut bencher: Bencher):
    """Measures repeated execution on one small contiguous selection.

    Parameters:
        on_device: Whether to execute on the accelerator.
        closure: Whether to run a host kernel with a lexical capture.

    Args:
        bencher: Benchmark driver.

    Constraints:
        Lexical closures run on the host.
    """
    comptime assert not (
        on_device and closure
    ), "Lexical closures run on the host"
    try:
        var world = World[ComponentTypes[Value, SelectedTag]]()
        _populate(world)
        var selection = world.add_entities(Value(1.0), count=SELECTION_SIZE)

        var calls = 0

        def lexical_kernel(
            rows: KernelContext[Components.read_write[Value]()],
        ) {mut calls}:
            """Increments each row and counts the invocation.

            Args:
                rows: The single selected range.
            """
            calls += 1
            increment(rows)

        def run_once() {mut selection, imm lexical_kernel}:
            """Runs one pass over the contiguous selection."""
            try:
                comptime if closure:
                    selection.run(lexical_kernel)
                else:
                    selection.run[
                        increment,
                        backend=(
                            ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
                        ),
                    ]()
                keep(len(selection))
            except e:
                print(e)
                abort("Entity selection benchmark workload failed")

        bencher.iter(run_once)
        comptime if closure:
            if calls != bencher.num_iters:
                abort("Contiguous closure benchmark visit count failed")
            selection^.release()
            var updated = 0
            for row in world.query[Components.read[Value]()]():
                var value = row.get[Value]().value
                if value == Float32(calls + 1):
                    updated += 1
                elif value != 0:
                    abort(
                        "Contiguous closure benchmark changed an unselected row"
                    )
            if updated != SELECTION_SIZE:
                abort(
                    "Contiguous closure benchmark updated an unexpected number"
                    " of rows"
                )
    except e:
        print(e)
        abort("Entity selection benchmark setup failed")


def _bench_disjoint_selection(mut bencher: Bencher):
    """Measures repeated host execution over disjoint single-row ranges.

    Args:
        bencher: Benchmark driver.
    """
    try:
        var world = World[ComponentTypes[Value, SelectedTag]]()
        _populate(world)
        var selection = world._empty_batch()
        for i in range(SELECTION_SIZE):
            selection._ranges.append(EntityRange(1, i * 2, 1))

        def run_once() {mut selection}:
            """Runs one CPU pass over the disjoint selection."""
            try:
                selection.run[increment]()
                keep(len(selection))
            except e:
                print(e)
                abort("Entity selection benchmark workload failed")

        bencher.iter(run_once)
    except e:
        print(e)
        abort("Entity selection benchmark setup failed")


def _bench_selected_mutation_chain(mut bencher: Bencher):
    """Measures repeated in-place add/remove operations under one guard.

    Args:
        bencher: Benchmark driver.

    """
    try:
        var world = World[ComponentTypes[Value, SelectedTag]]()
        _populate(world)
        var selection = world.add_entities(Value(1.0), count=SELECTION_SIZE)

        def run_once() {mut selection}:
            """Adds and removes the tag on the small selection once."""
            try:
                selection.add(SelectedTag(1))
                selection.remove[SelectedTag]()
                keep(len(selection))
            except e:
                print(e)
                abort("Entity selection benchmark workload failed")

        bencher.iter(run_once)
    except e:
        print(e)
        abort("Entity selection benchmark setup failed")


def _bench_large_disjoint_mutation(mut bencher: Bencher):
    """Measures mutation of many disjoint, reverse-ordered selected rows.

    Args:
        bencher: Benchmark driver.
    """
    try:
        var world = World[ComponentTypes[Value, SelectedTag]]()
        _populate(world)
        var selection = world._empty_batch()
        for i in range(512):
            selection._ranges.append(EntityRange(1, (511 - i) * 2, 1))

        def run_once() {mut selection}:
            """Adds and removes the tag on the disjoint selection once."""
            try:
                selection.add(SelectedTag(1))
                selection.remove[SelectedTag]()
                keep(len(selection))
            except e:
                print(e)
                abort("Entity selection benchmark workload failed")

        bencher.iter(run_once)
    except e:
        print(e)
        abort("Entity selection benchmark setup failed")


def _bench_selection_deletion[disjoint: Bool](mut bencher: Bencher):
    """Measures deletion of a small subset of a large archetype.

    Parameters:
        disjoint: Select alternating rows instead of one contiguous range.

    Args:
        bencher: Benchmark driver.
    """
    try:
        var world = World[ComponentTypes[Value, SelectedTag]]()
        _populate(world)
        var selected = world._empty_batch()
        var deleted = List[Entity](capacity=SELECTION_SIZE)
        ref archetype = world.storage._archetypes[1]
        var survivor = archetype.get_entity(WORLD_SIZE - 1)
        comptime if disjoint:
            for i in range(SELECTION_SIZE):
                selected._ranges.append(EntityRange(1, i * 2, 1))
                deleted.append(archetype.get_entity(i * 2))
        else:
            selected._ranges.append(EntityRange(1, 0, SELECTION_SIZE))
            for i in range(SELECTION_SIZE):
                deleted.append(archetype.get_entity(i))

        def run_once() {mut selected}:
            """Deletes the selected rows once."""
            try:
                selected.remove_entities()
            except e:
                print(e)
                abort("Entity selection benchmark workload failed")

        bencher.iter(run_once)
        if len(selected) != 0:
            abort("Deletion left a nonempty selection")
        selected^.release()
        for entity in deleted:
            if world.storage.is_alive(entity):
                abort("A selected entity survived deletion")
        if (
            len(world) != WORLD_SIZE - SELECTION_SIZE
            or world.storage.get[Value](survivor).value != 0.0
        ):
            abort("Deletion did not preserve the expected survivors")
        keep(len(world))
    except e:
        print(e)
        abort("Entity selection benchmark setup failed")


def run_all_entity_selection_benchmarks(mut bench: Bench) raises:
    """Registers selected and ordinary execution benchmarks.

    Args:
        bench: Benchmark registry.

    Raises:
        Error: If benchmark registration fails.
    """
    bench.bench_function(
        _bench_full_world,
        BenchId("system cpu, full world 100k"),
        fixed_iterations=100,
    )
    bench.bench_function(
        _bench_many_archetypes[False],
        BenchId("system cpu, 7 matching of 13 archetypes thin"),
        fixed_iterations=1000,
    )
    bench.bench_function(
        _bench_many_archetypes[True],
        BenchId("system cpu, 7 matching of 13 archetypes closure"),
        fixed_iterations=1000,
    )
    bench.bench_function(
        _bench_contiguous_selection[False],
        BenchId("selection cpu, 64 of 100k contiguous"),
        fixed_iterations=10_000,
    )
    bench.bench_function(
        _bench_contiguous_selection[False, closure=True],
        BenchId("selection cpu, 64 of 100k contiguous closure"),
        fixed_iterations=10_000,
    )
    bench.bench_function(
        _bench_disjoint_selection,
        BenchId("selection cpu, 64 of 100k disjoint"),
        fixed_iterations=1_000,
    )
    bench.bench_function(
        _bench_selected_mutation_chain,
        BenchId("selection cpu, 64 add/remove chain"),
        fixed_iterations=100,
    )
    bench.bench_function(
        _bench_large_disjoint_mutation,
        BenchId("selection cpu, 512 disjoint add/remove first pass"),
        fixed_iterations=1,
    )
    bench.bench_function(
        _bench_selection_deletion[False],
        BenchId("selection delete, 64 of 100k contiguous"),
        fixed_iterations=1,
    )
    bench.bench_function(
        _bench_selection_deletion[True],
        BenchId("selection delete, 64 of 100k disjoint"),
        fixed_iterations=1,
    )
    comptime if has_accelerator():
        bench.bench_function(
            _bench_contiguous_selection[True],
            BenchId("selection gpu, 64 of 100k contiguous"),
            fixed_iterations=100,
        )


def main() raises:
    """Runs the entity-selection benchmark standalone.

    Raises:
        Error: If a benchmark fails.
    """
    var bench = DefaultBench()
    run_all_entity_selection_benchmarks(bench)
    bench.dump_report()
