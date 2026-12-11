# MOJO_BUILD_ARGS: -g -DASSERT=all
# RUN-FAIL: index 1 is out of bounds, valid range is 0 to 0
# RUN-SIGNAL: any

from larecs.archetype import Archetype
from larecs.bitmask import BitMask
from larecs.entity import Entity


def main() raises:
    """Reads one row past the end of an archetype in a debug build.

    A failed `check_bounds` aborts the process instead of raising, so
    `TestSuite` cannot observe it; this fixture asserts the abort instead.
    """
    var archetype = Archetype[Int](0, BitMask(0))
    _ = archetype.add_entity(Entity(1, 0))
    _ = archetype.get_entity(1)
