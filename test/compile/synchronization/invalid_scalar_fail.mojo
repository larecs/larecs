# COMPILE-FAIL: invalid bindings for 'AtomicValue'

from larecs.sync import AtomicValue


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[UInt64](0)
