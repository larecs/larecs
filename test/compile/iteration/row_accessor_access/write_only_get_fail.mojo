# COMPILE-FAIL: declared write-only by this accessor's filter

from larecs import Filter
from larecs.host_storage import HostStorage


def main() raises:
    """Reads a component that the filter declares write-only."""
    var storage = HostStorage[Int]()
    _ = storage.add_entity(1)
    for row in storage.query[Filter().write[Int]()]():
        print(row.get[Int]())
