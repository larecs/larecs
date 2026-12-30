# COMPILE-FAIL: unexpected keyword parameter 'threaded'
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import (
    ComponentTypes,
    World,
    KernelContext,
    Components,
    Resources,
)
from larecs.experimental import (
    Captures,
)


def kernel(
    rows: KernelContext[Components.read_write[Int32](), Resources(), Captures()]
):
    pass


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var world = World[ComponentTypes[Int32]]()
    var value = Int32(1)
    var selection = world._empty_batch()
    selection.run[kernel, threaded=True]()
