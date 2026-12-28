# COMPILE-PASS

from larecs import World, ComponentTypes


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    print(world.add_entity(1))
