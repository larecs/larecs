# COMPILE-PASS

from larecs import Components, KernelContext


def kernel(
    context: KernelContext[
        Components.read[Int32, Int64].write[Int64].read_write[Int64, Int8]()
    ]
):
    """Writes a component that several selectors mention.

    Args:
        context: Kernel context whose merged filter grants write access.
    """
    for entity in context:
        entity.get[Int64]() += Int64(entity.get[Int32]())


def main():
    """Provides the entry point for the compile-only fixture."""
