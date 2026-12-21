# COMPILE-FAIL: UndeclaredCaptureName["other"]

from larecs import (
    ComponentTypes,
    EntityAccessor,
    Components,
    PredicateContext,
    World,
)
from larecs.experimental import Captures, ReadCapture, read_capture

comptime filter = Components.read[Int]()
comptime shared = Captures[ReadCapture["limit", Int]]()


def predicate(
    row: EntityAccessor[filter], context: PredicateContext[captures=shared]
) -> Bool:
    """Reads an undeclared capture."""
    return context.capture.get["other"]() > 0


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    _ = world.add_entity(1)
    var limit = 1
    world.remove_entities[filter, predicate](read_capture["limit"](limit))
