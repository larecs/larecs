# COMPILE-FAIL: T must be part of the kernel's required_resources

from larecs import (
    EntityAccessor,
    Filter,
    PredicateContext,
    Resources,
    World,
)

comptime filter = Filter().read[Int]()
comptime shared = Resources.read[Float64]()


def predicate(
    row: EntityAccessor[filter], context: PredicateContext[shared]
) -> Bool:
    """Reads an undeclared resource."""
    return context.resources.get[Int]() > 0


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    world.resources.add(Float64(1))
    _ = world.add_entity(1)
    world.remove_entities[filter, predicate]()
