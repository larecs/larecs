# COMPILE-PASS

from larecs import World, SystemContext, KernelContext, Filter, Resources
from larecs.resource import _validate_resource_spec
from utils.resource_access_fixtures import Counter, Plain, Samples


def read_plain(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read[Plain]()
    ]
):
    """Reads a plain resource."""
    _ = context.resources.get[Plain]().value


def write_plain(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.write[Plain]()
    ]
):
    """Replaces a write-only plain resource."""
    context.resources.set[Plain](Plain(9))


def update_plain(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read_write[Plain]()
    ]
):
    """Updates a plain resource in place."""
    context.resources.get[Plain]().value = 9


def read_samples(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read[Samples]()
    ]
):
    """Reads an adapted resource through its view."""
    _ = context.resources.get[Samples]()


def update_counter(
    context: KernelContext[
        Filter().read_write[Int32](), Resources.read_write[Counter]()
    ]
):
    """Writes through a sequential host adapter's mutable view."""
    context.resources.get[Counter]().value[] = 9


def main() raises:
    """Instantiates the allowed counterparts of the resource access contracts.
    """
    _validate_resource_spec[Resources.read[Plain]().read[Samples](), True]()
    var world = World[Int32]()
    var context = SystemContext(world)
    context.run[read_plain]()
    context.run[write_plain]()
    context.run[update_plain]()
    context.run[read_samples]()
    context.run[update_counter]()
