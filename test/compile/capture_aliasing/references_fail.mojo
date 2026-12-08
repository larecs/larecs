# COMPILE-FAIL: aliasing values passed mutably
# KNOWN-FAILURE: Larecs allows overlapping mutable borrows of a capture.

from larecs import (
    Captures,
    ExecutionBackend,
    Filter,
    KernelContext,
    MutCapture,
    SystemContext,
    World,
    mut_capture,
)


def update(mut first: Int32, mut second: Int32):
    """Updates two independently borrowed values.

    Args:
        first: First value to increment.
        second: Second value to increment.
    """
    first += 1
    second += 1


def aliasing_kernel(
    context: KernelContext[
        Filter().read_write[Int32](), captures=Captures[MutCapture[Int32]]()
    ]
):
    """Creates two references to one capture and borrows them together.

    Args:
        context: Kernel context with one mutable capture.
    """
    ref first = context.capture.get[0]()
    ref second = context.capture.get[0]()
    update(first, second)


def main() raises:
    """Instantiates the host kernel with a mutable local capture.

    Raises:
        Error: If host dispatch fails.
    """
    var world = World[Int32]()
    var context = SystemContext(world)
    var value = Int32(0)
    context.run[aliasing_kernel, backend=ExecutionBackend.HOST](
        mut_capture(value)
    )
