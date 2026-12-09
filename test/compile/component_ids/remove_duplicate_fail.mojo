# COMPILE-FAIL: Duplicate component type: String

from larecs import World


def main() raises:
    """Checks that removing a component type twice names it.

    Raises:
        LarecsError: If the world rejects the operation.
    """
    var world = World[Int, String]()
    var entity = world.add_entity(Int(1), String("known"))
    world.storage.remove[String, String](entity)
