# COMPILE-FAIL: Duplicate component types in get_id_arr are not allowed

from larecs.component import ComponentManager


def main():
    """Checks that repeated component types are rejected."""
    _ = ComponentManager[Int, Float32].get_id_arr[Int, Float32, Int]()
