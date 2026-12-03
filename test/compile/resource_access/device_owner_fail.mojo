# COMPILE-FAIL: Device resources require pointer-free trivial plain values or DevicePassableResource

from larecs import Resources
from larecs.resource import _validate_resource_spec
from utils.resource_access_fixtures import Owner


def main():
    """Instantiates the contract under test."""
    _validate_resource_spec[Resources().read[Owner](), True]()
