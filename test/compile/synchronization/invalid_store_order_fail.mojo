# COMPILE-FAIL: Invalid atomic store ordering

from larecs.sync import AtomicValue
from std.atomic import Ordering


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[DType.uint32](0)
    var view = owner.write_view()
    view.store[Ordering.ACQUIRE](1)
