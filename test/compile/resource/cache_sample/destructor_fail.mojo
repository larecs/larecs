# COMPILE-FAIL: Resource samples require pointer-free trivial values
# MOJO_BUILD_ARGS[*-apple-darwin*]: --target-accelerator apple-m1
# MOJO_BUILD_ARGS[*-linux-*]: --target-accelerator sm_80

from utils.resource_cache_samples import SampleWithDestructor, check_sample


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_sample[SampleWithDestructor]()
