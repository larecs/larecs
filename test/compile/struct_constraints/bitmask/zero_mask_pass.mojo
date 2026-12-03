# COMPILE-PASS

from larecs.bitmask import _BitMask


def main():
    """Binds the type without constructing a value."""
    var value: _BitMask[256]
