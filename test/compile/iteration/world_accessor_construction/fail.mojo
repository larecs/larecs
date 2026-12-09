# COMPILE-FAIL: WorldAccessor is constructed by the scheduler

from larecs import World, ThreadedExecutionConfig, WorldAccessor


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int]()
    var access = WorldAccessor(
        _world=Pointer(to=world), execution_config=ThreadedExecutionConfig()
    )
    print(access.add_entity(1))
