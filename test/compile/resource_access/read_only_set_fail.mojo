# COMPILE-FAIL: Read resources cannot be set

from larecs import World, KernelContext, Components, Resources
from utils.resource_access_fixtures import Plain


def bad(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read[Plain]()
    ]
):
    context.resources.set[Plain](Plain(9))


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    world.run[bad]()
