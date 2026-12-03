# COMPILE-PASS

from larecs.bitmask import _BitMaskIndexIter


def main():
    """Binds the type without constructing a value."""
    var value: _BitMaskIndexIter[256]
