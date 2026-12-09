# COMPILE-PASS

from larecs import World


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    var batch = world.add_entities(1, count=1)
    print(len(batch))
