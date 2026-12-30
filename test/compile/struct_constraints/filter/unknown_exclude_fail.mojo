# COMPILE-FAIL: Filter excludes component type
# COMPILE-FAIL: Missing
# COMPILE-FAIL: add it to ComponentTypes[...]

from larecs import Components


@fieldwise_init
struct Missing(Copyable):
    var value: Int


def main():
    """Resolves a filter that excludes a type missing from the component types
    passed to `get_bitmask_filter[...]()`.
    """
    _ = (
        Components.read_write[Int]
        .exclude[Missing]()
        .get_bitmask_filter[Int, Float64]()
    )
