# COMPILE-FAIL: Component type not in component manager: String

from larecs import World, ComponentTypes


def main() raises:
    """Checks that replacing an unknown component names it.

    Raises:
        LarecsError: If the world rejects the operation.
    """
    var world = World[ComponentTypes[Int, Float32]]()
    var entity = world.add_entity(Int(1))
    world.storage.replace[String]().by(Float32(1), entity=entity)
