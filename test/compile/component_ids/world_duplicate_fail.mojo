# COMPILE-FAIL: Duplicate component type: String

from larecs import World


def main():
    """Checks that a world declaring a component type twice names it."""
    _ = World[Int, String, Float32, String]()
