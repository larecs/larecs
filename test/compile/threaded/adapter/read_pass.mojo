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
from utils.resource_access_fixtures import Counter


def kernel(
    rows: KernelContext[
        Components.read_write[Int32](), Resources.read[Counter](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates threaded runs that read a sequentially mutable adapter."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Counter]]()
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
    var selection = world._empty_batch()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
