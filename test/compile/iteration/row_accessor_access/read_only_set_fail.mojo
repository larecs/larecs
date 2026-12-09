# COMPILE-FAIL: declared read-only by this accessor's filter

from larecs import Components
from larecs.archetype import Archetype
from larecs.bitmask import BitMask
from larecs.entity import Entity


def main() raises:
    """Overwrites a component that the filter declares read-only."""
    var archetype = Archetype[Int](0, BitMask(0))
    var index = archetype.add_entity(Entity(1, 0))
    var row = archetype.get_row_accessor[Components.read[Int]()](index)
    row.set(Int(2))
