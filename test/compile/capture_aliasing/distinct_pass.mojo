# COMPILE-PASS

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


def update_distinct_captures(
    context: KernelContext[
        Filter().read_write[Int32](),
        captures=Captures[MutCapture[Int32], MutCapture[Int32]](),
    ]
):
    """Passes two independent captures to mutable parameters.

    Args:
        context: Kernel context with two mutable captures.
    """
    update(context.capture.get[0](), context.capture.get[1]())


def main() raises:
    """Instantiates the host kernel with two mutable local captures.

    Raises:
        Error: If host dispatch fails.
    """
    var world = World[Int32]()
    var context = SystemContext(world)
    var first = Int32(0)
    var second = Int32(1)
    context.run[update_distinct_captures, backend=ExecutionBackend.HOST](
        mut_capture(first), mut_capture(second)
    )
