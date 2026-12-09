# COMPILE-FAIL: Threaded resources require pointer-free plain values or DevicePassableResource adapters
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    SystemContext,
    KernelContext,
    Filter,
    Resources,
    Captures,
)
from utils.threaded_eligibility_fixtures import Nontrivial


def kernel(
    rows: KernelContext[
        Filter().read_write[Int32](), Resources.read[Nontrivial](), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var value = Int32(1)
    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
