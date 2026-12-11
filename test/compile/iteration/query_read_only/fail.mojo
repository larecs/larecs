# COMPILE-FAIL: expression must be mutable

from larecs import Components
from larecs.host_storage import HostStorage


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var storage = HostStorage[Int]()
    _ = storage.add_entity(1)
    for row in storage.query[Components.read_write[Int]()]():
        row.get[Int]() = 2
