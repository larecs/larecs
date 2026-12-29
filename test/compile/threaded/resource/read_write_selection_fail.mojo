# COMPILE-FAIL: Threaded resources require explicit read access
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ComponentTypes,
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    Resources,
    ResourceTypes,
)
from larecs.experimental import (
    Captures,
)


def kernel(
    rows: KernelContext[
        Components.read_write[Int32](),
        Resources.read_write[Int32](),
        Captures(),
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Int32]]()
    var value = Int32(1)
    var selection = world._empty_batch()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
