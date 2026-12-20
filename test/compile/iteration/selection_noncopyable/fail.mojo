# COMPILE-FAIL: copy

from larecs import World, ComponentTypes


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    var selected = world.add_entities(1, count=2)
    var copied = selected.copy()
    copied^.release()
