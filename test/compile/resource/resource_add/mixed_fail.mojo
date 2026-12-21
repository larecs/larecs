# COMPILE-FAIL: ResourceStorage.add requires unique resource types

from larecs.resource import ResourceStorage, ResourceTypes


def main() raises:
    """Rejects separated owning duplicates alongside a distinct resource type.

    Raises:
        Error: If resource insertion fails at runtime.
    """
    var resources = ResourceStorage[ResourceTypes[]]()
    resources.add(Float32(3))
    resources.add(String("first"), Int(1), String("second"))
