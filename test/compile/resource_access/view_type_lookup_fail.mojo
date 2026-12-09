# COMPILE-FAIL: T must be part of the kernel's required_resources

from larecs import World, SystemContext, KernelContext, Filter, Resources
from utils.resource_access_fixtures import Samples


def bad(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read[Samples]()
    ]
):
    _ = context.resources.get[Samples.KernelView]()


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[bad]()
