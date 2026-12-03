# COMPILE-PASS

from utils.resource_cache_samples import PlainSample, check_sample


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_sample[PlainSample]()
