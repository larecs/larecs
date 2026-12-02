# COMPILE-FAIL: Device resources require pointer-free trivial plain values
# SKIP_DEBUG

from larecs import Filter, Resources
from compile_support.device_eligibility import check_device_eligibility


def main() raises:
    """Instantiates the device constraint under test.

    Raises:
        Error: If device setup or the checked operation fails.
    """
    check_device_eligibility[
        String, Filter().include[Int32](), Resources[String](), resource=True
    ](String(""))
