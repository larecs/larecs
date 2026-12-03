# COMPILE-FAIL: Spatial classifier excludes an unknown world component

from larecs import World, Filter, SpatialClassifier
from larecs.entity import EntityAccessor


@fieldwise_init
struct Policy(SpatialClassifier):
    comptime Accessor = EntityAccessor[Filter().read[Int]().exclude[Float64]()]

    def classify(self, entity: Self.Accessor) raises -> UInt64:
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
    world.register_spatial_classifier[Filter().read[Int]().exclude[Float64]()](
        Policy()
    )
