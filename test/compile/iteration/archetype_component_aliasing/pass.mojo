# COMPILE-PASS

from larecs.archetype import Archetype


def add(mut target: Int32, mut source: Int64):
    """Moves a value from one component into another.

    Args:
        target: Component to add to.
        source: Component to take the value from.
    """
    target += Int32(source)
    source = 0


def update(mut archetype: Archetype[Int32, Int64]) raises:
    """Passes different columns of one archetype to mutable parameters.

    Args:
        archetype: Archetype that owns both columns.
    """
    add(archetype.get_component[Int32](0), archetype.get_component[Int64](0))


def main():
    """Provides the entry point for the compile-only fixture."""
