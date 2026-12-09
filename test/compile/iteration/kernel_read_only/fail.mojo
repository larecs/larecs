# COMPILE-FAIL: expression must be mutable

from larecs import Components, KernelContext


def kernel(
    context: KernelContext[Components.read_write[Int32, Int64].read[Int8]()]
):
    """Attempts to update a read-only component.

    Args:
        context: Kernel context with read-only and writable components.
    """
    for entity in context:
        entity.get[Int8]() += 1


def main():
    """Provides the entry point for the compile-only fixture."""
