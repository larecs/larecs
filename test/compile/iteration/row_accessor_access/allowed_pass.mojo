# COMPILE-PASS

from larecs import Components
from larecs.archetype import Archetype
from larecs.bitmask import BitMask
from larecs.entity import Entity
from larecs.host_storage import HostStorage


def main() raises:
    """Uses each access mode in the direction the filter declares."""
    var storage = HostStorage[Int, Float32]()
    _ = storage.add_entity(1, Float32(2))
    for row in storage.query[Components.read_write[Int].read[Float32]()]():
        print(row.get[Int](), row.get[Float32]())

    var archetype = Archetype[Int, Float32](0, BitMask(0, 1))
    var index = archetype.add_entity(Entity(1, 0))
    var row = archetype.get_row_accessor[
        Components.read_write[Int].write[Float32]()
    ](index)
    row.set(Int(3))
    row.set(Float32(4))
    row.get[Int]() += 1
    print(row.get[Int]())

    # A write after a read of the same component, in several steps.
    var mixed = archetype.get_row_accessor[
        Components.read[Float32].write[Float32].read[Int]()
    ](index)
    mixed.get[Float32]() = 5
    print(mixed.get[Float32](), mixed.get[Int]())
