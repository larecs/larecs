# COMPILE-FAIL: Synchronized view is read-only

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.read_view()
    _ = view.try_write()
