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
from utils.threaded_eligibility_fixtures import Owner


def kernel(
    rows: KernelContext[Filter().read_write[Owner](), Resources(), Captures()]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Owner]()
    var context = SystemContext(world)
    var value = Int32(1)
    var selection = context._empty_selection()
    selection.run[kernel, backend=ExecutionBackend.HOST_THREADED]()
