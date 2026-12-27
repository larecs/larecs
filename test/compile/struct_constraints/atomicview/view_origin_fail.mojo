# COMPILE-FAIL: 'AtomicView' declared here
# COMPILE-FAIL: constraint declared here

from larecs.sync import AtomicView


def main():
    """Binds the type without constructing a value."""
    var value: AtomicView[True, DType.uint32, ImmUntrackedOrigin]
