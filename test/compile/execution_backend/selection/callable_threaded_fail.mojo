# COMPILE-FAIL: Value-taking kernel callables require ExecutionBackend.HOST

from larecs import (
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    ComponentTypes,
)


def kernel(rows: KernelContext[Components.read_write[Int32]()]):
    """Accepts the rows for the backend contract."""
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32]]()
    var selection = world._empty_batch()
    selection.run[backend=ExecutionBackend.HOST_THREADED](kernel)
