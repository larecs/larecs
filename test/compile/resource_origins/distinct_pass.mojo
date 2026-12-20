# COMPILE-PASS

from larecs import ComponentTypes, ResourceTypes, World


@fieldwise_init
struct Gravity(Copyable, Movable):
    """Resource read and written by the fixture."""

    var value: Float64


@fieldwise_init
struct Wind(Copyable, Movable):
    """Second resource written by the fixture."""

    var value: Float64


comptime FixtureWorld = World[
    ComponentTypes[Int32], ResourceTypes[Gravity, Wind]
]


def update(mut gravity: Gravity, mut wind: Wind):
    """Writes two different resources.

    Args:
        gravity: First resource.
        wind: Second resource.
    """
    gravity.value += wind.value


def swap(mut left: Gravity, mut right: Gravity):
    """Swaps two values of one resource type.

    Args:
        left: First value.
        right: Second value.
    """
    var value = left.value
    left.value = right.value
    right.value = value


def main() raises:
    """Borrows two different resources mutably in one call."""
    var world = FixtureWorld()
    world.resources.add(Gravity(9.81), Wind(1.0))
    update(world.resources.get[Gravity](), world.resources.get[Wind]())
    ref gravity = world.resources.get[Gravity]()
    ref wind = world.resources.get[Wind]()
    gravity.value += wind.value
