# COMPILE-FAIL: DevicePassableResource mutable access requires Adapter.supports_mutation
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    SystemContext,
    KernelContext,
    Filter,
    Resources,
    Captures,
    BufferResource,
)


def kernel(
    rows: KernelContext[
        Filter().read_write[Int32](),
        Resources.write[BufferResource[DType.int32]](),
        Captures(),
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var value = Int32(1)
    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
