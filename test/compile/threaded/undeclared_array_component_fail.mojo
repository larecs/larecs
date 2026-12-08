# COMPILE-FAIL: Threaded components require pointer-free trivial plain values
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
from utils.threaded_eligibility_fixtures import Undeclared


def kernel(
    rows: KernelContext[
        Filter().read_write[Undeclared](), Resources(), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Undeclared]()
    var context = SystemContext(world)
    var value = Int32(1)
    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
