"""Compare three ways to remove the dead trees of a forest in one step.

An earlier death system has flagged a seeded random share of the trees. Each
method then removes exactly the flagged trees from an identical world:

- `predicate`: one `World.remove_entities[filter, predicate]()` call.
- `id_list`: collect the flagged IDs, then call `remove_entity` for each.
- `tag`: collect the flagged IDs, add a `Dead` tag to each, then call
  `World.remove_entities[filter]()` on the tag.

Run with `pixi run mojo build -I src benchmark/predicate_removal_benchmark.mojo
-o /tmp/larecs-predicate-removal`, then run the binary. Timings cover only the
removal method; world construction, result checks, and compilation are excluded.
"""

from std.benchmark import keep
from std.random import random_float64, seed
from std.testing import assert_equal
from std.time import perf_counter_ns

from larecs import Entity, EntityAccessor, Components, World, ComponentTypes


@fieldwise_init
struct Tree(Copyable, Movable):
    """Mortality flag and a stable identity used to check survivors."""

    var dead: Bool
    var number: Int


@fieldwise_init
struct Position(Copyable, Movable):
    """Small trivial payload column."""

    var x: Float64
    var y: Float64


@fieldwise_init
struct Biomass(Copyable, Movable):
    """Wide trivial payload column."""

    var pools: SIMD[DType.float64, 8]


@fieldwise_init
struct Dead(Copyable, Movable):
    """Tag marking a tree for filter-based removal."""

    var marker: UInt8


comptime Forest = World[ComponentTypes[Tree, Position, Biomass, Dead]]
comptime trees = Components.read[Tree]()
comptime tagged = Components.read[Dead]()

comptime PREDICATE = 0
comptime ID_LIST = 1
comptime TAG = 2

comptime NARROW = 0
"""One store holding only `Tree`."""
comptime WIDE = 1
"""One store that also holds `Position` and `Biomass`."""
comptime MIXED = 2
"""Four stores, one for each combination of the two payload columns."""


def is_dead(tree: EntityAccessor[trees]) -> Bool:
    """Reads the mortality flag.

    Args:
        tree: Read-only view of one tree.

    Returns:
        Whether the tree is flagged.
    """
    return tree.get[Tree]().dead


def add_tree[layout: Int](mut world: Forest, number: Int, dead: Bool) raises:
    """Adds one tree to the archetype that the layout assigns to its number.

    Parameters:
        layout: `NARROW`, `WIDE`, or `MIXED`.

    Args:
        world: The forest to add to.
        number: Identity of the tree, also stored in its payload columns.
        dead: Mortality flag of the tree.

    Raises:
        Error: If entity creation fails.
    """
    var tree = Tree(dead, number)
    var position = Position(Float64(number), 0)
    var biomass = Biomass(SIMD[DType.float64, 8](Float64(number)))

    comptime if layout == NARROW:
        _ = world.add_entity(tree^)
    elif layout == WIDE:
        _ = world.add_entity(tree^, position^, biomass^)
    else:
        # MIXED: consecutive trees cycle through four archetypes.
        var archetype = number % 4
        if archetype == 0:
            _ = world.add_entity(tree^)
        elif archetype == 1:
            _ = world.add_entity(tree^, position^)
        elif archetype == 2:
            _ = world.add_entity(tree^, biomass^)
        else:
            _ = world.add_entity(tree^, position^, biomass^)


def build[layout: Int](flags: List[Bool]) raises -> Forest:
    """Creates one forest with the given mortality flags.

    Parameters:
        layout: `NARROW`, `WIDE`, or `MIXED`.

    Args:
        flags: One mortality flag per tree.

    Raises:
        Error: If entity creation fails.

    Returns:
        A new world with trees in number order within each archetype.
    """
    var world = Forest()
    for i in range(len(flags)):
        add_tree[layout](world, i, flags[i])
    return world^


def collect_dead(mut world: Forest) raises -> List[Entity]:
    """Collects the flagged trees, as a death system without removal would.

    Args:
        world: The forest to scan.

    Raises:
        Error: If the query cannot lock the world.

    Returns:
        The handles of all flagged trees.
    """
    var dead = List[Entity]()
    for tree in world.query[trees]():
        if tree.get[Tree]().dead:
            dead.append(tree.get_entity())
    return dead^


def remove[method: Int](mut world: Forest) raises:
    """Removes the flagged trees with one method.

    Parameters:
        method: `PREDICATE`, `ID_LIST`, or `TAG`.

    Args:
        world: The forest to thin.

    Raises:
        Error: If a structural operation fails.
    """
    comptime if method == PREDICATE:
        world.remove_entities[trees, is_dead]()
    elif method == ID_LIST:
        for entity in collect_dead(world):
            world.remove_entity(entity)
    else:
        for entity in collect_dead(world):
            world.storage.add(entity, Dead(1))
        world.remove_entities[tagged]()


def sample[method: Int, layout: Int](flags: List[Bool]) raises -> Int:
    """Times one removal on a fresh forest and checks the survivors.

    Parameters:
        method: `PREDICATE`, `ID_LIST`, or `TAG`.
        layout: `NARROW`, `WIDE`, or `MIXED`.

    Args:
        flags: One mortality flag per tree.

    Raises:
        Error: If an operation or a survivor check fails.

    Returns:
        The removal time in nanoseconds.
    """
    var world = build[layout](flags)
    var start = perf_counter_ns()
    remove[method](world)
    var elapsed = perf_counter_ns() - start

    var expected_count = 0
    var expected_sum = 0
    for i in range(len(flags)):
        if not flags[i]:
            expected_count += 1
            expected_sum += i
    var count = 0
    var sum = 0
    for tree in world.query[trees]():
        var number = tree.get[Tree]().number
        if tree.has[Position]():
            assert_equal(tree.unsafe_get[Position]().x, Float64(number))
        if tree.has[Biomass]():
            assert_equal(tree.unsafe_get[Biomass]().pools[7], Float64(number))
        count += 1
        sum += number
    assert_equal(len(world), expected_count)
    assert_equal(count, expected_count)
    assert_equal(sum, expected_sum)
    keep(sum)
    return Int(elapsed)


def median(mut samples: List[Int]) -> Float64:
    """Returns the median of an odd number of samples in milliseconds.

    Args:
        samples: Nanosecond samples, sorted in place.

    Returns:
        The median in milliseconds.
    """
    sort(samples)
    return Float64(samples[len(samples) // 2]) / 1e6


def compare[layout: Int](size: Int, mortality: Float64) raises:
    """Prints median removal times for all methods on one scenario.

    One warmup round precedes the samples, and the method order rotates between
    rounds.

    Parameters:
        layout: `NARROW`, `WIDE`, or `MIXED`.

    Args:
        size: Number of trees.
        mortality: Probability that a tree is flagged.

    Raises:
        Error: If a sample fails.
    """
    seed(142)
    var flags = List[Bool](capacity=size)
    for _ in range(size):
        flags.append(random_float64() < mortality)

    var predicate = List[Int]()
    var id_list = List[Int]()
    var tag = List[Int]()
    for round in range(8):
        for step in range(3):
            var method = (round + step) % 3
            if method == PREDICATE:
                var elapsed = sample[PREDICATE, layout](flags)
                if round:
                    predicate.append(elapsed)
            elif method == ID_LIST:
                var elapsed = sample[ID_LIST, layout](flags)
                if round:
                    id_list.append(elapsed)
            else:
                var elapsed = sample[TAG, layout](flags)
                if round:
                    tag.append(elapsed)

    var name: String
    comptime if layout == NARROW:
        name = "narrow"
    elif layout == WIDE:
        name = "wide"
    else:
        name = "mixed"
    print(
        name,
        size,
        mortality,
        median(predicate),
        median(id_list),
        median(tag),
        sep=",",
    )


def main() raises:
    """Runs every layout from low mortality up to a mass die-off.

    Raises:
        Error: If a scenario fails.
    """
    print("layout,trees,mortality,predicate_ms,id_list_ms,tag_ms")
    for size in [10_000, 100_000]:
        for mortality in [0.01, 0.1, 0.5, 0.9]:
            compare[NARROW](size, mortality)
            compare[WIDE](size, mortality)
            compare[MIXED](size, mortality)
