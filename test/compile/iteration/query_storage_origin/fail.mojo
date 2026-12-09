# COMPILE-FAIL: origin

from larecs import Components
from larecs.host_storage import HostStorage
from larecs.iteration import LockedEntityRange


def bad(
    mut storage: HostStorage[Int],
) raises -> LockedEntityRange[
    ImmOrigin(origin_of(storage._archetypes)),
    origin_of(storage._locks),
    Int,
    row_filter=Components.read_write[Int](),
]:
    """Returns the range used to check its origin."""
    var local = HostStorage[Int]()
    return local.query[Components.read_write[Int]()]()


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var storage = HostStorage[Int]()
    var rows = bad(storage)
    print(len(rows))
