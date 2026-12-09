# COMPILE-FAIL: Value-taking kernel callables require ExecutionBackend.HOST

from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var calls = 0

    def closure(rows: KernelContext[Filter().read_write[Int32]()]) {mut calls}:
        calls += 1

    context.run[backend=ExecutionBackend.DEVICE](closure)
