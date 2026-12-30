# COMPILE-FAIL: Device or threaded mutable adapted access requires Adapter.supports_concurrent_mutation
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
        Components.read_write[Int32](), Resources.write[Counter](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Counter]]()
    var value = Int32(1)
    var selection = world._empty_batch()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
