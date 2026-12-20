# MOJO_BUILD_ARGS: -DASSERT=none
# RUN-FAIL: Cannot destroy an executing world
# RUN-SIGNAL: any

from utils.threaded_lifetime_probe import ProbeWorld, prepare_probe, run_probe


def main() raises:
    """Attempts to replace a world during threaded execution."""
    var world = ProbeWorld["replace"]()
    _ = prepare_probe["replace"](world)
    run_probe["replace"](world)
