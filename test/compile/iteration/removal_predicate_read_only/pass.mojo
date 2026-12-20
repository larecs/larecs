# COMPILE-PASS

from larecs import EntityAccessor, Components, World, ComponentTypes

comptime filter = Components.read_write[Int]()


def reads(row: EntityAccessor[filter]) -> Bool:
    """Reads a component from a removal predicate."""
    return row.get[Int]() > 0


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    _ = world.add_entity(1)
    world.remove_entities[filter, reads]()
