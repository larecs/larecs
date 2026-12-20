# COMPILE-FAIL: This accessor borrows its components immutably

from larecs import EntityAccessor, Components, World, ComponentTypes

comptime filter = Components.read_write[Int]()


def writes(row: EntityAccessor[filter]) -> Bool:
    """Attempts to store a component from a removal predicate."""
    row.set[Int](2)
    return True


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    _ = world.add_entity(1)
    world.remove_entities[filter, writes]()
