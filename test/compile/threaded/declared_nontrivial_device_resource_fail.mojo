# COMPILE-FAIL: Device resources require pointer-free trivial plain values or DevicePassableResource
# MOJO_BUILD_ARGS: -DASSERT=none

from larecs import Resources
from larecs.resource import _validate_resource_spec
from utils.threaded_eligibility_fixtures import Nontrivial


def main():
    """Instantiates the contract under test."""
    _validate_resource_spec[Resources().read[Nontrivial](), True]()
