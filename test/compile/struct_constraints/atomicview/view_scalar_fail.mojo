# COMPILE-FAIL: invalid bindings for 'AtomicView'
# COMPILE-FAIL: constraint declared here

from larecs.sync import AtomicView


def main():
    """Binds the type without constructing a value."""
    var value: AtomicView[False, UInt64, ImmUntrackedOrigin]
