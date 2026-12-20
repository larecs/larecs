"""Compare batch upsert with batch add and replace on identical entity sets.

Build with `pixi run mojo build -I src benchmark/set_or_add_benchmark.mojo -o
<binary>` and run the binary. Only the structural operation and the release of
its result are timed. Setup, validation, and restoring the initial
compositions are excluded.
"""

from std.time import perf_counter_ns
from std.testing import assert_equal
from larecs import ComponentTypes, Entity, Components, World

comptime SET_OR_ADD = 0
"""`World.set_or_add`."""
comptime WORLD = 1
"""`World.add` and `World.replace`."""
comptime STORAGE = 2
"""`HostStorage` batch add and replace, which move whole archetypes."""


def apply_operation[
    operation: Int
](
    mut world: World[ComponentTypes[Int, Float64]], present: Int, size: Int
) raises:
    """Writes `Float64(2)` to every entity with the selected operation.

    Parameters:
        operation: One of `SET_OR_ADD`, `WORLD`, or `STORAGE`.

    Args:
        world: World to modify.
        present: Number of entities already carrying the component.
        size: Total number of entities.

    Raises:
        Error: If a structural operation fails.
    """
    comptime having = Components.read[Int, Float64]()
    comptime lacking = Components.read[Int].exclude[Float64]()
    comptime if operation == SET_OR_ADD:
        _ = world.set_or_add[Components.read[Int]()](Float64(2))
    else:
        # Replacing first keeps the added rows out of the replacement.
        if present > 0:
            comptime if operation == WORLD:
                _ = world.replace[ComponentTypes[Float64](), having](Float64(2))
            else:
                _ = world.storage.replace[Float64]().by[filter=having](
                    Float64(2)
                )
        if present < size:
            comptime if operation == WORLD:
                _ = world.add[Float64, filter=lacking](Float64(2))
            else:
                _ = world.storage.add[Float64, filter=lacking](Float64(2))


def benchmark_upsert[
    operation: Int
](name: String, size: Int, present: Int, repeats: Int) raises:
    """Prints the mean time per entity of one batch write.

    Parameters:
        operation: One of `SET_OR_ADD`, `WORLD`, or `STORAGE`.

    Args:
        name: Operation label for the report.
        size: Number of entities.
        present: Number of entities that start with the written component.
        repeats: Number of measured cycles after one warmup cycle.

    Raises:
        Error: If an operation or a result check fails.
    """
    var world = World[ComponentTypes[Int, Float64]]()
    var entities = List[Entity](capacity=size)
    for i in range(size):
        if i < size - present:
            entities.append(world.add_entity(i))
        else:
            entities.append(world.add_entity(i, Float64(-1)))

    var elapsed = Int(0)
    for cycle in range(repeats + 1):
        var start = perf_counter_ns()
        apply_operation[operation](world, present, size)
        if cycle:
            elapsed += perf_counter_ns() - start

        for i in range(size):
            assert_equal(world.storage.read[Int](entities[i]), i)
            assert_equal(world.storage.read[Float64](entities[i]), 2)
        for i in range(size - present):
            world.storage.remove[Float64](entities[i])

    print(
        name,
        size,
        present,
        Float64(elapsed) / Float64(size * repeats),
        sep=",",
    )


def main() raises:
    """Measures batches that add, overwrite, and merge archetypes.

    Raises:
        Error: If a benchmark operation fails.
    """
    print("operation,entities,present,ns_per_entity")
    var sizes = [1024, 65536]
    var repeats = [200, 20]
    for i in range(len(sizes)):
        var size = sizes[i]
        # All missing, all present, and half of each merging into one.
        for present in [0, size, size // 2]:
            benchmark_upsert[SET_OR_ADD](
                "set_or_add", size, present, repeats[i]
            )
            benchmark_upsert[WORLD]("world", size, present, repeats[i])
            benchmark_upsert[STORAGE]("storage", size, present, repeats[i])
