# COMPILE-PASS

from larecs import EntityAccessor, Filter, World

comptime filter = Filter().read_write[Int]()


def reads(row: EntityAccessor[filter]) -> Bool:
    """Reads a component from a removal predicate."""
    return row.get[Int]() > 0


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    _ = world.add_entity(1)
    world.remove_entities[filter, reads]()
