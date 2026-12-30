# COMPILE-PASS

from larecs import Components, World, ComponentTypes


@fieldwise_init
struct Included(Copyable):
    var value: Int


@fieldwise_init
struct Excluded(Copyable):
    var value: Int


def main() raises:
    """Resolves valid filters against a world that registers every type."""
    comptime Q = Components.read_write[Included].exclude[Excluded]
    _ = Q().get_bitmask_filter[Included, Excluded]()
    _ = (
        Components.read_write[Included]
        .exclusive()
        .get_bitmask_filter[Included, Excluded]()
    )
    var world = World[ComponentTypes[Included, Excluded]]()
    for _ in world.query[Q()]():
        pass
