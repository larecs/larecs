# COMPILE-FAIL: Threaded components require pointer-free trivial plain values
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    Resources,
)
from larecs.experimental import (
    Captures,
)
from utils.threaded_eligibility_fixtures import Indirect


def kernel(
    rows: KernelContext[
        Components.read_write[Indirect](), Resources(), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Indirect]()
    var value = Int32(1)
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
