# COMPILE-FAIL: use of uninitialized value 'world'
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    ComponentTypes,
)


def kernel(rows: KernelContext[Components.read_write[Int32]()]):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32]]()
    var batch = world.add_entities(Int32(1), count=1)
    var moved = world^
    batch.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
