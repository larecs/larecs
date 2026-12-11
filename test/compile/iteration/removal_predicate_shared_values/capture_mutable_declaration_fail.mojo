# COMPILE-FAIL: Removal predicates can only read captures

from larecs import (
    EntityAccessor,
    Filter,
    PredicateContext,
    World,
)
from larecs.experimental import (
    Captures,
    MutCapture,
    mut_capture,
)

comptime filter = Filter().read[Int]()
comptime shared = Captures[MutCapture["limit", Int]]()


def predicate(
    row: EntityAccessor[filter], context: PredicateContext[captures=shared]
) -> Bool:
    """Declares a mutable capture."""
    return context.capture.get["limit"]() > 0


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    _ = world.add_entity(1)
    var limit = 1
    world.remove_entities[filter, predicate](mut_capture["limit"](limit))
