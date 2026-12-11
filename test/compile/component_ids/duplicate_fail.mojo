# COMPILE-FAIL: Duplicate component type: String

from larecs.component import ComponentManager


def main():
    """Checks that the repeated component type is named."""
    _ = ComponentManager[Int, String].get_id_arr[Int, String, String]()
