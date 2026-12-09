# COMPILE-FAIL: Threaded execution does not support captures
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    SystemContext,
    KernelContext,
    Filter,
    Resources,
    Captures,
    ReadCapture,
    read_capture,
)


def kernel(
    rows: KernelContext[
        Filter().read_write[Int32](),
        Resources(),
        Captures[ReadCapture[Int32]](),
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var value = Int32(1)
    context.run[kernel, backend=ExecutionBackend.HOST_THREADED](
        read_capture(value)
    )
