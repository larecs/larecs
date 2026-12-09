# COMPILE-PASS

from larecs import World


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    print(world.add_entity(1))
