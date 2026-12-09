# COMPILE-FAIL: Filter both includes and excludes component type
# COMPILE-FAIL: Contradiction

from larecs import Components


@fieldwise_init
struct Contradiction(Copyable):
    var value: Int


def main():
    """Builds a filter that can never match any entity."""
    _ = Components.read_write[Contradiction].exclude[Contradiction]()
