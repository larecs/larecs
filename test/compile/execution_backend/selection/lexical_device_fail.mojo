# COMPILE-FAIL: Value-taking kernel callables require ExecutionBackend.HOST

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
    var selection = world._empty_batch()
    var calls = 0

    def closure(
        rows: KernelContext[Components.read_write[Int32]()],
    ) {mut calls}:
        calls += 1

    selection.run[backend=ExecutionBackend.DEVICE](closure)
