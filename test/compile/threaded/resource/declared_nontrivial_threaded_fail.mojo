# COMPILE-FAIL: Threaded resources require pointer-free plain values or DevicePassableResource adapters
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ComponentTypes,
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    Resources,
    ResourceTypes,
)
from larecs.experimental import (
    Captures,
)
from utils.threaded_eligibility_fixtures import Nontrivial


def kernel(
    rows: KernelContext[
        Components.read_write[Int32](), Resources.read[Nontrivial](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32], ResourceTypes[Nontrivial]]()
    var value = Int32(1)
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
