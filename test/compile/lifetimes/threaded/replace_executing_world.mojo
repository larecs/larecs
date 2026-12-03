# EXPECT-ABORT: Cannot destroy an executing world

from utils.threaded_lifetime_probe import ProbeWorld, prepare_probe, run_probe


def main() raises:
    """Attempts to replace a world during threaded execution."""
    var world = ProbeWorld()
    _ = prepare_probe["replace"](world)
    run_probe["replace"](world)
