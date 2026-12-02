# COMPILE-FAIL: requires every accessed component type to be trivially copyable and trivially deletable
# SKIP_DEBUG

from larecs import Filter, Resources
from compile_support.device_eligibility import (
    ComponentWithDestructor,
    check_device_eligibility,
)


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_device_eligibility[
        ComponentWithDestructor,
        Filter().include[ComponentWithDestructor](),
        Resources[](),
        selection=True,
    ](ComponentWithDestructor(0))
