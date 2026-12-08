# COMPILE-PASS

from larecs.resource import Resources


def main():
    """Binds the type without constructing a value."""
    var value: Resources.read_write[Int, Int]
