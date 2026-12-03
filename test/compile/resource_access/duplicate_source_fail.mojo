# COMPILE-FAIL: Duplicate resource source declaration

from larecs import Resources
from larecs.resource import _validate_resource_spec
from utils.resource_access_fixtures import Plain


def main():
    """Instantiates the contract under test."""
    _validate_resource_spec[
        Resources().read[Plain]().read_write[Plain](), False
    ]()
