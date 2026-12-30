"""Reads and changes the component values of single particles by handle.

Region markers supply excerpts for the data model guide.
"""

from larecs import ComponentType

from std.testing import (
    assert_almost_equal,
    assert_false,
    assert_raises,
    assert_true,
)

from larecs import ComponentTypes, World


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


def main() raises:
    """Reads and changes single particles and checks every result.

    Raises:
        Error: If an operation or a result check fails.
    """
    # region setup
    var world = World[ComponentTypes[Position, Velocity]]()
    var walker = world.storage.add_entity(Position(0, 0), Velocity(1, 0))
    var marker = world.storage.add_entity(Position(3, 3))
    # endregion setup

    # region read
    assert_almost_equal(world.storage.read[Velocity](walker).dx, 1)
    # endregion read

    # region get
    ref position = world.storage.get[Position](walker)
    position.x = 5
    assert_almost_equal(world.storage.read[Position](walker).x, 5)

    world.storage.get[Position](walker) = Position(10, 0)
    assert_almost_equal(world.storage.read[Position](walker).x, 10)
    # endregion get

    # region has
    assert_true(world.storage.has[Velocity](walker))
    assert_false(world.storage.has[Velocity](marker))
    with assert_raises():
        _ = world.storage.read[Velocity](marker)
    # endregion has

    # region set
    world.storage.set(walker, Position(0, 0), Velocity(2, 0))
    assert_almost_equal(world.storage.read[Velocity](walker).dx, 2)
    with assert_raises():
        world.storage.set(marker, Velocity(1, 1))
    # endregion set

    # region removed
    world.storage.remove_entity(marker)
    assert_false(world.storage.is_alive(marker))
    with assert_raises():
        _ = world.storage.read[Position](marker)
    # endregion removed

    print("PASS: single-particle reads and value changes")
