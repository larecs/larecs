# COMPILE-FAIL: Row layout policy filters must be read-only

from larecs import (
    World,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    ComponentTypes,
)
from larecs.entity import EntityAccessor


@fieldwise_init
struct Policy(RowLayoutPolicy):
    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[Components.read_write[Int]()]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Supplies a constant key for compile-time registration checks.

        Args:
            entity: Unused test accessor.

        Raises:
            Error: The classifier interface permits errors; this policy does
                not raise recoverable errors.

        Returns:
            A constant cluster key.
        """
        return 0


def main() raises:
    """Attempts a registration that must fail at compile time.

    Raises:
        Error: If world setup or registration fails at runtime.
    """
    var world = World[ComponentTypes[Int]]()
    world.register_row_layout[Components.read_write[Int]()](Policy())
