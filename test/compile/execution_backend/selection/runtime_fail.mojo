# COMPILE-FAIL: cannot use a dynamic value in a parameter list

from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter


def kernel(rows: KernelContext[Filter().read_write[Int32]()]):
    """Accepts the rows for the backend contract."""
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var selection = context._empty_selection()
    var backend = ExecutionBackend.HOST
    selection.run[kernel, backend=backend]()
