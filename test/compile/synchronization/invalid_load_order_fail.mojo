# COMPILE-FAIL: Invalid atomic load ordering

from larecs.sync import AtomicValue
from std.atomic import Ordering


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[DType.uint32](0)
    var view = owner.read_view()
    _ = view.load[Ordering.RELEASE]()
