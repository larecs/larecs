# EXPECT-ABORT: Cannot copy an executing world

from utils.threaded_lifetime_probe import ProbeWorld, prepare_probe, run_probe


def main() raises:
    """Attempts to copy a world during threaded execution."""
    var world = ProbeWorld()
    _ = prepare_probe["copy"](world)
    run_probe["copy"](world)
