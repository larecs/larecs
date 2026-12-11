from std.benchmark import Bench, Bencher, keep, BenchId
from std.math import exp
from custom_benchmark import DefaultBench
from larecs.filter import Components
from larecs.test_utils import *
from larecs import Entity, KernelContext


def benchmark_get_1_000_000(mut bencher: Bencher):
    var pos = Position(1.0, 2.0)
    var vel = Velocity(0.1, 0.2)
    var world = SmallWorld()

    @always_inline
    def bench_fn() {imm, mut world}:
        try:
            var entity = world.storage.add_entity(pos, vel)
            for _ in range(1_000_000):
                keep(world.storage.get[Position](entity).x)

        except e:
            print(e)

    bencher.iter(bench_fn)


def prevent_inlining_get() raises:
    var pos = Position(1.0, 2.0)
    var vel = Velocity(0.1, 0.2)
    var world = SmallWorld()
    var entity = world.storage.add_entity(pos, vel)
    keep(world.storage.get[Position](entity).x)


def benchmark_set_1_comp_1_000_000(mut bencher: Bencher):
    var pos = Position(1.0, 2.0)
    var pos2 = Position(2.0, 2.0)
    var vel = Velocity(0.1, 0.2)
    var world = SmallWorld()

    @always_inline
    def bench_fn() {imm, mut world}:
        try:
            var entity = world.storage.add_entity(pos, vel)
            for _ in range(500_000):
                world.storage.set(entity, pos2)
                world.storage.set(entity, pos)

        except e:
            print(e)

    bencher.iter(bench_fn)


def prevent_inlining_set_1_comp() raises:
    var pos = Position(1.0, 2.0)
    var pos2 = Position(2.0, 2.0)
    var vel = Velocity(0.1, 0.2)
    var world = SmallWorld()
    var entity = world.storage.add_entity(pos, vel)
    world.storage.set(entity, pos2)
    world.storage.set(entity, pos)


def benchmark_set_5_comp_1_000_000(
    mut bencher: Bencher,
):
    var c1 = FlexibleComponent[1](1.0, 2.0)
    var c2 = FlexibleComponent[2](1.0, 2.0)
    var c3 = FlexibleComponent[3](1.0, 2.0)
    var c4 = FlexibleComponent[4](1.0, 2.0)
    var c5 = FlexibleComponent[5](1.0, 2.0)

    var c1_2 = FlexibleComponent[1](2.0, 4.0)
    var c2_2 = FlexibleComponent[2](2.0, 4.0)
    var c3_2 = FlexibleComponent[3](2.0, 4.0)
    var c4_2 = FlexibleComponent[4](2.0, 4.0)
    var c5_2 = FlexibleComponent[5](2.0, 4.0)
    var world = SmallWorld()

    @always_inline
    def bench_fn() {imm, mut world}:
        try:
            var entity = world.storage.add_entity(c1, c2, c3, c4, c5)
            for _ in range(500_000):
                world.storage.set(entity, c1_2, c2_2, c3_2, c4_2, c5_2)
                world.storage.set(entity, c1, c2, c3, c4, c5)

        except e:
            print(e)

    bencher.iter(bench_fn)


def prevent_inlining_set_5_comp() raises:
    var c1 = FlexibleComponent[1](1.0, 2.0)
    var c2 = FlexibleComponent[2](1.0, 2.0)
    var c3 = FlexibleComponent[3](1.0, 2.0)
    var c4 = FlexibleComponent[4](1.0, 2.0)
    var c5 = FlexibleComponent[5](1.0, 2.0)

    var c1_2 = FlexibleComponent[1](2.0, 4.0)
    var c2_2 = FlexibleComponent[2](2.0, 4.0)
    var c3_2 = FlexibleComponent[3](2.0, 4.0)
    var c4_2 = FlexibleComponent[4](2.0, 4.0)
    var c5_2 = FlexibleComponent[5](2.0, 4.0)

    var world = SmallWorld()
    var entity = world.storage.add_entity(c1, c2, c3, c4, c5)
    world.storage.set(entity, c1_2, c2_2, c3_2, c4_2, c5_2)
    world.storage.set(entity, c1, c2, c3, c4, c5)


def exp_exp_position(
    context: KernelContext[Components.read_write[Position]()],
):
    """Applies `exp(1 - exp(x))` to both coordinates of each position.

    Args:
        context: Rows with a mutable position.
    """
    for entity in context:
        ref pos = entity.get[Position]()
        pos.x = exp(1 - exp(pos.x))
        pos.y = exp(1 - exp(pos.y))


def benchmark_kernel_expexp_1_comp_100_000(
    mut bencher: Bencher,
):
    """Measures 100 host kernel runs over 1,000 rows updating one component.

    Args:
        bencher: The benchmark harness that times the runs.
    """
    var pos = Position(1.0, 2.0)
    var vel = Velocity(0.1, 0.2)
    var world = SmallWorld()

    # Populate outside the timed region so each sample covers only the kernel
    # runs over a fixed 1 000-entity archetype.
    var entity = Entity()
    try:
        for _ in range(1_000):
            entity = world.storage.add_entity(pos, vel)
    except e:
        print(e)

    @always_inline
    def bench_fn() {imm, mut world}:
        try:
            for _ in range(100):
                world.run[exp_exp_position]()

        except e:
            print(e)

    bencher.iter(bench_fn)

    # Consume the result so the kernel's writes cannot be eliminated.
    try:
        keep(world.storage.get[Position](entity).x)
    except e:
        print(e)


def run_all_world_access_benchmarks() raises:
    var bench = DefaultBench()
    run_all_world_access_benchmarks(bench)
    bench.dump_report()


def run_all_world_access_benchmarks(mut bench: Bench) raises:
    bench.bench_function(benchmark_get_1_000_000, BenchId("10^6 * get"))
    bench.bench_function(
        benchmark_set_1_comp_1_000_000, BenchId("10^6 * set 1 component")
    )
    bench.bench_function(
        benchmark_set_5_comp_1_000_000, BenchId("10^6 * set 5 components")
    )
    bench.bench_function(
        benchmark_kernel_expexp_1_comp_100_000,
        BenchId("10^5 * get and set exp(exp) via host kernel 1 component"),
    )

    # Functions to prevent inlining
    prevent_inlining_get()
    prevent_inlining_set_1_comp()
    prevent_inlining_set_5_comp()
