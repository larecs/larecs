# COMPILE-FAIL: Filter both includes and excludes component type
# COMPILE-FAIL: Contradiction

from larecs import Components, World


@fieldwise_init
struct Contradiction(Copyable):
    var value: Int


def main() raises:
    """Queries a world with a filter that can never match any entity."""
    var world = World[Contradiction]()
    for _ in world.query[
        Components.read_write[Contradiction].exclude[Contradiction]()
    ]():
        pass
