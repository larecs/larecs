# COMPILE-PASS

from larecs.resource import ResourceStorage


def main() raises:
    """Allows separated owning duplicates when setting mixed resource types.

    Raises:
        Error: If resource insertion fails at runtime.
    """
    var resources = ResourceStorage()
    resources.set[add_if_not_found=True](Float32(3))
    resources.set[add_if_not_found=True](
        String("first"), Int(1), String("second")
    )
