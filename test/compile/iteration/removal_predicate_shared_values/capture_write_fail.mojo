# COMPILE-FAIL: expression must be mutable

from larecs import (
    EntityAccessor,
    Filter,
    PredicateContext,
    World,
)
from larecs.experimental import Captures, ReadCapture, read_capture

comptime filter = Filter().read[Int]()
comptime shared = Captures[ReadCapture[Int]]()


def predicate(
    row: EntityAccessor[filter], context: PredicateContext[captures=shared]
) -> Bool:
    """Attempts to assign a capture."""
    context.capture.get[0]() = 2
    return True


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    _ = world.add_entity(1)
    var limit = 1
    world.remove_entities[filter, predicate](read_capture(limit))
