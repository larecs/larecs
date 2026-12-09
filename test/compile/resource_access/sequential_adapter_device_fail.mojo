# COMPILE-FAIL: Device or threaded mutable adapted access requires Adapter.supports_concurrent_mutation

from larecs import (
    World,
    SystemContext,
    KernelContext,
    Filter,
    Resources,
    ExecutionBackend,
)
from utils.resource_access_fixtures import Counter


def bad(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read_write[Counter]()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[bad, backend=ExecutionBackend.DEVICE]()
