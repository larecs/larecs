# COMPILE-FAIL: Invalid atomic update ordering

from larecs.sync import AtomicValue
from std.atomic import Ordering


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[UInt32](0)
    var view = owner.write_view()
    _ = view.fetch_add[Ordering.SEQUENTIAL](1)
