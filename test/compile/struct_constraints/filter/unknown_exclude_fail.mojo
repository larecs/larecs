# COMPILE-FAIL: Filter excludes component type
# COMPILE-FAIL: Missing
# COMPILE-FAIL: add it to World[...]

from larecs import Filter


@fieldwise_init
struct Missing(Copyable):
    var value: Int


def main():
    """Resolves a filter that excludes a type missing from the component types
    passed to `get_bitmask_filter[...]()`.
    """
    _ = (
        Filter()
        .read_write[Int]()
        .exclude[Missing]()
        .get_bitmask_filter[Int, Float64]()
    )
