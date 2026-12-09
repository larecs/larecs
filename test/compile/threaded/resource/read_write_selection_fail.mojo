# COMPILE-FAIL: Threaded resources require explicit read access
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
        Filter().read_write[Int32](), Resources.read_write[Int32](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var value = Int32(1)
    var selection = context._empty_selection()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
