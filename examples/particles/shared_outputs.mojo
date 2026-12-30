"""Reduces per-particle outputs on one caller and checks standalone primitives."""

from larecs import ComponentType, ResourceType

from std.testing import assert_almost_equal, assert_equal
from larecs import (
    Components,
    ComponentTypes,
    ExecutionBackend,
    KernelContext,
    Resources,
    ResourceTypes,
    Scheduler,
    System,
    World,
    WorldAccessor,
)
from std.testing import assert_false, assert_true
from larecs import AtomicValue, Synchronized


# region model
@fieldwise_init
struct Position(ComponentType, TrivialRegisterPassable):
    """Particle coordinates, using device-compatible scalar arithmetic."""

    var x: Float32
    var y: Float32


@fieldwise_init
struct Velocity(ComponentType, TrivialRegisterPassable):
    """Particle displacement per unit of simulated time."""

    var dx: Float32
    var dy: Float32


@fieldwise_init
struct Time(ResourceType):
    """Shared simulated step length."""

    var delta: Float32


# endregion model


# region kernel
@fieldwise_init
struct Displacement(Copyable, Movable, TrivialRegisterPassable):
    """A private output for one particle, avoiding a shared kernel counter."""

    var x: Float32
    var y: Float32


comptime move_filter = Components.read_write[Position].read[Velocity].write[
    Displacement
]()
comptime move_resources = Resources.read[Time]()


def move(context: KernelContext[move_filter, move_resources]):
    """Writes every per-row output before a later single-caller reduction.

    Args:
        context: Particle inputs and set-only displacement output.
    """
    ref time = context.resources.get[Time]()
    for particle in context:
        ref position = particle.get[Position]()
        ref velocity = particle.get[Velocity]()
        var dx = velocity.dx * time.delta
        var dy = velocity.dy * time.delta
        position.x += dx
        position.y += dy
        particle.set(Displacement(dx, dy))


# endregion kernel
# region reduction
@fieldwise_init
struct Move(System):
    """Runs row work before a single-caller reduction."""

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Reduces completed per-row outputs without a shared kernel write.

        Args:
            context: Access to the world after synchronous kernel completion.

        Raises:
            Error: If execution or the reduction check fails.
        """
        context.run[move]()
        var total = Displacement(0, 0)
        for particle in context.query[Components.read[Displacement]()]():
            ref value = particle.get[Displacement]()
            total.x += value.x
            total.y += value.y
        assert_almost_equal(total.x, 9.25)
        assert_almost_equal(total.y, 18.5)


# endregion reduction
# region primitives
@fieldwise_init
struct Progress(Movable):
    """Snapshot of the completed and remaining work."""

    var completed: UInt32
    var remaining: UInt32


def check_primitives() raises:
    """Counts completed batches and publishes a consistent progress snapshot.

    Raises:
        Error: If the count or snapshot differs from the expected result.
    """
    var completed = AtomicValue[DType.uint32](0)
    var counter = completed.write_view()
    # Two callers can claim distinct completion numbers with one operation each.
    assert_equal(counter.fetch_add(1), UInt32(0))
    assert_equal(counter.fetch_add(1), UInt32(1))

    var progress = Synchronized(Progress(completed=0, remaining=2))
    var access = progress.write_view()
    var read_attempt = access.try_read()
    assert_true(read_attempt.is_acquired())
    var reader = read_attempt^.take()
    assert_equal(reader.value().remaining, UInt32(2))

    # While the reader holds its snapshot, defer the update.
    assert_false(access.try_write().is_acquired())
    reader^.release()

    var write_attempt = access.try_write()
    assert_true(write_attempt.is_acquired())
    var writer = write_attempt^.take()
    writer.value() = Progress(completed=counter.load(), remaining=0)
    writer^.release()

    var final_attempt = access.try_read()
    assert_true(final_attempt.is_acquired())
    var snapshot = final_attempt^.take()
    assert_equal(snapshot.value().completed, UInt32(2))
    assert_equal(snapshot.value().remaining, UInt32(0))


# endregion primitives
# region check
def main() raises:
    """Checks particle reduction and standalone host primitives.

    Raises:
        Error: If setup, execution, or a check fails.
    """
    var scheduler = Scheduler[
        ComponentTypes[Position, Velocity, Displacement], ResourceTypes[Time]
    ]()
    scheduler.world.resources.add(Time(0.25))
    _ = scheduler.world.storage.add_entities(
        Position(0, 0), Velocity(1, 2), Displacement(0, 0), count=37
    )
    scheduler.add_system(Move())
    scheduler.run(steps=1)
    check_primitives()
    print(
        "PASS: per-particle outputs, single-caller reduction, and host"
        " primitives"
    )


# endregion check
