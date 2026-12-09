# COMPILE-FAIL: copy

from larecs import World


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    var selected = world.add_entities(1, count=2)
    var copied = selected.copy()
    copied^.release()
