# COMPILE-PASS

from larecs import Components, KernelContext


def kernel(
    context: KernelContext[Components.read_write[Int32, Int64].read[Int8]()]
):
    """Updates a writable component using a read-only component.

    Args:
        context: Kernel context with read-only and writable components.
    """
    for entity in context:
        entity.get[Int32]() += entity.get[Int8]().cast[DType.int32]()


def main():
    """Provides the entry point for the compile-only fixture."""
