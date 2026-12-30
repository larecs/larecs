# COMPILE-PASS

from larecs.resource import ResourceStorage, ResourceTypes


def main() raises:
    """Allows separated owning duplicates when setting mixed resource types.

    Raises:
        Error: If resource insertion fails at runtime.
    """
    var resources = ResourceStorage[ResourceTypes[String, Int, Float32]]()
    resources.set[add_if_not_found=True](Float32(3))
    resources.set[add_if_not_found=True](
        String("first"), Int(1), String("second")
    )
