# COMPILE-PASS

from larecs import Components, KernelContext, World, ComponentTypes
from larecs.experimental import (
    Captures,
    ReadCapture,
    MutCapture,
    read_capture,
    mut_capture,
)


def kernel(
    context: KernelContext[
        Components.read_write[Int32](),
        captures=Captures[
            ReadCapture["factor", Int32],
            MutCapture["total", Int32],
        ](),
    ]
):
    """Reads and writes declared captures, bound in another order.

    Args:
        context: The matching rows and bound captures.
    """
    context.capture.get["total"]() += context.capture.get["factor"]()


def main() raises:
    """Instantiates the host kernel with its bindings.

    Raises:
        Error: If host dispatch fails.
    """
    var world = World[ComponentTypes[Int32]]()
    var factor = Int32(2)
    var total = Int32(0)
    world.run[kernel](
        mut_capture["total"](total),
        read_capture["factor"](factor),
    )
