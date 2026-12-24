# COMPILE-PASS

from larecs.sync import AtomicValue


def main():
    """Binds the type without constructing a value."""
    var value: AtomicValue[DType.uint32]
