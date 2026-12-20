# COMPILE-FAIL: Component type not in component manager: String

from larecs import World, ComponentTypes


def main() raises:
    """Checks that creating an entity with an unknown component names it.

    Raises:
        LarecsError: If the entity cannot be created.
    """
    var world = World[ComponentTypes[Int, Float32]]()
    _ = world.add_entity(Int(1), String("unknown"))
