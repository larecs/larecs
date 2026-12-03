# COMPILE-PASS

from larecs.device_storage import DeviceComponentStorage


def main():
    """Binds the type without constructing a value."""
    var value: DeviceComponentStorage[String]
