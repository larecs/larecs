# COMPILE-FAIL: expression must be mutable

from larecs import (
    ComponentTypes,
    EntityAccessor,
    Components,
    PredicateContext,
    Resources,
    World,
)

comptime filter = Components.read[Int]()
comptime shared = Resources.read[Float64]()


def predicate(
    row: EntityAccessor[filter], context: PredicateContext[shared]
) -> Bool:
    """Attempts to assign a resource."""
    context.resources.get[Float64]() = 2
    return True


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    world.resources.add(Float64(1))
    _ = world.add_entity(1)
    world.remove_entities[filter, predicate]()
