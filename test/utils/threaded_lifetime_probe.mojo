"""Shared world and adapter for the threaded lifetime fixtures."""

from std.testing import assert_equal, assert_false
from larecs import (
    ComponentTypes,
    ResourceTypes,
    ExecutionBackend,
    World,
    KernelContext,
    Components,
    Resources,
    ThreadedExecutionConfig,
    DevicePassableResource,
    ResourceAdapter,
    ResourceDeviceCache,
)
from larecs.entity import Entity

comptime ProbeWorld[operation: String] = World[
    ComponentTypes[Int32], ResourceTypes[Probe[operation]]
]


@fieldwise_init
struct ProbeView(TrivialRegisterPassable):
    """Exposes the world's active flag to the kernel."""

    var active: Pointer[Bool, ImmUntrackedOrigin]


@fieldwise_init
struct Probe[operation: String](DevicePassableResource):
    """Exposes the world to the adapter for a deliberate lifetime check."""

    comptime Adapter = ProbeAdapter[Self.operation]
    var world: Pointer[ProbeWorld[Self.operation], MutUntrackedOrigin]


struct ProbeAdapter[operation: String](ResourceAdapter):
    """Attempts the selected operation during host binding."""

    comptime Source = Probe[Self.operation]
    comptime View[mut: Bool] = ProbeView

    @staticmethod
    def validate(source: Self.Source) raises:
        """Accepts the host probe.

        Args:
            source: The probe resource.
        """
        pass

    @staticmethod
    def prepare_device(
        source: Self.Source, mut cache: ResourceDeviceCache
    ) raises -> Self.View[False]:
        """Rejects device binding for this host-only probe.

        Args:
            source: The probe resource.
            cache: The device cache.

        Raises:
            Error: The probe only supports host execution.
        """
        raise Error("host-only test")

    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
        """Attempts the selected action while the world is executing.

        Args:
            source: The probe holding the executing world.

        Returns:
            A view of the world's active flag.

        Raises:
            Error: If the world rejects the selected operation.
        """
        comptime if Self.operation == "copy":
            var copied = source.world[].copy()
        elif Self.operation == "replace":
            source.world[] = ProbeWorld[Self.operation]()
        elif Self.operation == "nested":
            source.world[].run[plain]()
        elif Self.operation == "structural":
            _ = source.world[].storage.add_entity(Int32(99))
        return {
            Pointer[Bool, ImmUntrackedOrigin](
                unsafe_from_address=Int(
                    Pointer(to=source.world[]._execution_active)
                )
            )
        }


def plain(rows: KernelContext[Components.read_write[Int32]()]):
    """Provides the kernel for the nested execution attempt.

    Args:
        rows: The nested invocation's component rows.
    """
    pass


def kernel[
    operation: String
](
    rows: KernelContext[
        Components.read_write[Int32](), Resources.read[Probe[operation]]()
    ]
):
    """Records whether threaded work runs with an active world.

    Parameters:
        operation: The action attempted by the resource adapter.

    Args:
        rows: The component rows and probe view.
    """
    for row in rows:
        row.get[Int32]() += Int32(
            1 if rows.resources.get[Probe[operation]]().active[] else 1000
        )


def prepare_probe[
    operation: String
](mut world: ProbeWorld[operation]) raises -> Entity:
    """Populates the world for a threaded lifetime check.

    Parameters:
        operation: The action attempted by the resource adapter.

    Args:
        world: The initially empty world.

    Returns:
        The first entity, whose value the fixture can check after dispatch.

    Raises:
        Error: If populating the world fails.
    """
    var entity = world.storage.add_entity(Int32(1))
    _ = world.storage.add_entities(Int32(1), count=63)
    world.resources.add(
        Probe[operation](
            Pointer[ProbeWorld[operation], MutUntrackedOrigin](
                unsafe_from_address=Int(Pointer(to=world))
            )
        )
    )
    return entity


def run_probe[operation: String](mut world: ProbeWorld[operation]) raises:
    """Dispatches the probe with threaded execution enabled.

    Parameters:
        operation: The action attempted by the resource adapter.

    Args:
        world: The populated world.

    Raises:
        Error: If probe binding or dispatch fails.
    """
    world.run[kernel[operation], backend=ExecutionBackend.HOST_THREADED](
        execution_config=ThreadedExecutionConfig(workers=4, min_parallel_rows=0)
    )


def check_rejected_preparation[operation: String]() raises:
    """Checks that rejected preparation releases its guards without writing.

    Parameters:
        operation: The operation that preparation must reject.

    Raises:
        Error: If setup fails or the expected state is not restored.
    """
    var world = ProbeWorld[operation]()
    var entity = prepare_probe[operation](world)
    var rejected = False
    try:
        run_probe[operation](world)
    except:
        rejected = True
    assert_equal(rejected, True)
    assert_false(world._execution_active)
    assert_false(world.storage.is_locked())
    assert_equal(world.storage.get[Int32](entity), 1)
