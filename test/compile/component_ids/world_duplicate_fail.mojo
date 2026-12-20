# COMPILE-FAIL: Duplicate component type: String

from larecs import World, ComponentTypes


def main():
    """Checks that a world declaring a component type twice names it."""
    _ = World[ComponentTypes[Int, String, Float32, String]]()
