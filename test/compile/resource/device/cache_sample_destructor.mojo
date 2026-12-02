# COMPILE-FAIL: Resource samples require pointer-free trivial values

from compile_support.resource_samples import SampleWithDestructor, check_sample


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_sample[SampleWithDestructor]()
