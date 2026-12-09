# COMPILE-FAIL: Read resources cannot be set

from larecs import World, SystemContext, KernelContext, Filter, Resources
from utils.resource_access_fixtures import Plain


def bad(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read[Plain]()
    ]
):
    context.resources.set[Plain](Plain(9))


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[bad]()
