# COMPILE-PASS

from larecs.component import ComponentManager


def main():
    """Resolves IDs for distinct registered component types."""
    _ = ComponentManager[Int, Float32].get_id_arr[Int, Float32]()
