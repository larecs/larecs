# COMPILE-FAIL: Value-taking kernel callables require ExecutionBackend.HOST
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var calls = 0

    def kernel(rows: KernelContext[Filter().read_write[Int32]()]) {mut calls}:
        calls += 1

    var selection = context._empty_selection()
    selection.run[backend=ExecutionBackend.HOST_THREADED](kernel)
