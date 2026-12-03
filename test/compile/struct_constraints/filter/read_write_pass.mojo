# COMPILE-PASS

from larecs.filter import Filter


def main():
    """Binds the type without constructing a value."""
    var value: Filter[].read[Int].write[Int]
