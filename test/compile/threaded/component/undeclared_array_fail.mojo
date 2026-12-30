# COMPILE-FAIL: Threaded components require pointer-free trivial plain values
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ComponentTypes,
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    Resources,
)
from larecs.experimental import (
    Captures,
)
from utils.threaded_eligibility_fixtures import Undeclared


def kernel(
    rows: KernelContext[
        Components.read_write[Undeclared](), Resources(), Captures()
    ]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Undeclared]]()
    var value = Int32(1)
    world.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
