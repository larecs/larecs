# COMPILE-FAIL: origin

from larecs import World, SystemContext, EntitySelection


def bad(mut world: World[Int]) raises -> EntitySelection[origin_of(world), Int]:
    """Returns the range used to check its origin."""
    var context = SystemContext(world)
    with context.add_entities(1, count=2) as selected:
        return selected^


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    var selected = bad(world)
    selected^.release()
