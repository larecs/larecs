# COMPILE-FAIL: copy

from larecs import World, SystemContext


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    var context = SystemContext(world)
    var selected = context.add_entities(1, count=2)
    var copied = selected.copy()
    copied^.release()
