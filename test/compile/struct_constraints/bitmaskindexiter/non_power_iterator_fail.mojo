# COMPILE-FAIL: '_BitMaskIndexIter' declared here
# COMPILE-FAIL: constraint declared here

from larecs.bitmask import _BitMaskIndexIter


def main():
    """Binds the type without constructing a value."""
    var value: _BitMaskIndexIter[24]
