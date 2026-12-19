# COMPILE-FAIL: use of uninitialized value 'write_guard'

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.write_view()
    var result = view.try_write()
    var write_guard = result^.take()
    ref payload = write_guard.value()
    write_guard^.release()
    payload += 1
