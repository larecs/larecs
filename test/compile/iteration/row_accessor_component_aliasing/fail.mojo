# COMPILE-FAIL: aliasing values passed mutably

from larecs import Components
from larecs.archetype import Archetype


comptime both = Components.read_write[Int32, Int64]()


def swap(mut left: Int32, mut right: Int32):
    """Swaps two component values.

    Args:
        left: First value to swap.
        right: Second value to swap.
    """
    left, right = right, left


def update(mut archetype: Archetype[Int32, Int64]) raises:
    """Passes one component of a row to two mutable parameters.

    Args:
        archetype: Archetype that owns the row.
    """
    var row = archetype.get_row_accessor[both](0)
    swap(row.get[Int32](), row.get[Int32]())


def main():
    """Provides the entry point for the compile-only fixture."""
