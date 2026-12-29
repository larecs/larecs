# COMPILE-FAIL: Write-only resources provide set, not get

from larecs import (
    World,
    KernelContext,
    Components,
    Resources,
    ComponentTypes,
    ResourceTypes,
)
from utils.resource_access_fixtures import Plain


def bad(
    context: KernelContext[
        Components.read_write[Int32](), Resources.write[Plain]()
    ]
):
    _ = context.resources.get[Plain]()


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Plain]]()
    world.run[bad]()
