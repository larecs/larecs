# COMPILE-PASS

from larecs.component import Components


def main():
    """Binds the type without constructing a value."""
    var value: Components[Int, Int]
