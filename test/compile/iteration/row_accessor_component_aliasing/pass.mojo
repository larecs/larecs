# COMPILE-PASS

from larecs import Components
from larecs.archetype import Archetype


comptime both = Components.read_write[Int32, Int64]()


def add(mut target: Int32, mut source: Int64):
    """Moves a value from one component into another.

    Args:
        target: Component to add to.
        source: Component to take the value from.
    """
    target += Int32(source)
    source = 0


def update(mut archetype: Archetype[Int32, Int64]) raises:
    """Passes different components of one row to mutable parameters.

    Args:
        archetype: Archetype that owns the row.
    """
    var row = archetype.get_row_accessor[both](0)
    add(row.get[Int32](), row.get[Int64]())


def main():
    """Provides the entry point for the compile-only fixture."""
