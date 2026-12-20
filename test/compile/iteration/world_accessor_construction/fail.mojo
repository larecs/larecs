# COMPILE-FAIL: WorldAccessor is constructed by the scheduler

from larecs import (
    World,
    ThreadedExecutionConfig,
    WorldAccessor,
    ComponentTypes,
)


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int]]()
    var access = WorldAccessor(
        _world=Pointer(to=world), execution_config=ThreadedExecutionConfig()
    )
    print(access.add_entity(1))
