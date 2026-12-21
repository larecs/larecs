# COMPILE-FAIL: aliasing values passed mutably

from larecs import Components, KernelContext


def swap(mut left: Int32, mut right: Int32):
    """Swaps two component values.

    Args:
        left: First value to swap.
        right: Second value to swap.
    """
    left, right = right, left


def kernel(
    context: KernelContext[Components.read_write[Int32, Int64].read[Int8]()]
):
    """Passes one component from nested loops to two mutable parameters.

    Args:
        context: Kernel context with read-only and writable components.
    """
    for outer in context:
        for inner in context:
            swap(outer.get[Int32](), inner.get[Int32]())


def main():
    """Provides the entry point for the compile-only fixture."""
