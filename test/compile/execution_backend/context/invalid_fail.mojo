# COMPILE-FAIL: Invalid execution backend

from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter


def kernel(rows: KernelContext[Filter().read_write[Int32]()]):
    """Accepts the rows for the backend contract."""
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[kernel, backend=ExecutionBackend(99)]()
