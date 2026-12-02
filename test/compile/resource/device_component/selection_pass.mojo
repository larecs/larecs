# COMPILE-PASS
# SKIP_DEBUG

from larecs import Filter, Resources
from compile_support.device_eligibility import (
    ScalarComponent,
    check_device_eligibility,
)


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_device_eligibility[
        ScalarComponent,
        Filter().include[ScalarComponent](),
        Resources[](),
        selection=True,
    ](ScalarComponent(0))
