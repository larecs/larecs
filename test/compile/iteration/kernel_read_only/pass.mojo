# COMPILE-PASS

from larecs import Components, KernelContext


def kernel(
    context: KernelContext[Components.read_write[Int32, Int64].read[Int8]()]
):
    """Updates a component declared writable.

    Args:
        context: Kernel context with read-only and writable components.
    """
    for entity in context:
        entity.get[Int64]() += 1


def main():
    """Provides the entry point for the compile-only fixture."""
