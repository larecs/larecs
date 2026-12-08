# COMPILE-FAIL: use of uninitialized value 'world'
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter


def kernel(rows: KernelContext[Filter().read_write[Int32]()]):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var moved = world^
    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
