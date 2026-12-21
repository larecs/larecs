# MOJO_BUILD_ARGS: -DASSERT=none
# RUN-FAIL: Cannot copy an executing world
# RUN-SIGNAL: any

from utils.threaded_lifetime_probe import ProbeWorld, prepare_probe, run_probe


def main() raises:
    """Attempts to copy a world during threaded execution."""
    var world = ProbeWorld["copy"]()
    _ = prepare_probe["copy"](world)
    run_probe["copy"](world)
