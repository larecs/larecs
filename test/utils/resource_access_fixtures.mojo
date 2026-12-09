"""Shared types for resource compile contracts."""

from larecs import (
    ResourceType,
    BufferResource,
    DevicePassableResource,
    ResourceAdapter,
    ResourceDeviceCache,
    ResourceAccess,
)


@fieldwise_init
struct Plain(ResourceType):
    var value: Int32


@fieldwise_init
struct Owner(ResourceType):
    var values: List[Int32]


comptime Samples = BufferResource[DType.int32]


@fieldwise_init
struct CounterView(TrivialRegisterPassable):
    var value: Pointer[Int32, ImmUntrackedOrigin]


@fieldwise_init
struct CounterFill(TrivialRegisterPassable):
    var value: Pointer[Int32, MutUntrackedOrigin]


@fieldwise_init
struct Counter(DevicePassableResource):
    comptime Adapter = CounterAdapter
    var value: Int32


struct CounterAdapter(ResourceAdapter):
    """Binds a counter's address for mutable, non-concurrent access."""

    comptime Source = Counter
    comptime View[mutable: Bool] = CounterFill if mutable else CounterView
    comptime supports_mutation = True

    @staticmethod
    def validate(source: Self.Source) raises:
        """Accepts every counter.

        Args:
            source: Counter to validate.
        """
        pass

    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
        """Returns a read-only view of the counter's value.

        Args:
            source: Counter to bind.

        Returns:
            A view that points to the counter's value.
        """
        return {
            Pointer[Int32, ImmUntrackedOrigin](
                unsafe_from_address=Int(Pointer(to=source.value))
            )
        }

    @staticmethod
    def prepare_device(
        source: Self.Source, mut cache: ResourceDeviceCache
    ) raises -> Self.View[False]:
        """Rejects device preparation, which these contracts only compile.

        Args:
            source: Counter to prepare.
            cache: Unused device cache.

        Raises:
            Error: Always, because no contract runs on a device.
        """
        raise Error("unused")

    @staticmethod
    def bind_host_mutable[
        access: ResourceAccess
    ](mut source: Self.Source) raises -> Self.View[True]:
        """Returns a mutable view of the counter's value.

        Parameters:
            access: Requested mutable access.

        Args:
            source: Counter to bind.

        Returns:
            A view that points to the counter's value.
        """
        return {
            Pointer[Int32, MutUntrackedOrigin](
                unsafe_from_address=Int(Pointer(to=source.value))
            )
        }
