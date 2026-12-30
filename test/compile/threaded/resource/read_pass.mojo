# COMPILE-PASS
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
        Components.read_write[Int32](), Resources.read[Int32](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates threaded runs that read a plain resource."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Int32]]()
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
    var selection = world._empty_batch()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
