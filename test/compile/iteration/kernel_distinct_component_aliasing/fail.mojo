# COMPILE-FAIL: aliasing values passed mutably

from larecs import Components, KernelContext


def add(mut target: Int32, mut source: Int64):
    """Adds one component value to another.

    Args:
        target: Value to increment.
        source: Component borrowed mutably by the call.
    """
    target += source.cast[DType.int32]()


def kernel(
    context: KernelContext[Components.read_write[Int32, Int64].read[Int8]()]
):
    """Passes different components with the same origin to mutable parameters.

    Args:
        context: Kernel context with read-only and writable components.
    """
    for entity in context:
        add(entity.get[Int32](), entity.get[Int64]())


def main():
    """Provides the entry point for the compile-only fixture."""
