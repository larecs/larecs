# COMPILE-FAIL: failed to infer parameter '_internal'

from larecs import World, EntityBatch


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    var batch = EntityBatch(Pointer(to=world))
    print(len(batch))
