# COMPILE-FAIL: Filter excludes component type
# COMPILE-FAIL: Missing
# COMPILE-FAIL: add it to World[...]

from larecs import Filter


@fieldwise_init
struct Missing(Copyable):
    var value: Int


def main():
    """Resolves a filter that excludes a type the world does not register."""
    _ = (
        Filter()
        .read_write[Int]()
        .exclude[Missing]()
        .get_bitmask_filter[Int, Float64]()
    )
