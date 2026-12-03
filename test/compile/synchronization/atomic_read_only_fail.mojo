# COMPILE-FAIL: Atomic view is read-only

from larecs.sync import AtomicValue


def main():
    """Instantiates the contract under test."""
    var owner = AtomicValue[UInt32](0)
    var view = owner.read_view()
    view.store(1)
