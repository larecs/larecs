# COMPILE-FAIL: Filter includes component type
# COMPILE-FAIL: Missing
# COMPILE-FAIL: add it to World[...]

from larecs import Components


@fieldwise_init
struct Missing(Copyable):
    var value: Int


def main():
    """Resolves a filter that includes a type the world does not register."""
    _ = Components.read_write[Int, Missing]().get_bitmask_filter[Int, Float64]()
