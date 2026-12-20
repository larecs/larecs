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
    MutCapture,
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
        Components.read_write[Int32](),
        captures=Captures[
            MutCapture["first", Int32], MutCapture["second", Int32]
        ](),
    ]
):
    """Passes two independent captures to mutable parameters.

    Args:
        context: Kernel context with two mutable captures.
    """
    update(context.capture.get["first"](), context.capture.get["second"]())


def main() raises:
    """Instantiates the host kernel with two mutable local captures.

    Raises:
        Error: If host dispatch fails.
    """
    var world = World[ComponentTypes[Int32]]()
    var first = Int32(0)
    var second = Int32(1)
    world.run[update_distinct_captures, backend=ExecutionBackend.HOST](
        mut_capture["first"](first), mut_capture["second"](second)
    )
