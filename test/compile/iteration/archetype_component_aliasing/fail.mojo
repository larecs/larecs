# COMPILE-FAIL: aliasing values passed mutably

from larecs.archetype import Archetype


def swap(mut left: Int32, mut right: Int32):
    """Swaps two component values.

    Args:
        left: First value to swap.
        right: Second value to swap.
    """
    left, right = right, left


def update(mut archetype: Archetype[Int32, Int64]) raises:
    """Passes one column of an archetype to two mutable parameters.

    Args:
        archetype: Archetype that owns the column.
    """
    swap(archetype.get_component[Int32](0), archetype.get_component[Int32](1))


def main():
    """Provides the entry point for the compile-only fixture."""
