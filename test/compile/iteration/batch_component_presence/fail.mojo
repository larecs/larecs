# COMPILE-FAIL: Component type is not included by this accessor's filter

from larecs import World, ComponentTypes


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32, Int64]]()
    for row in world.storage.add_entities(Int32(2), count=1):
        print(row.get[Int64]())
