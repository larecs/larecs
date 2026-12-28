# COMPILE-FAIL: value has no attribute 'copy'

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.write_view()
    var result = view.try_write()
    var write_guard = result^.take()
    var copy = write_guard.copy()
