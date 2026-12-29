# COMPILE-FAIL: Read resources cannot be set

from larecs import (
    ComponentTypes,
    EntityAccessor,
    Components,
    PredicateContext,
    Resources,
    ResourceTypes,
    World,
)

comptime filter = Components.read[Int]()
comptime shared = Resources.read[Float64]()


def predicate(
    row: EntityAccessor[filter], context: PredicateContext[shared]
) -> Bool:
    """Attempts to store a resource."""
    context.resources.set[Float64](2)
    return True


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int], ResourceTypes[Float64]]()
    world.resources.add(Float64(1))
    _ = world.add_entity(1)
    world.remove_entities[filter, predicate]()
