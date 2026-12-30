# COMPILE-PASS

from larecs import ComponentTypes

from larecs.world import World


def main():
    """Binds the type without constructing a value."""
    var value: World[ComponentTypes[String]]
