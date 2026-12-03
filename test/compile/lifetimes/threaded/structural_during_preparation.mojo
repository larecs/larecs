# MOJO_BUILD_ARGS: -DASSERT=none

from utils.threaded_lifetime_probe import check_rejected_preparation


def main() raises:
    """Rejects a structural write and releases preparation guards."""
    check_rejected_preparation["structural"]()
