# COMPILE-PASS

from larecs.component import ComponentTypes


def main():
    """Binds the type without constructing a value."""
    var value: ComponentTypes[Int, Int]
