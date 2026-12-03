# COMPILE-FAIL: use of uninitialized value 'guard'

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.write_view()
    var result = view.try_write()
    var guard = result^.take()
    ref payload = guard.value()
    guard^.release()
    payload += 1
