# COMPILE-PASS
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    KernelContext,
    Filter,
    Resources,
)
from larecs.experimental import (
    Captures,
)
from utils.resource_access_fixtures import Counter


def kernel(
    rows: KernelContext[
        Filter().read_write[Int32](), Resources.read[Counter](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates threaded runs that read a sequentially mutable adapter."""
    var world = World[Int32]()
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
    var selection = world._empty_batch()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
