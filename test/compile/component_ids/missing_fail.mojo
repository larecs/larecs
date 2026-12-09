# COMPILE-FAIL: Component type not in component manager: String

from larecs.component import ComponentManager


def main():
    """Checks that the rejected unregistered component type is named."""
    _ = ComponentManager[Int, Float32].get_id_arr[Int, String]()
