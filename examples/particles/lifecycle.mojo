"""Creates a particle batch, moves it, and removes stationary particles.

Region markers supply excerpts for the particle learning path.
"""

# region imports
from larecs import ComponentType, ResourceType

from std.testing import assert_almost_equal, assert_equal

from larecs import (
    Components,
    ComponentTypes,
    Entity,
    EntityAccessor,
    KernelContext,
    Resources,
    ResourceTypes,
    Scheduler,
    System,
    World,
    WorldAccessor,
)

# endregion imports


# region components
@fieldwise_init
struct Position(ComponentType):
    """Where a particle is."""

    var x: Float64
    """Horizontal coordinate."""
    var y: Float64
    """Vertical coordinate."""


@fieldwise_init
struct Velocity(ComponentType):
    """How far a particle moves per unit of time."""

    var dx: Float64
    """Horizontal speed."""
    var dy: Float64
    """Vertical speed."""


# endregion components


# region time
@fieldwise_init
struct Time(ResourceType):
    """The simulated time that passes in one step."""

    var delta: Float64
    """Step length."""


# endregion time


# region kernel
comptime move_filter = Components.read_write[Position].read[Velocity]()
comptime move_resources = Resources.read[Time]()


def move(context: KernelContext[move_filter, move_resources]):
    """Advances every particle by its velocity times the step length.

    Args:
        context: The matching rows and the declared resources.
    """
    ref time = context.resources.get[Time]()
    for particle in context:
        ref position = particle.get[Position]()
        ref velocity = particle.get[Velocity]()
        position.x += velocity.dx * time.delta
        position.y += velocity.dy * time.delta


# endregion kernel


# region write_only
def reset_position(context: KernelContext[Components.write[Position]()]):
    """Initializes every selected position without reading it.

    Args:
        context: Selected rows with write-only Position access.
    """
    for particle in context:
        particle.set(Position(0, 0))


# endregion write_only


# region predicate
comptime stationary = Components.read[Position].exclude[Velocity]()


def is_outside(row: EntityAccessor[stationary]) -> Bool:
    """Tests whether a stationary particle is left of the simulation origin.

    Args:
        row: A stationary particle's read-only components.

    Returns:
        True if the particle's x coordinate is negative.
    """
    return row.get[Position]().x < 0


# endregion predicate


# region lifecycle
@fieldwise_init
struct Spawn(System):
    """Creates and moves only the new particles at initialization."""

    def initialize(mut self, mut context: WorldAccessor[...]) raises:
        """Creates a scoped batch.

        Args:
            context: Access to the simulation world.

        Raises:
            Error: If creation or movement fails.
        """
        with context.add_entities(Position(9, 9), count=3) as selected:
            selected.add(Velocity(1, 0))
            selected.run[reset_position]()
            selected.run[move]()
        context.remove_entities[stationary, is_outside]()

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Leaves creation to initialization.

        Args:
            context: Access to the simulation world.
        """
        pass


# endregion lifecycle


# region system
@fieldwise_init
struct Move(System):
    """Runs the `move` kernel once per step."""

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Moves all particles.

        Args:
            context: Access to the scheduler's world.

        Raises:
            Error: If `Time` is missing from the world.
        """
        context.run[move]()


# endregion system


def inspect(
    mut world: World[ComponentTypes[Position, Velocity], ResourceTypes[Time]],
    marker: Entity,
) raises:
    """Checks that only the marker is stationary.

    Args:
        world: The world before the scheduler takes it.
        marker: The stationary particle.

    Raises:
        Error: If another particle is stationary.
    """
    # region inspection
    var query = world.query[Components.read[Position].exclude[Velocity]()]()
    var query_copy = query.copy()
    for row in query^:
        assert_almost_equal(row.get[Position]().x, -3.0)
        assert_equal(row.get_entity(), marker)
    for _ in query_copy^:
        pass
    assert_equal(len(world.query[Components.read[Position].exclusive()]()), 1)
    # endregion inspection


def check(
    mut scheduler: Scheduler[
        ComponentTypes[Position, Velocity], ResourceTypes[Time]
    ],
    walker: Entity,
    climber: Entity,
) raises:
    """Checks the final particles.

    Args:
        scheduler: The scheduler after its run.
        walker: The particle that moves along x.
        climber: The particle that moves along y.

    Raises:
        Error: If a particle is missing or in the wrong place.
    """
    # region check
    ref storage = scheduler.world.storage
    assert_almost_equal(storage.get[Position](walker).x, 1.0)
    assert_almost_equal(storage.get[Position](climber).y, 2.0)
    assert_equal(len(storage.query[Components.read_write[Position]()]()), 5)
    var spawned_count = 0
    for row in storage.query[move_filter]():
        var entity = row.get_entity()
        if entity != walker and entity != climber:
            assert_almost_equal(row.get[Position]().x, 1.1)
            assert_almost_equal(row.get[Position]().y, 0.0)
            spawned_count += 1
    assert_equal(spawned_count, 3)
    print("Created three particles and removed the stationary marker.")
    # endregion check


def main() raises:
    """Runs the simulation and checks the final positions.

    Raises:
        Error: If the simulation fails or a position differs from the expected value.
    """
    # region world
    var world = World[ComponentTypes[Position, Velocity], ResourceTypes[Time]]()
    world.resources.add(Time(delta=0.1))

    var walker = world.storage.add_entity(Position(0, 0), Velocity(1, 0))
    var climber = world.storage.add_entity(Position(5, 0), Velocity(0, 2))
    var marker = world.storage.add_entity(Position(-3, -3))
    # endregion world

    inspect(world, marker)

    # region scheduler
    var scheduler = Scheduler[
        ComponentTypes[Position, Velocity], ResourceTypes[Time]
    ](world^)
    scheduler.add_system(Spawn())
    scheduler.add_system(Move())
    scheduler.run(steps=10)
    # endregion scheduler

    check(scheduler, walker, climber)
