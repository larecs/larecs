# COMPILE-FAIL: use of uninitialized value 'read_guard'

from larecs.sync import Synchronized


def main():
    """Instantiates the contract under test."""
    var owner = Synchronized[UInt32](0)
    var view = owner.read_view()
    var result = view.try_read()
    var read_guard = result^.take()
    ref payload = read_guard.value()
    read_guard^.release()
    print(payload)
