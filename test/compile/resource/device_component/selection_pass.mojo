# COMPILE-PASS
# SKIP_DEBUG

from larecs import Components, Resources
from utils.device_type_eligibility import (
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
        Components.read_write[ScalarComponent](),
        Resources(),
        selection=True,
    ](ScalarComponent(0))
