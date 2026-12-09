# COMPILE-FAIL: Filter both includes and excludes component type
# COMPILE-FAIL: Contradiction

from larecs import Filter


@fieldwise_init
struct Contradiction(Copyable):
    var value: Int


def main():
    """Builds a filter that can never match any entity."""
    _ = Filter().read_write[Contradiction]().exclude[Contradiction]()
