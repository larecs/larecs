# COMPILE-FAIL: invalid bindings for 'AtomicValue'
# COMPILE-FAIL: constraint declared here

from larecs.sync import AtomicValue


def main():
    """Binds the type without constructing a value."""
    var value: AtomicValue[Float32]
