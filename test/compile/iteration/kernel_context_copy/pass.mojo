# COMPILE-PASS

from larecs import Components, KernelContext


def kernel(context: KernelContext[Components.read_write[Int32]()]):
    """Iterates a context twice without copying it.

    Args:
        context: Kernel context with a writable component.
    """
    for _ in range(2):
        for entity in context:
            entity.get[Int32]() += 1


def main():
    """Provides the entry point for the compile-only fixture."""
