# COMPILE-FAIL: Policy Accessor must match its registration filter

from larecs import (
    EntityAccessor,
    World,
    Components,
    Filter,
    RowLayoutPolicy,
    RowLayoutMode,
)


@fieldwise_init
struct Policy(RowLayoutPolicy):
    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[Filter()]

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
    var world = World[Int]()
    world.register_row_layout[Components.read[Int]()](Policy())
