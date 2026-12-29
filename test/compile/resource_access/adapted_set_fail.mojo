# COMPILE-FAIL: DevicePassableResource kernels write through views, not set

from larecs import (
    World,
    KernelContext,
    Components,
    Resources,
    ComponentTypes,
    ResourceTypes,
)
from utils.resource_access_fixtures import Counter


def bad(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read_write[Counter]()
    ]
):
    context.resources.set[Counter](Counter(1))


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Counter]]()
    world.run[bad]()
