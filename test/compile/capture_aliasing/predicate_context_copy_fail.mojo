# COMPILE-FAIL: value has no attribute 'copy'

from larecs import Components, EntityAccessor, PredicateContext
from larecs.experimental import Captures, ReadCapture


def predicate(
    entity: EntityAccessor[Components.read[Int32]()],
    context: PredicateContext[captures=Captures[ReadCapture["limit", Int32]]()],
) -> Bool:
    """Copies the context of a removal predicate.

    Args:
        entity: The entity to test.
        context: Predicate context with one capture.

    Returns:
        Whether the entity's value exceeds the captured limit.
    """
    var other = context.copy()
    return entity.get[Int32]() > other.capture.get["limit"]()


def main():
    """Provides the entry point for the compile-only fixture."""
