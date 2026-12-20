# COMPILE-FAIL: ResourceStorage.add requires unique resource types

from larecs.resource import ResourceStorage, ResourceTypes


def main() raises:
    """Rejects duplicate resource types in initially empty storage.

    Raises:
        Error: If resource insertion fails at runtime.
    """
    var resources = ResourceStorage[ResourceTypes[]]()
    resources.add(Int(1), Int(2))
