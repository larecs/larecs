"""Shared types for threaded compile contracts."""

from std.utils import StaticTuple
from larecs import (
    DevicePassableResource,
    ResourceAdapter,
    ResourceDeviceCache,
    ResourceType,
    PlainValue,
)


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
    comptime Source = Counter
    comptime View[mutable: Bool] = CounterFill if mutable else CounterView
    comptime supports_mutation = True

    @staticmethod
    def validate(source: Self.Source) raises:
        pass

    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
        raise Error("unused")

    @staticmethod
    def prepare_device(
        source: Self.Source, mut cache: ResourceDeviceCache
    ) raises -> Self.View[False]:
        raise Error("unused")


@fieldwise_init
struct Owner(Copyable, Movable):
    var data: List[Int32]


@fieldwise_init
struct Indirect(Copyable, Movable):
    var pointer: Pointer[Int32, ImmUntrackedOrigin]


@fieldwise_init
struct Undeclared(Copyable, Movable):
    var values: StaticTuple[Float32, 4]


@fieldwise_init
struct Nontrivial(PlainValue, ResourceType):
    """A numeric resource with a custom copy initializer."""

    var value: Int32

    def __init__(out self, *, copy: Self):
        """Copy the value with the user-defined adjustment.

        Args:
            copy: Source resource.
        """
        self.value = copy.value + 1
