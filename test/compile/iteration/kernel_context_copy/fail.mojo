# COMPILE-FAIL: value has no attribute 'copy'

from larecs import Components, KernelContext


def kernel(context: KernelContext[Components.read_write[Int32]()]):
    """Copies a context, whose references would escape the aliasing check.

    Args:
        context: Kernel context with a writable component.
    """
    var other = context.copy()
    for entity in other:
        entity.get[Int32]() += 1


def main():
    """Provides the entry point for the compile-only fixture."""
