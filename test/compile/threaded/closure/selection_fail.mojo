# COMPILE-FAIL: Value-taking kernel callables require ExecutionBackend.HOST
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    ComponentTypes,
)


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32]]()
    var calls = 0

    def kernel(rows: KernelContext[Components.read_write[Int32]()]) {mut calls}:
        calls += 1

    var selection = world._empty_batch()
    selection.run[backend=ExecutionBackend.HOST_THREADED](kernel)
