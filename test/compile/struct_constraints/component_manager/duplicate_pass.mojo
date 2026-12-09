# COMPILE-PASS

from larecs.component import ComponentManager


def main():
    """Binds the type without constructing a value."""
    var value: ComponentManager[Int, Int]
