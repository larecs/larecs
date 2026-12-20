# MOJO_BUILD_ARGS: -DASSERT=none

from std.testing import assert_equal, assert_false
from utils.threaded_lifetime_probe import ProbeWorld, prepare_probe, run_probe


def main() raises:
    """Checks that the world stays active through threaded work and clears afterward.
    """
    var world = ProbeWorld["observe"]()
    var entity = prepare_probe["observe"](world)
    run_probe["observe"](world)
    assert_equal(world.storage.get[Int32](entity), 2)
    assert_false(world._execution_active)
