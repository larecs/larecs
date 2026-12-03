# COMPILE-PASS

from larecs.static_optional import StaticOptional


def main():
    """Binds the type without constructing a value."""
    var value: StaticOptional[String, False]
