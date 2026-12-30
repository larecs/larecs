# COMPILE-FAIL: DevicePassableResource mutable access requires Adapter.supports_mutation

from larecs import (
    World,
    KernelContext,
    Components,
    Resources,
    ComponentTypes,
    ResourceTypes,
)
from utils.resource_access_fixtures import Samples


def bad(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read_write[Samples]()
    ]
):
    """Declares mutable access to the read-only adapter."""
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Samples]]()
    world.run[bad]()
