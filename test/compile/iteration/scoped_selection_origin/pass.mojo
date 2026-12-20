# COMPILE-PASS

from larecs import World, EntityBatch, ComponentTypes, ResourceTypes


def bad(
    mut world: World[ComponentTypes[Int]],
) raises -> EntityBatch[origin_of(world), ComponentTypes[Int], ResourceTypes[]]:
    """Returns the range used to check its origin."""
    return world.add_entities(1, count=2)


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    var selected = bad(world)
    selected^.release()
