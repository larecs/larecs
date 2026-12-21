# MOJO_BUILD_ARGS: -DASSERT=none
# RUN-FAIL: Cannot destroy leased resources
# RUN-SIGNAL: any

from larecs.resource import Resources, _ResourceInvocation, _ResourceTable
from utils.resource_access_fixtures import Plain


def main() raises:
    """Attempts to destroy resource storage while a lease is active."""
    var resources = _ResourceTable()
    resources.add(Plain(1))
    var escaped = Pointer[_ResourceTable, MutUntrackedOrigin](
        unsafe_from_address=Int(Pointer(to=resources))
    )
    var binding = _ResourceInvocation[
        Resources.read[Plain](), origin_of(resources)
    ](resources)
    escaped[] = _ResourceTable()
    binding.release()
