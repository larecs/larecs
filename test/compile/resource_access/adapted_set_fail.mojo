# COMPILE-FAIL: DevicePassableResource kernels write through views, not set

from larecs import World, SystemContext, KernelContext, Filter, Resources
from utils.resource_access_fixtures import Counter


def bad(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read_write[Counter]()
    ]
):
    context.resources.set[Counter](Counter(1))


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[bad]()
