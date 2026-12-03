# COMPILE-FAIL: Device write-only resources are unsupported

from larecs import Resources
from larecs.resource import _validate_resource_spec
from utils.resource_access_fixtures import Plain


def main():
    """Instantiates the contract under test."""
    _validate_resource_spec[Resources().write[Plain](), True]()
