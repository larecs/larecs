# COMPILE-FAIL: supports_concurrent_mutation requires supports_mutation

from larecs import DevicePassableResource, ResourceAdapter, ResourceDeviceCache
from larecs.resource import ResourceStorage, ResourceTypes
from utils.resource_access_fixtures import CounterView


@fieldwise_init
struct Bad(DevicePassableResource):
    comptime Adapter = BadAdapter
    var value: Int32


struct BadAdapter(ResourceAdapter):
    comptime Source = Bad
    comptime View[mut: Bool] = CounterView
    comptime supports_concurrent_mutation = True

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


def main() raises:
    """Instantiates the operation checked by this fixture."""
    var resources = ResourceStorage[ResourceTypes[Bad]]()
    resources.add(Bad(1))
