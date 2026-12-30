# MOJO_BUILD_ARGS: -DASSERT=none
# RUN-FAIL: Cannot move leased resources
# RUN-SIGNAL: any

from larecs.resource import (
    ResourceStorage,
    ResourceTypes,
    Resources,
    _ResourceInvocation,
)
from utils.resource_access_fixtures import Plain


def main() raises:
    """Attempts to move resource storage while a lease is active."""
    var resources = ResourceStorage[ResourceTypes[Plain]]()
    resources.add(Plain(1))
    var escaped = Pointer[
        ResourceStorage[ResourceTypes[Plain]], MutUntrackedOrigin
    ](unsafe_from_address=Int(Pointer(to=resources)))
    var binding = _ResourceInvocation[
        Resources.read[Plain](), origin_of(resources)
    ](resources)
    var moved = escaped.unsafe_take_pointee()
    binding.release()
