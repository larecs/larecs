# COMPILE-FAIL: failed to infer parameter '_internal'

from larecs import World, EntityBatch, ComponentTypes


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    var batch = EntityBatch(Pointer(to=world))
    print(len(batch))
