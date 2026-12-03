# COMPILE-FAIL: expression must be mutable

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.read_view()
    var result = view.try_read()
    var guard = result^.take()
    guard.value() = 1
