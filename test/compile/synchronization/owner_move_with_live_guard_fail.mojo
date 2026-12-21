# COMPILE-FAIL: use of uninitialized value 'owner'

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.write_view()
    var result = view.try_write()
    var write_guard = result^.take()
    var moved = owner^
    print(write_guard.value())
