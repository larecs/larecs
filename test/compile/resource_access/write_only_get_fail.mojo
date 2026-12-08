# COMPILE-FAIL: Write-only resources provide set, not get

from larecs import World, SystemContext, KernelContext, Filter, Resources
from utils.resource_access_fixtures import Plain


def bad(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.write[Plain]()
    ]
):
    _ = context.resources.get[Plain]()


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[bad]()
