# COMPILE-FAIL: value has no attribute 'copy'

from larecs import Components, KernelContext
from larecs.experimental import Captures, MutCapture


def kernel(
    context: KernelContext[
        Components.read_write[Int32](),
        captures=Captures[MutCapture["value", Int32]](),
    ]
):
    """Copies the accessor, whose references would escape the aliasing check.

    Args:
        context: Kernel context with one mutable capture.
    """
    var other = context.capture.copy()
    other.get["value"]() += 1


def main():
    """Provides the entry point for the compile-only fixture."""
