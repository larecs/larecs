# COMPILE-FAIL: unexpected keyword parameter 'threaded'
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    World,
    SystemContext,
    KernelContext,
    Filter,
    Resources,
    Captures,
)


def kernel(
    rows: KernelContext[Filter().read_write[Int32](), Resources(), Captures()]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[Int32]()
    var context = SystemContext(world)
    var value = Int32(1)
    var selection = context._empty_selection()
    selection.run[kernel, threaded=True]()
