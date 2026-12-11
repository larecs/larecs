# COMPILE-PASS
# SKIP_DEBUG

from larecs import Components, Resources
from utils.device_type_eligibility import check_device_eligibility


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_device_eligibility[
        Float32,
        Components.read_write[Int32](),
        Resources.read_write[Float32](),
        resource=True,
    ](Float32(0))
