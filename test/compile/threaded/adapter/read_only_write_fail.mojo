# COMPILE-FAIL: DevicePassableResource mutable access requires Adapter.supports_mutation
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ComponentTypes,
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    Resources,
    BufferResource,
    ResourceTypes,
)
from larecs.experimental import (
    Captures,
)


def kernel(
    rows: KernelContext[
        Components.read_write[Int32](),
        Resources.write[BufferResource[DType.int32]](),
        Captures(),
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[
        ComponentTypes[Int32], ResourceTypes[BufferResource[DType.int32]]
    ]()
    var value = Int32(1)
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
