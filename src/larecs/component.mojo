"""Component type registration and validation.

Provides `ComponentManager`, which assigns compile-time IDs to component
types and offers helpers for checking their validity.
"""

from std.collections.check_bounds import check_bounds
from std.sys import size_of

from tracy import Zone

from ._type_list import _TypeChecks
from .bitmask import BitMask
from .types import ComponentId


comptime ComponentType = Copyable & Deinitable
"""The trait that components must conform to."""

comptime DeviceComponentType = TrivialRegisterPassable
"""Compatibility alias for the register-passing component constraint.

Use [.constrain_device_safe_components] to check eligibility for device
component column transfer.
"""


def constrain_device_safe_components[*Ts: ComponentType]() -> Bool:
    """Checks the lifecycle requirements for device raw-byte transfer.

    Device execution copies component columns as bytes without invoking copy
    constructors or destructors. Pointers dereferenced on device must refer to
    device-accessible memory.

    Parameters:
        Ts: The component types to check.

    Returns:
        True when every type in ``Ts`` is trivially copyable and trivially
        deletable.
    """
    with Zone(
        function_name=(
            "component.constrain_device_safe_components[*Ts: ComponentType]()"
        )
    ):
        return _TypeChecks[*Ts].device_safe()


trait ComponentTypeList:
    """A compile-time list of component types, such as `ComponentTypes`."""

    comptime count: Int
    """The number of listed component types."""

    comptime Type[Idx: Int]: ComponentType
    """The component type at position `Idx`."""


@fieldwise_init
struct ComponentTypes[*ComponentTypes: ComponentType](ComponentTypeList, Sized):
    """A compile-time list of component types.

    Declares the component types of a [World]:
    `World[ComponentTypes[Position, Velocity]]`. The variadic parameter lists
    the component types.
    """

    comptime count = len(Self.ComponentTypes)
    """The number of listed component types."""

    comptime Type[Idx: Int]: ComponentType = Self.ComponentTypes[Idx]
    """The component type at position `Idx`.

    Parameters:
        Idx: Position in the list, starting at zero.
    """

    def __len__(self) -> Int:
        """Returns the number of component types in this list.

        Returns:
            The number of listed component types.
        """
        with Zone(function_name="ComponentTypes.__len__()"):
            return len(self.ComponentTypes)


@always_inline
def constrain_components_unique[*Ts: ComponentType]() -> Bool:
    """Checks whether all component types are unique.

    Parameters:
        Ts: The component types to compare.

    Returns:
        True when no component type appears more than once.
    """
    with Zone(
        function_name=(
            "component.constrain_components_unique[*Ts: ComponentType]()"
        )
    ):
        return _TypeChecks[*Ts].unique[by_name=True]()


def constrain_valid_components[*Ts: ComponentType]() -> Bool:
    """
    Checks if the provided components are valid.

    Parameters:
        Ts: The components to check.

    Returns:
        True when there is at least one component type and all are unique.
    """
    with Zone(
        function_name=(
            "component.constrain_valid_components[*Ts: ComponentType]()"
        )
    ):
        return len(Ts) > 0 and constrain_components_unique[*Ts]()


struct ComponentManager[
    *ComponentTypes: ComponentType,
](TrivialRegisterPassable, Writable):
    """ComponentManager is a manager for ECS components.

    It is used to assign IDs to types and to create
    references for passing them around.

    The variadic parameter lists the managed component types.
    """

    comptime max_size = BitMask.total_bits
    """The maximal number of component types."""

    comptime component_count = len(Self.ComponentTypes)
    """The number of component types handled by this ComponentManager."""

    comptime _registry = Self._create_registry()
    """The registry mapping component type names to their IDs."""

    comptime _component_size = Self._calc_component_sizes()
    """A mapping from component ID to their size."""

    @staticmethod
    @always_inline
    def _create_registry(out dict: Dict[String, ComponentId]):
        """
        Create a registry mapping component type names to their IDs.

        Returns:
            A dictionary mapping component type names to their IDs.
        """
        with Zone(
            function_name=(
                "ComponentManager._create_registry(out dict:"
                " Dict[String, ComponentId])"
            )
        ):
            comptime assert Self.component_count <= Self.max_size, (
                "Too many component types. See `BitMask.total_bits` for the"
                " maximum size allowed."
            )

            dict = {}
            comptime for i in range(len(Self.ComponentTypes)):
                comptime T = Self.ComponentTypes[i]
                dict[reflect[T].name()] = ComponentId(i)

    @staticmethod
    @always_inline
    def _calc_component_sizes(out sizes: Array[Int, Self.component_count]):
        """Calculate the size of each component type."""
        with Zone(
            function_name=(
                "ComponentManager._calc_component_sizes(out sizes:"
                " Array[Int, Self.component_count])"
            )
        ):
            sizes = Array[Int, Self.component_count](fill=0)
            comptime for i in range(len(Self.ComponentTypes)):
                comptime T = Self.ComponentTypes[i]
                sizes[i] = size_of[T]()

    @staticmethod
    @always_inline
    def get_size(component_id: ComponentId) -> Int:
        """Get the size of a component type.

        Args:
            component_id: The ID of the component type.

        Returns:
            The size of the component type, in bytes.
        """
        with Zone(
            function_name="ComponentManager.get_size(component_id: ComponentId)"
        ):
            return materialize[Self._component_size]()[component_id]

    @staticmethod
    @always_inline
    def contains_components[*Ts: ComponentType]() -> Bool:
        """Checks whether all component types are registered in this manager.

        Parameters:
            Ts: The component types to check.

        Returns:
            True if all component types are registered, False otherwise.
        """
        with Zone(
            function_name=(
                "ComponentManager.contains_components[*Ts: ComponentType]()"
            )
        ):
            comptime for i in range(len(Ts)):
                comptime T = Ts[i]
                comptime if _TypeChecks[*Self.ComponentTypes].index_of[
                    T, by_name=True
                ]() == -1:
                    return False
            return True

    @staticmethod
    @always_inline
    def assert_valid_components[*Ts: ComponentType]():
        """Assert that all component types are registered in this manager.

        Parameters:
            Ts: The component types to check.

        Constraints:
            Every type must be registered. The error names an unregistered
            type.
        """
        comptime for i in range(len(Ts)):
            comptime assert Self.contains_components[Ts[i]](), String(
                "Component type not in component manager: ",
                reflect[Ts[i]].name(),
            )

    @staticmethod
    @always_inline
    def assert_unique_components[*Ts: ComponentType]():
        """Assert that no component type is listed more than once.

        The types do not need to be registered in this manager.

        Parameters:
            Ts: The component types to check.

        Constraints:
            The types must be pair-wise different. The error names a repeated
            type.
        """
        # Search for the repeated type only once the list is known to have one.
        comptime if not _TypeChecks[*Ts].unique[by_name=True]():
            comptime for i in range(len(Ts)):
                comptime assert (
                    _TypeChecks[*Ts].index_of[Ts[i], by_name=True]() == i
                ), String("Duplicate component type: ", reflect[Ts[i]].name())

    @staticmethod
    @always_inline
    def get_id[T: ComponentType]() -> ComponentId:
        """Get the ID of a component type.

        Parameters:
            T: The component type. Constraints: Must be in the list of component types.

        Returns:
            The ID of the component type.

        Constraints:
            The component type must be registered.
        """
        with Zone(function_name="ComponentManager.get_id[T: ComponentType]()"):
            Self.assert_valid_components[T]()

            comptime id = Self._registry.get(reflect[T].name())
            return id.unsafe_value()

    @staticmethod
    @always_inline
    def get_id_arr[*Ts: ComponentType](out ids: Array[ComponentId, len(Ts)]):
        """Get the IDs of multiple component types.

        Parameters:
            Ts: The component types.

        Returns:
            An Array with the IDs of the component types.

        Constraints:
            The component types must be registered and pair-wise different.
        """
        with Zone(
            function_name=(
                "ComponentManager.get_id_arr[*Ts: ComponentType](out ids:"
                " Array[ComponentId, len(Ts)])"
            )
        ):
            Self.assert_unique_components[*Ts]()
            ids = Array[ComponentId, len(Ts)](uninitialized=True)

            comptime for i in range(len(Ts)):
                ids[i] = Self.get_id[Ts[i]]()

    def write_to(self, mut writer: Some[Writer]):
        """Writes the component manager to a writer.

        Args:
            writer: The writer to write to.
        """
        with Zone(
            function_name="ComponentManager.write_to(mut writer: Some[Writer])"
        ):
            writer.write("ComponentManager[")
            comptime if len(Self.ComponentTypes) > 0:
                writer.write(self.get_type_name(0))
            comptime for i in range(1, len(Self.ComponentTypes)):
                writer.write(", ")
                writer.write(self.get_type_name(i))
            writer.write("]")

    @staticmethod
    def get_type_name(id: ComponentId) -> StaticString:
        """Get the name of a component type.

        Args:
            id: The ID of the component type.

        Returns:
            The name of the component type, or `"<UNKNOWN_COMPONENT>"`
            if no component type has this ID.
        """
        with Zone(
            function_name="ComponentManager.get_type_name(id: ComponentId)"
        ):
            comptime for i in range(len(Self.ComponentTypes)):
                if id == i:
                    return reflect[Self.ComponentTypes[i]].name()

            return "<UNKNOWN_COMPONENT>"
