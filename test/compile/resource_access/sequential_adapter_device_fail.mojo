# COMPILE-FAIL: Device or threaded mutable adapted access requires Adapter.supports_concurrent_mutation

from larecs import (
    ComponentTypes,
    World,
    KernelContext,
    Components,
    Resources,
    ExecutionBackend,
    ResourceTypes,
)
from utils.resource_access_fixtures import Counter


def bad(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read_write[Counter]()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Counter]]()
    world.run[bad, backend=ExecutionBackend.DEVICE]()
