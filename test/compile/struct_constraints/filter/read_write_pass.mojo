# COMPILE-PASS

from larecs.filter import Components


def main():
    """Binds the type without constructing a value."""
    var value: Components.read[Int].write[Int]
