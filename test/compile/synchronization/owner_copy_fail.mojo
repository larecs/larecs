# COMPILE-FAIL: value has no attribute 'copy'

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var copy = owner.copy()
