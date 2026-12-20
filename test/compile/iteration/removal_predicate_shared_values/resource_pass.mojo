# COMPILE-PASS

from larecs import (
    ResourceTypes,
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
    """Reads a declared resource."""
    return context.resources.get[Float64]() > 0


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[
        ComponentTypes[Int], ResourceTypes[SIMD[DType.float64, 1]]
    ]()
    world.resources.add(Float64(1))
    _ = world.add_entity(1)
    world.remove_entities[filter, predicate]()
