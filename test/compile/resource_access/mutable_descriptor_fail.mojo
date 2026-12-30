# COMPILE-FAIL: KernelView requires trivial metadata and immutable pointers

from larecs import DevicePassableResource, ResourceAdapter, ResourceDeviceCache
from larecs.resource import ResourceStorage, ResourceTypes


@fieldwise_init
struct MutView(TrivialRegisterPassable):
    var samples: Pointer[Int32, MutUntrackedOrigin]


@fieldwise_init
struct Adapted(DevicePassableResource):
    comptime Adapter = BadAdapter
    var values: List[Int32]


struct BadAdapter(ResourceAdapter):
    comptime Source = Adapted
    comptime View[mut: Bool] = MutView

    @staticmethod
    def validate(source: Self.Source) raises:
        pass

    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
        return {Pointer[Int32, MutUntrackedOrigin](unsafe_from_address=1)}

    @staticmethod
    def prepare_device(
        source: Self.Source, mut cache: ResourceDeviceCache
    ) raises -> Self.View[False]:
        return {Pointer[Int32, MutUntrackedOrigin](unsafe_from_address=1)}


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var resources = ResourceStorage[ResourceTypes[Adapted]]()
    resources.add(Adapted(List[Int32]()))
