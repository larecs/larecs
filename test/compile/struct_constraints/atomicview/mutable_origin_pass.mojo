# COMPILE-PASS

from larecs.sync import AtomicView


def main():
    """Binds the type without constructing a value."""
    var value: AtomicView[False, DType.uint32, MutUntrackedOrigin]
