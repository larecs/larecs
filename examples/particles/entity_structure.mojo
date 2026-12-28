"""Adds, removes, and replaces components of single particles.

Region markers supply excerpts for the structural changes guide.
"""

from larecs import ComponentType

from std.testing import (
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)

from larecs import Components, ComponentTypes, World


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


@fieldwise_init
struct Frozen(ComponentType):
    """Marks a particle that stopped and remembers its last speed."""

    var speed: Float64
    """Speed before the particle froze."""


# endregion components


def main() raises:
    """Changes single particles and checks every result.

    Raises:
        Error: If an operation or a result check fails.
    """
    # region setup
    var world = World[ComponentTypes[Position, Velocity, Frozen]]()
    var walker = world.storage.add_entity(Position(0, 0), Velocity(1, 0))
    var marker = world.storage.add_entity(Position(3, 3))
    # endregion setup

    # region add_remove
    world.storage.add(marker, Velocity(0, 1))
    assert_true(world.storage.has[Velocity](marker))

    world.storage.remove[Velocity](marker)
    assert_false(world.storage.has[Velocity](marker))
    # endregion add_remove

    # region replace
    world.storage.replace[Velocity]().by(Frozen(2), entity=walker)
    assert_false(world.storage.has[Velocity](walker))
    assert_almost_equal(world.storage.read[Frozen](walker).speed, 2)
    # endregion replace

    # region upsert
    world.set_or_add(marker, Position(3, 3), Velocity(0, 1))
    assert_true(world.storage.has[Velocity](marker))
    world.storage.remove[Velocity](marker)
    # endregion upsert

    # region failures
    with assert_raises():
        world.storage.remove[Velocity](marker)
    var positions = world.storage.query[Components.read_write[Position]()]()
    with assert_raises():
        world.storage.add(marker, Velocity(1, 1))
    assert_equal(len(positions), 2)
    world.storage.remove_entity(marker)
    with assert_raises():
        world.storage.add(marker, Velocity(1, 1))
    with assert_raises():
        world.storage.add(walker, Frozen(0))
    # endregion failures

    assert_equal(len(world), 1)
    print("PASS: single-particle composition changes")
