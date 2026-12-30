# COMPILE-FAIL: T must be declared in required_resources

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
        Components.read_write[Int32](), Resources.read[Samples]()
    ]
):
    _ = context.resources.get[Samples.KernelView]()


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Samples]]()
    world.run[bad]()
