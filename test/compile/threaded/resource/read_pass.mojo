# COMPILE-PASS
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    SystemContext,
    KernelContext,
    Filter,
    Resources,
    Captures,
)


def kernel(
    rows: KernelContext[
        Filter().read_write[Int32](), Resources.read[Int32](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates threaded runs that read a plain resource."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
    var selection = context._empty_selection()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
