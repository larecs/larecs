# COMPILE-FAIL: use of uninitialized value 'owner'

from larecs.sync import AtomicValue


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[DType.uint32](0)
    var view = owner.write_view()
    var moved = owner^
    _ = view.load()
