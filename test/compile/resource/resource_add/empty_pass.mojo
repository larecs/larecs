# COMPILE-PASS

from larecs.resource import ResourceStorage


def main() raises:
    """Allows duplicate resource types when setting resources in empty storage.

    Raises:
        Error: If resource insertion fails at runtime.
    """
    var resources = ResourceStorage()
    resources.set[add_if_not_found=True](Int(1), Int(2))
