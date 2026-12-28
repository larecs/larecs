# COMPILE-PASS

from larecs import (
    ComponentTypes,
    ExecutionBackend,
    Components,
    KernelContext,
    World,
)
from larecs.experimental import (
    Captures,
    ReadCapture,
    read_capture,
)


def compare(first: Int32, second: Int32) -> Bool:
    """Reads two borrowed values.

    Args:
        first: First value to read.
        second: Second value to read.

    Returns:
        Whether the values are equal.
    """
    return first == second


def shared_read_kernel(
    context: KernelContext[
        Components.read_write[Int32](),
        captures=Captures[ReadCapture["value", Int32]](),
    ]
):
    """Passes one read-only capture to two read-only parameters.

    Args:
        context: Kernel context with one read-only capture.
    """
    _ = compare(context.capture.get["value"](), context.capture.get["value"]())


def main() raises:
    """Instantiates the host kernel with a read-only local capture.

    Raises:
        Error: If host dispatch fails.
    """
    var world = World[ComponentTypes[Int32]]()
    var value = Int32(0)
    world.run[shared_read_kernel, backend=ExecutionBackend.HOST](
        read_capture["value"](value)
    )
