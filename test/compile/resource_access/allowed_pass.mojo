# COMPILE-PASS

from larecs import (
    World,
    KernelContext,
    Components,
    Resources,
    ComponentTypes,
    ResourceTypes,
)
from larecs.resource import _validate_resource_spec
from utils.resource_access_fixtures import Counter, Plain, Samples


def read_plain(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read[Plain]()
    ]
):
    """Reads a plain resource."""
    _ = context.resources.get[Plain]().value


def write_plain(
    context: KernelContext[
        Components.read_write[Int32](), Resources.write[Plain]()
    ]
):
    """Replaces a write-only plain resource."""
    context.resources.set[Plain](Plain(9))


def update_plain(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read_write[Plain]()
    ]
):
    """Updates a plain resource in place."""
    context.resources.get[Plain]().value = 9


def read_samples(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read[Samples]()
    ]
):
    """Reads an adapted resource through its view."""
    _ = context.resources.get[Samples]()


def update_counter(
    context: KernelContext[
        Components.read_write[Int32](), Resources.read_write[Counter]()
    ]
):
    """Writes through a sequential host adapter's mutable view."""
    context.resources.get[Counter]().value[] = 9


def main() raises:
    """Instantiates the allowed counterparts of the resource access contracts.
    """
    _validate_resource_spec[Resources.read[Plain]().read[Samples](), True]()
    var world = World[
        ComponentTypes[Int32], ResourceTypes[Plain, Samples, Counter]
    ]()
    world.run[read_plain]()
    world.run[write_plain]()
    world.run[update_plain]()
    world.run[read_samples]()
    world.run[update_counter]()
