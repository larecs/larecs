"""Shared checks for device component and resource compile fixtures."""

from std.memory import is_trivially_copyable, is_trivially_deletable
from std.sys import has_accelerator

from larecs import (
    ExecutionBackend,
    Filter,
    KernelContext,
    ResourceSpec,
    SystemContext,
    World,
)
from larecs.component import ComponentType, constrain_device_safe_components
from larecs.resource import constrain_device_safe_resources


@fieldwise_init
struct ScalarComponent(Copyable):
    """Trivial component without register-passing conformance."""

    var value: Int32


@fieldwise_init
struct ComponentWithDestructor(Copyable):
    """Component with trivial copying and observable destruction."""

    var value: Int32

    def __deinit__(deinit self):
        """Prints the component value at destruction."""
        print(self.value)


def check_device_eligibility[
    Value: ComponentType,
    row_filter: Filter,
    resources: ResourceSpec,
    resource: Bool = False,
    selection: Bool = False,
](sample: Value) raises:
    """Instantiates a dispatch constraint or checks it directly on CPU-only hosts.

    Parameters:
        Value: Type checked by the dispatch.
        row_filter: Components accessed by the kernel.
        resources: Resources accessed by the kernel.
        resource: Whether to check resource eligibility instead of component eligibility.
        selection: Whether to dispatch through an entity selection.

    Args:
        sample: Component used to populate the entity selection.

    Raises:
        Error: If world initialization or dispatch fails.
    """
    comptime assert not conforms_to(ScalarComponent, TrivialRegisterPassable)
    comptime assert is_trivially_copyable[ComponentWithDestructor]()
    comptime assert not is_trivially_deletable[ComponentWithDestructor]()

    def kernel(context: KernelContext[row_filter, resources]):
        """Declares component and resource views for device validation.

        Args:
            context: Views declared for this kernel.
        """
        pass

    comptime if has_accelerator():
        var world = World[Int32, Value]()
        var context = SystemContext(world)
        comptime if selection:
            var entities = context.add_entities(sample, count=1)
            entities.run[kernel, backend=ExecutionBackend.DEVICE]()
        else:
            context.run[kernel, backend=ExecutionBackend.DEVICE]()
    elif resource:
        comptime assert constrain_device_safe_resources[
            Value
        ](), "Device resources require pointer-free trivial plain values"
    else:
        comptime assert constrain_device_safe_components[Value](), (
            "requires every accessed component type to be trivially copyable"
            " and trivially deletable"
        )
