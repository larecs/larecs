# COMPILE-FAIL: is not declared by the world; add it to ResourceTypes[...]

from larecs import (
    Components,
    ComponentTypes,
    KernelContext,
    Resources,
    ResourceTypes,
    World,
)


def scale(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read[Float64]()
    ]
):
    """Reads a resource type the world does not declare.

    Args:
        context: Matching rows and the undeclared resource.
    """
    pass


def main() raises:
    """Runs a kernel whose resource the world does not declare."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Int]]()
    world.run[scale]()
