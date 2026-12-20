# COMPILE-FAIL: use of uninitialized value 'resources'

from larecs import Resources
from larecs.resource import _ResourceInvocation, _ResourceTable
from utils.resource_access_fixtures import Plain


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var resources = _ResourceTable()
    resources.add(Plain(1))
    var binding = _ResourceInvocation[
        Resources.read[Plain](), origin_of(resources)
    ](resources)
    var moved = resources^
    binding.release()
