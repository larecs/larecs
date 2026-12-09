# COMPILE-FAIL: Component type not in component manager

from larecs.component import ComponentManager


def main():
    """Checks that unregistered component types are rejected."""
    _ = ComponentManager[Int, Float32].get_id_arr[Int, String]()
