# COMPILE-FAIL: 'AtomicValue' declared here

from larecs.sync import AtomicValue


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[DType.uint64](0)
