"""Resource types and host-side resource storage.

Provides the `Resources` builder for compile-time access declarations and
`ResourceStorage`, which holds one instance of each resource by type.
"""

from std.traits import (
    is_trivially_copyable,
    is_trivially_deinitable,
    is_trivially_movable,
)
from std.builtin.variadics import TypeList
from .resource_representation import _plain_device_value
from .resource_adapter import (
    DevicePassableResource,
    ResourceAccess,
    ResourceDeviceCache,
    _TransferFrame,
    _TransferStats,
)
from std.reflection import reflect
from std.sys import size_of
from std.os import abort

from max.gpu.host import DeviceContext, DevicePointer

from tracy import Zone

from ._type_list import _TypeChecks
from .unsafe_box import UnsafeBox

comptime ResourceType = Copyable & Deinitable
"""The trait that resources must conform to."""

comptime DeviceResourceType = TrivialRegisterPassable
"""Legacy alias for trivially register-passable resource values.

Ordinary device eligibility is checked recursively by
[.constrain_device_safe_resources]. Owning sources instead opt into
[DevicePassableResource] with access-selected kernel views.
"""


def constrain_device_safe_resources[*Ts: ResourceType]() -> Bool:
    """Checks whether all resource types are safe for device raw-byte transfer.

    Parameters:
        Ts: The resource types to check.

    Returns:
        True when every type has a supported pointer-free trivial representation.
    """
    with Zone(
        function_name=(
            "resource.constrain_device_safe_resources[*Ts: ResourceType]()"
        )
    ):
        comptime for i in range(len(Ts)):
            comptime if not _plain_device_value[Ts[i]]():
                return False
        return True


trait ResourceTypeList:
    """A compile-time list of resource types, such as `ResourceTypes`."""

    comptime count: Int
    """The number of listed resource types."""

    comptime Type[Idx: Int]: ResourceType
    """The resource type at position `Idx`."""


@fieldwise_init
struct ResourceTypes[*ResourceTypes: ResourceType](ResourceTypeList):
    """A compile-time list of resource types.

    Declares the resource types of a [World]:
    `World[ComponentTypes[Position], ResourceTypes[Parameters]]`. A world
    stores only declared resource types. The variadic parameter lists the
    resource types.
    """

    comptime count = len(Self.ResourceTypes)
    """The number of listed resource types."""

    comptime Type[Idx: Int]: ResourceType = Self.ResourceTypes[Idx]
    """The resource type at position `Idx`.

    Parameters:
        Idx: Position in the list, starting at zero.
    """


@fieldwise_init
struct _ResourceTypes[*Types: ResourceType]:
    """Internal type-only resource access group."""

    pass


@fieldwise_init
struct ResourceSpec[
    *ResourceTypes: ResourceType,
    _readonly: _ResourceTypes = _ResourceTypes[](),
    _writeonly: _ResourceTypes = _ResourceTypes[](),
](Sized):
    """Ordered source declarations with read, write, or read_write access.

    The variadic parameter lists the source types; the constructor declares
    them `read_write`.

    Parameters:
        _readonly: Internal source types restricted to read access.
        _writeonly: Internal source types restricted to write access.
    """

    comptime _mode[T: ResourceType] = 1 if Self._readonly.Types.contains[
        T
    ]() else (2 if Self._writeonly.Types.contains[T]() else 3)

    comptime access[T: ResourceType] = ResourceAccess(Self._mode[T])
    """Declared access of a source; undeclared types report `READ_WRITE`.

    Parameters:
        T: The source type.
    """

    comptime read[*Ts: ResourceType] = ResourceSpec[
        *TypeList._Concat[Self.ResourceTypes.values, Ts.values](),
        _readonly=_ResourceTypes[
            *TypeList._Concat[Self._readonly.Types.values, Ts.values]()
        ](),
        _writeonly=Self._writeonly,
    ]
    """Appends read-only sources.

    Parameters:
        Ts: Types exposed as immutable sources or portable views.
    """

    comptime write[*Ts: ResourceType] = ResourceSpec[
        *TypeList._Concat[Self.ResourceTypes.values, Ts.values](),
        _readonly=Self._readonly,
        _writeonly=_ResourceTypes[
            *TypeList._Concat[Self._writeonly.Types.values, Ts.values]()
        ](),
    ]
    """Appends write-only sources.

    Ordinary sources offer host `set` only; device write access is
    unsupported for them. Adapted sources whose adapter supports mutation
    expose `View[True]` over fresh, adapter-initialized output.

    Parameters:
        Ts: Ordinary types available through set, or mutable adapted sources.
    """

    comptime read_write[*Ts: ResourceType] = ResourceSpec[
        *TypeList._Concat[Self.ResourceTypes.values, Ts.values](),
        _readonly=Self._readonly,
        _writeonly=Self._writeonly,
    ]
    """Appends mutable sources preserving existing contents.

    Parameters:
        Ts: Ordinary types exposed as mutable source references, or adapted
            sources exposing `View[True]` over their current contents.
    """

    def __len__(self) -> Int:
        """Returns the number of declared resource types.

        Returns:
            The number of declared resource types.
        """
        with Zone(function_name="ResourceSpec.__len__()"):
            return len(self.ResourceTypes)

    @staticmethod
    def index_of[T: ResourceType]() -> Int:
        """Returns the position of resource type ``T`` in this list.

        Parameters:
            T: The resource type to search for.

        Returns:
            The index of ``T`` if present; otherwise -1.
        """
        with Zone(function_name="ResourceSpec.index_of[T: ResourceType]()"):
            return _TypeChecks[*Self.ResourceTypes].index_of[T]()

    @staticmethod
    def contains[T: ResourceType]() -> Bool:
        """Returns whether resource type ``T`` is in this list.

        Parameters:
            T: The resource type to search for.

        Returns:
            True if ``T`` is present, False otherwise.
        """
        return Self.index_of[T]() != -1


comptime Resources = ResourceSpec[]
"""Builds a resource spec. Chain access declarations and call ``()`` on the final type."""


trait _ResourceSlotLifecycle(Copyable, Defaultable, Deinitable):
    """Operations every resource slot supports.

    `ResourceStorage` selects a slot by its position. Inside the generic
    storage the element type depends on that position, so code that visits all
    slots reaches them through this trait.
    """

    def is_present(self) -> Bool:
        """Returns whether the slot holds a value.

        Returns:
            True when the resource was added and not removed since.
        """
        ...

    def is_leased(self) -> Bool:
        """Returns whether an active invocation binds the slot.

        Returns:
            True between lease acquisition and release.
        """
        ...

    def invalidate_device(mut self):
        """Marks the slot's device copy unknown."""
        ...


struct _ResourceSlot[T: ResourceType](_ResourceSlotLifecycle):
    """Stores one declared resource next to its bookkeeping.

    Parameters:
        T: The resource type stored by this slot.
    """

    var value: Optional[Self.T]
    """The resource, or `None` while it is absent."""

    var revision: UInt64
    """Revision of the last possible mutation; 0 while the slot was never used.
    """

    var leased: Bool
    """Whether an active invocation binds the resource."""

    var device_cache: Optional[ResourceDeviceCache]
    """Device allocations reused by successive device runs."""

    var device_revision: Optional[UInt64]
    """Revision at which the device copy matched the host value."""

    def __init__(out self):
        """Creates an empty slot."""
        self.value = None
        self.revision = 0
        self.leased = False
        self.device_cache = None
        self.device_revision = None

    def __init__(out self, *, copy: Self):
        """Copies the value and revision without any device state.

        Args:
            copy: Slot that is not leased.
        """
        self.value = copy.value.copy()
        self.revision = copy.revision
        self.leased = False
        self.device_cache = None
        self.device_revision = None

    def is_present(self) -> Bool:
        """Returns whether the slot holds a value.

        Returns:
            True when the resource was added and not removed since.
        """
        return Bool(self.value)

    def is_leased(self) -> Bool:
        """Returns whether an active invocation binds the slot.

        Returns:
            True between lease acquisition and release.
        """
        return self.leased

    def invalidate_device(mut self):
        """Marks the slot's device copy unknown."""
        self.device_revision = None


struct ResourceStorage[Resources: ResourceTypeList](Copyable, Movable, Sized):
    """Holds at most one value of each declared resource type.

    The values are elements of a tuple in declaration order. References
    returned by `get` and `read` borrow from the element that holds the value.
    The borrow checker therefore accepts references to different resources
    borrowed mutably together, rejects one resource borrowed mutably twice, and
    rejects using a reference after a `mut self` call on the storage or its
    world, such as `add` or `World.run`.

    Values are stored inline, so moving the storage or its world moves them to
    a new address. Do not keep raw pointers to a resource across a move.

    Every resource carries a revision that conservatively advances on each
    Larecs access that may mutate it (decision 0021). Worlds that opt into
    device copy reuse skip uploading resources whose device copy was
    transferred at the current revision.

    The parameter lists the resource types this storage accepts, as
    `ResourceTypes[...]`.
    """

    comptime _Slot[index: Int]: _ResourceSlotLifecycle = _ResourceSlot[
        Self.Resources.Type[index]
    ]
    """The slot type of the resource declared at position `index`."""

    comptime _Slots = Tuple[
        *TypeList.Tabulate[
            Trait=_ResourceSlotLifecycle, Self.Resources.count, Self._Slot[_]
        ]()
    ]
    """One typed slot per declared resource type, in declaration order."""

    comptime _Origin[parent: Origin, T: ResourceType] = origin_of(
        rebind[_ResourceSlot[T]](
            Pointer[Self, parent](unsafe_from_address=1)[]._slots[
                Self._index_of[T]()
            ]
        ).value.value()
    )
    """The origin of resource `T`'s value in storage whose origin is `parent`."""

    var _slots: Self._Slots
    """The resource values and their bookkeeping."""

    var _poisoned: Bool
    """Whether a device failure left completion unknown."""

    var _clock: UInt64
    """Last issued revision; values are never reused by this storage."""

    var _reuse_device: Bool
    """Whether device runs may skip uploads of unchanged resources."""

    def __init__(out self):
        """Creates an empty resource storage.

        Constraints:
            The declared resource types must be unique.
        """
        comptime for i in range(Self.Resources.count):
            comptime for j in range(i):
                comptime assert (
                    Self.Resources.Type[i] != Self.Resources.Type[j]
                ), "ResourceTypes must list each resource type once"
        with Zone(function_name="ResourceStorage.__init__()"):
            self._slots = Self._Slots()
            self._poisoned = False
            self._clock = 0
            self._reuse_device = False

    def __init__(out self, *, copy: Self):
        """Copies host values and revisions, resetting device allocations.

        Args:
            copy: Idle, healthy resource storage.
        """
        if copy._poisoned or copy._has_leases():
            abort("Cannot copy leased or unusable resources")
        self._slots = copy._slots.copy()
        self._poisoned = False
        self._clock = copy._clock
        self._reuse_device = copy._reuse_device

    def __init__(out self, *, deinit move: Self):
        """Moves idle values and their context-local caches together.

        Args:
            move: Idle storage to transfer; moving a live lease aborts.
        """
        if move._has_leases():
            abort("Cannot move leased resources")
        self._slots = move._slots^
        self._poisoned = move._poisoned
        self._clock = move._clock
        self._reuse_device = move._reuse_device

    def __deinit__(deinit self):
        """Rejects destruction or replacement while resources are leased."""
        if self._has_leases():
            abort("Cannot destroy leased resources")

    @staticmethod
    def _index_of[T: ResourceType]() -> Int:
        """Resolves a resource type to its declared position.

        Parameters:
            T: The resource type to look up.

        Returns:
            The position of `T` in `Resources`, or -1 if it is not declared.
        """
        comptime for i in range(Self.Resources.count):
            comptime if T == Self.Resources.Type[i]:
                return i
        return -1

    @staticmethod
    def _assert_declared[T: ResourceType]():
        """Rejects resource types the world does not declare.

        Parameters:
            T: The resource type to check.

        Constraints:
            `T` must be listed in `Resources`.
        """
        comptime assert Self._index_of[T]() != -1, (
            "Resource type '"
            + reflect[T].name()
            + "' is not declared by the world; add it to ResourceTypes[...]"
        )

    @always_inline
    def _slot[
        T: ResourceType
    ](ref self) -> ref[self._slots[Self._index_of[T]()]] _ResourceSlot[T]:
        """Returns a resource's slot with its concrete type.

        Parameters:
            T: The declared resource type.

        Returns:
            The slot, borrowed from its tuple element.
        """
        # The branch keeps an undeclared type from failing on the tuple's index
        # constraint before `_assert_declared` can name the type.
        comptime if Self._index_of[T]() == -1:
            Self._assert_declared[T]()
            abort()
        else:
            return rebind[_ResourceSlot[T]](self._slots[Self._index_of[T]()])

    @always_inline
    def _value[
        T: ResourceType
    ](ref self) raises -> ref[Self._Origin[origin_of(self), T]] T:
        """Returns a resource without checking leases or advancing revisions.

        Parameters:
            T: The declared resource type.

        Raises:
            Error: If the resource is missing.

        Returns:
            The stored value, borrowed from its slot.
        """
        ref slot = self._slot[T]()
        if not slot.value:
            raise Error(t"The resource `{reflect[T].name()}` does not exist.")
        return slot.value.value()

    def _has_leases(self) -> Bool:
        """Returns whether an active invocation binds any resource.

        Returns:
            True when at least one slot is leased.
        """
        comptime for i in range(Self.Resources.count):
            if self._slots[i].is_leased():
                return True
        return False

    def _check_healthy(self) raises:
        """Rejects reuse when device completion could not be confirmed.

        Raises:
            Error: If a prior device failure left completion unknown.
        """
        if self._poisoned:
            raise Error("World is unusable after unconfirmed device completion")

    @always_inline
    def _check[T: ResourceType](self) raises:
        """Rejects access during a live binding or after queue failure.

        Parameters:
            T: The declared resource type.

        Raises:
            Error: If the resource is leased or the world cannot safely run
                again.
        """
        self._check_healthy()
        if self._slot[T]().leased:
            raise Error(
                t"Resource `{reflect[T].name()}` is bound by an active"
                t" invocation"
            )

    def __len__(self) -> Int:
        """Returns the number of stored resources.

        Returns:
            The number of stored resources.
        """
        with Zone(function_name="ResourceStorage.__len__()"):
            var count = 0
            comptime for i in range(Self.Resources.count):
                count += Int(self._slots[i].is_present())
            return count

    def add[*Ts: ResourceType](mut self, var *resources: *Ts) raises:
        """Adds resources.

        Parameters:
            Ts: The types of the resources to add.

        Args:
            resources: The resources to add.

        Raises:
            Error: If a resource already exists, is leased, or storage is unusable.

        Constraints:
            Ts must contain each resource type at most once, and every type
            must be declared in `Resources`.
        """
        comptime for i in range(len(Ts)):
            Self._assert_declared[Ts[i]]()
        comptime assert _TypeChecks[*Ts].unique(), (
            "ResourceStorage.add requires unique resource types; pass"
            " only one value of each type (use set to replace a"
            " resource)."
        )

        with Zone(
            function_name=(
                "ResourceStorage.add[*Ts: ResourceType](var *resources: *Ts)"
            )
        ):
            var conflicting_ids = List[StringSpan[ImmStaticOrigin]](capacity=0)

            comptime for i in range(len(Ts)):
                self._check[Ts[i]]()
                if self._slot[Ts[i]]().value:
                    conflicting_ids.append(reflect[Ts[i]].name())

            if conflicting_ids:
                raise Error("Duplicate resource: " + ", ".join(conflicting_ids))

            def take_resource[idx: Int](var resource: Ts[idx]) {mut self}:
                self._store(resource^)

            resources^.consume_elements(take_resource)

    def set[
        *Ts: ResourceType, add_if_not_found: Bool = False
    ](mut self, var *resources: *Ts) raises:
        """Sets the values of resources.

        Parameters:
            Ts: The types of the resources to set.
            add_if_not_found: If true, adds resources that do not exist.

        Args:
            resources: The resources to set.

        Raises:
            Error: If a resource is missing, leased, or storage is unusable.

        Constraints:
            Every type must be declared in `Resources`.
        """
        comptime for i in range(len(Ts)):
            Self._assert_declared[Ts[i]]()

        with Zone(
            function_name=(
                "ResourceStorage.set[*Ts: ResourceType, add_if_not_found:"
                " Bool](var *resources: *Ts)"
            )
        ):
            comptime for i in range(len(Ts)):
                self._check[Ts[i]]()
            comptime if not add_if_not_found:
                var conflicting_ids = List[StringSpan[ImmStaticOrigin]]()

                comptime for i in range(len(Ts)):
                    if not self._slot[Ts[i]]().value:
                        conflicting_ids.append(reflect[Ts[i]].name())

                if len(conflicting_ids) > 0:
                    raise Error(
                        "Unknown resource: " + ", ".join(conflicting_ids)
                    )

            def take_resource[idx: Int](var resource: Ts[idx]) {mut self}:
                self._store(resource^)

            resources^.consume_elements(take_resource)

    @always_inline
    def _store[T: ResourceType](mut self, var resource: T):
        """Moves a value into its slot and advances its revision.

        Parameters:
            T: The declared resource type.

        Args:
            resource: The value, which replaces a present one.
        """
        comptime if conforms_to(T, DevicePassableResource):
            comptime assert conforms_to(T, DevicePassableResource)
            _validate_adapter_type[T]()
        self._slot[T]().value = resource^
        _ = self._touch[T]()

    def remove[*Ts: ResourceType](mut self) raises:
        """Removes resources.

        Parameters:
            Ts: The types of the resources to remove.

        Raises:
            Error: If a resource is missing, leased, or storage is unusable.

        Constraints:
            Every type must be declared in `Resources`.
        """
        with Zone(function_name="ResourceStorage.remove[*Ts: ResourceType]()"):
            comptime for i in range(len(Ts)):
                self._check[Ts[i]]()
            comptime for i in range(len(Ts)):
                ref slot = self._slot[Ts[i]]()
                if not slot.value:
                    raise Error(
                        t"The resource `{reflect[Ts[i]].name()}` does not"
                        t" exist."
                    )
                slot = _ResourceSlot[Ts[i]]()

    @always_inline
    def get[
        T: ResourceType
    ](ref self) raises -> ref[Self._Origin[origin_of(self), T]] T:
        """Gets a resource.

        Parameters:
            T: The type of the resource to get.

        Raises:
            Error: If the resource is missing, leased, or storage is unusable.

        Returns:
            A reference to the stored value, preserving the mutability of the
            storage access. A `mut self` call on the storage or its world, such
            as `add` or `World.run`, ends it.

        Constraints:
            `T` must be declared in `Resources`.

        Note:
            Through mutable storage, every call counts as a mutation and
            invalidates the resource's device copy, even if the reference is
            only read. Use `read` for reads between device runs.
        """
        with Zone(function_name="ResourceStorage.get[T: ResourceType]()"):
            Self._assert_declared[T]()
            self._check[T]()
            comptime if origin_of(self).mut:
                _ = Pointer(to=self).unsafe_mut_cast[True]()[]._touch[T]()
            return self._value[T]()

    @always_inline
    def read[
        T: ResourceType
    ](self) raises -> ref[Self._Origin[origin_of(self), T]] T:
        """Gets an immutable resource reference without counting a mutation.

        Unlike `get` through mutable storage, this keeps an unchanged
        resource's device copy reusable in worlds that opted into
        `reuse_device_copies`.

        Parameters:
            T: The type of the resource to read.

        Raises:
            Error: If the resource is missing, leased, or storage is unusable.

        Returns:
            An immutable reference to the stored value; see `get`.

        Constraints:
            `T` must be declared in `Resources`.
        """
        with Zone(function_name="ResourceStorage.read[T: ResourceType]()"):
            Self._assert_declared[T]()
            self._check[T]()
            return self._value[T]()

    def invalidate_device[T: ResourceType](mut self):
        """Marks one resource's device copy stale.

        Call this after mutating a resource through a raw pointer in a world
        that reuses device copies. The next device run uploads the resource
        again.

        Parameters:
            T: The resource type whose device copy is invalidated.

        Constraints:
            `T` must be declared in `Resources`.
        """
        self._slot[T]().invalidate_device()

    @always_inline
    def has[T: ResourceType](mut self) -> Bool:
        """Checks if the resource is present.

        Parameters:
            T: The type of the resource to check.

        Returns:
            True if the resource is present, otherwise False.

        Constraints:
            `T` must be declared in `Resources`.
        """
        with Zone(function_name="ResourceStorage.has[T: ResourceType]()"):
            return self._slot[T]().is_present()

    def _invalidate_device_copies(mut self):
        """Marks every resource's device copy stale."""
        comptime for i in range(Self.Resources.count):
            self._slots[i].invalidate_device()

    def _set_reuse_device(mut self, enabled: Bool):
        """Enables or disables skipping unchanged resource uploads.

        Disabling discards every device copy record.

        Args:
            enabled: Whether device runs may reuse unchanged device copies.
        """
        self._reuse_device = enabled
        if not enabled:
            self._invalidate_device_copies()

    @always_inline
    def _touch[T: ResourceType](mut self) -> UInt64:
        """Advances a resource's revision after a possible mutation.

        Parameters:
            T: The declared resource type.

        Returns:
            The new revision, greater than every revision issued before.
        """
        self._clock += 1
        self._slot[T]().revision = self._clock
        return self._clock

    def _device_copy_current[T: ResourceType](self) -> Bool:
        """Checks whether a reusable device copy matches the host value.

        Parameters:
            T: The declared resource type.

        Returns:
            Whether reuse is enabled, a cache exists, and its record matches.
        """
        ref slot = self._slot[T]()
        if not self._reuse_device or not slot.device_cache:
            return False
        guard case .some(revision) = slot.device_revision else:
            return False
        return revision == slot.revision


def _view_device_value[T: AnyType, allow_mutable: Bool = False]() -> Bool:
    """Checks trivial descriptors, permitting adapter-managed pointers.

    Parameters:
        T: Descriptor or nested field type.
        allow_mutable: Whether mutable pointers are permitted (mutable views).

    Returns:
        Whether the representation can be used as a kernel descriptor.
        Pointer addresses and sample validity remain the adapter's contract.
    """
    comptime if not conforms_to(T, Copyable):
        return False
    else:
        comptime assert conforms_to(T, Copyable)
        comptime if not (
            is_trivially_copyable[T]
            and is_trivially_deinitable[T]
            and is_trivially_movable[T]
        ):
            return False
        elif not reflect[T].is_struct():
            return False
        elif reflect[T].name().startswith("std.memory.pointer.Pointer[False,"):
            return True
        elif reflect[T].name().startswith("std.memory.pointer.Pointer[True,"):
            return allow_mutable
        elif T == Bool or reflect[T].name().startswith("SIMD["):
            return True
        else:
            comptime fields = reflect[T].field_types()
            comptime for i in range(len(fields)):
                comptime if not _view_device_value[fields[i], allow_mutable]():
                    return False
            return True


def _validate_adapter_type[T: DevicePassableResource]():
    """Checks source, adapter, and view agreement at registration.

    Parameters:
        T: Opt-in source type.

    Constraints:
        Adapter types must match the source. The read view is an immutable
        trivial descriptor; mutable views may also hold mutable pointers.
        Concurrent mutation requires mutation support.
    """
    comptime assert (
        T.Adapter.Source == T
    ), "Adapter.Source must equal the resource type"
    comptime assert (
        T.View[False] == T.Adapter.View[False]
        and T.View[True] == T.Adapter.View[True]
    ), "View must forward to Adapter.View"
    comptime assert (
        T.KernelView == T.View[False]
    ), "KernelView must equal View[False]"
    comptime assert _view_device_value[
        T.View[False]
    ](), "KernelView requires trivial metadata and immutable pointers"
    comptime assert (
        T.Adapter.supports_mutation
        or not T.Adapter.supports_concurrent_mutation
    ), "supports_concurrent_mutation requires supports_mutation"
    comptime if T.Adapter.supports_mutation:
        comptime assert _view_device_value[
            T.View[True], True
        ](), "View[True] requires trivial metadata and adapter-managed pointers"


def _validate_adapter_mutation[T: DevicePassableResource, parallel: Bool]():
    """Checks that an adapter supports a declared mutable access.

    Parameters:
        T: Opt-in source type.
        parallel: Whether device or threaded execution was requested.

    Constraints:
        Mutable access requires `supports_mutation`, plus
        `supports_concurrent_mutation` when `parallel` is true.
    """
    comptime assert T.Adapter.supports_mutation, (
        "DevicePassableResource mutable access requires"
        " Adapter.supports_mutation"
    )
    comptime assert not parallel or T.Adapter.supports_concurrent_mutation, (
        "Device or threaded mutable adapted access requires"
        " Adapter.supports_concurrent_mutation"
    )


def _validate_resource_spec[
    spec: ResourceSpec, device: Bool, concurrent: Bool = False
]():
    """Checks source identity and access before any execution backend.

    Parameters:
        spec: Invocation declarations.
        device: Whether device execution was requested, including fallback hosts.
        concurrent: Whether threaded host execution was requested.

    Constraints:
        Sources must be unique. Mutable adapted access requires
        `supports_mutation`, plus `supports_concurrent_mutation` for device or
        threaded execution. Device write-only ordinary resources are unsupported.
    """
    comptime for i in range(len(spec)):
        comptime T = spec.ResourceTypes[i]
        comptime for j in range(i):
            comptime assert (
                T != spec.ResourceTypes[j]
            ), "Duplicate resource source declaration"
        comptime if conforms_to(T, DevicePassableResource):
            comptime assert conforms_to(T, DevicePassableResource)
            _validate_adapter_type[T]()
            comptime if spec._mode[T] != 1:
                _validate_adapter_mutation[T, device or concurrent]()
        elif device:
            comptime assert (
                spec._mode[T] != 2
            ), "Device write-only resources are unsupported"
            comptime assert _plain_device_value[T](), (
                "Device resources require pointer-free trivial plain values or"
                " DevicePassableResource"
            )


struct _ResourceInvocation[
    Resources: ResourceTypeList,
    //,
    spec: ResourceSpec,
    origin: MutOrigin,
](Movable):
    """Retains source leases and host descriptors for one synchronous run.

    Lifecycle: the constructor validates every declaration and source before
    leasing; host binding or device preparation creates invocation-owned views;
    kernels share them across all ranges and chunks; device outputs are staged
    and published after completion; `finalize` then completes mutable adapted
    results once; `release` ends the leases.

    The inferred parameter lists the resource types that the storage declares.

    Parameters:
        spec: Ordered source access declarations.
        origin: Borrow of the source storage retained through invocation release.
    """

    comptime _mutable_adapted[T: ResourceType] = conforms_to(
        T, DevicePassableResource
    ) and Self.spec._mode[T] != 1
    """Whether `T` is an adapted source bound through its mutable view."""

    var _storage: Pointer[ResourceStorage[Self.Resources], Self.origin]
    var _views: Array[Optional[UnsafeBox], len(Self.spec)]
    var pointers: Array[Pointer[UInt8, MutUntrackedOrigin], len(Self.spec)]
    var _leased: Bool

    def __init__(
        out self, ref[Self.origin] storage: ResourceStorage[Self.Resources]
    ) raises:
        """Validates every source before acquiring any invocation leases.

        Args:
            storage: Authoritative source storage retained by the caller.

        Raises:
            Error: If a source is missing, leased, unusable, or invalid.
        """
        self._storage = Pointer(to=storage)
        self._views = {fill = None}
        self.pointers = {uninitialized = True}
        self._leased = False
        storage._check_healthy()
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            storage._check[T]()
            ref source = storage._value[T]()
            comptime if conforms_to(T, DevicePassableResource):
                comptime assert conforms_to(T, DevicePassableResource)
                T.Adapter.validate(
                    Pointer(to=source).unsafe_bitcast[T.Adapter.Source]()[]
                )
        comptime for i in range(len(Self.spec)):
            storage._slot[Self.spec.ResourceTypes[i]]().leased = True
        self._leased = True

    def __deinit__(deinit self):
        """Releases invocation leases after the synchronous execution boundary.
        """
        self.release()

    def release(mut self):
        """Ends the source lease explicitly after the last kernel and queue use.
        """
        if self._leased:
            self._leased = False
            comptime for i in range(len(Self.spec)):
                self._storage[]._slot[
                    Self.spec.ResourceTypes[i]
                ]().leased = False

    def bind_host(mut self) raises:
        """Constructs host descriptors without queueing device work.

        Advances the revision of every resource declared writable, since the
        host kernel may mutate it. Mutable adapted sources prepare their host
        backing storage here, once for all ranges and chunks.

        Raises:
            Error: If host descriptor construction or preparation fails.
        """
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            comptime if Self.spec._mode[T] != 1:
                _ = self._storage[]._touch[T]()
            ref source = self._storage[]._value[T]()
            comptime if conforms_to(T, DevicePassableResource):
                comptime assert conforms_to(T, DevicePassableResource)
                comptime if Self.spec._mode[T] == 1:
                    self._views[i] = UnsafeBox(
                        T.Adapter.bind_host(
                            Pointer(to=source).unsafe_bitcast[
                                T.Adapter.Source
                            ]()[]
                        )
                    )
                    self.pointers[i] = self._view_pointer[T.View[False]](i)
                else:
                    self._views[i] = UnsafeBox(
                        T.Adapter.bind_host_mutable[Self.spec.access[T]](
                            Pointer(to=source).unsafe_bitcast[
                                T.Adapter.Source
                            ]()[]
                        )
                    )
                    self.pointers[i] = self._view_pointer[T.View[True]](i)
            else:
                self.pointers[i] = Pointer[UInt8, MutUntrackedOrigin](
                    unsafe_from_address=Int(Pointer(to=source))
                )

    def _view_pointer[
        V: TrivialRegisterPassable
    ](self, index: Int) -> Pointer[UInt8, MutUntrackedOrigin]:
        """Addresses one retained host descriptor.

        Parameters:
            V: Stored descriptor type.

        Args:
            index: Declaration position whose descriptor is boxed.

        Returns:
            Untracked byte pointer valid until the invocation is destroyed.
        """
        return Pointer[UInt8, MutUntrackedOrigin](
            unsafe_from_address=Int(
                Pointer(to=self._views[index].unsafe_value().unsafe_get[V]())
            )
        )

    def complete_without_launch(mut self) raises:
        """Prepares and finalizes mutable adapted sources for an empty device run.

        No rows match, so no device work is queued: `WRITE` output is
        initialized on the host and every mutable adapted source is finalized,
        exactly as for a host run without matches. Other sources are untouched.

        Raises:
            Error: If preparation or finalization fails.
        """
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            comptime if Self._mutable_adapted[T]:
                comptime assert conforms_to(T, DevicePassableResource)
                _ = self._storage[]._touch[T]()
                self._storage[].invalidate_device[T]()
                ref source = self._storage[]._value[T]()
                _ = T.Adapter.bind_host_mutable[Self.spec.access[T]](
                    Pointer(to=source).unsafe_bitcast[T.Adapter.Source]()[]
                )
        self.finalize()

    def finalize(mut self) raises:
        """Completes every mutable adapted result after execution and publication.

        Runs once per invocation, after every kernel range or worker finished
        and staged device outputs were published. Every finalizer runs even if
        an earlier adapter fails; the first error is raised after the loop.

        Raises:
            Error: The first adapter result failure; outputs stay published.
        """
        var first_error = Optional[Error]()
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            comptime if Self._mutable_adapted[T]:
                comptime assert conforms_to(T, DevicePassableResource)
                ref source = self._storage[]._value[T]()
                try:
                    T.Adapter.finalize[Self.spec.access[T]](
                        Pointer(to=source).unsafe_bitcast[T.Adapter.Source]()[]
                    )
                except error:
                    if not first_error:
                        first_error = error^
        if first_error:
            raise first_error.value()

    def validate_device(self, context: DeviceContext[]) raises:
        """Checks every existing cache's context before any queue work.

        Args:
            context: The world's execution queue.

        Raises:
            Error: If an existing cache belongs to a different context.
        """
        comptime for i in range(len(Self.spec)):
            ref slot = self._storage[]._slot[Self.spec.ResourceTypes[i]]()
            if slot.device_cache:
                if slot.device_cache.value().context != context:
                    raise Error(
                        "Resource cache belongs to a different device context"
                    )

    def bind_device(
        mut self, context: DeviceContext[], mut frame: _TransferFrame
    ) raises -> Array[
        DevicePointer[mut=True, DType.uint8, MutUntrackedOrigin], len(Self.spec)
    ]:
        """Uploads current resources using source-keyed context-local caches.

        Skips preparation and upload of a resource whose device copy matches
        its current revision when the world reuses device copies. Every
        other device copy, and every copy the kernel may write, is marked
        unknown before work is queued, so a failure leaves no stale record.
        Mutable adapted sources are prepared on every call.

        Args:
            context: The world's device queue.
            frame: Invocation-owned staging and publication state.

        Raises:
            Error: If cache ownership, allocation, or preparation fails.

        Returns:
            Device pointers indexed by source declaration order.
        """
        var result = Array[
            DevicePointer[mut=True, DType.uint8, MutUntrackedOrigin],
            len(Self.spec),
        ](uninitialized=True)
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            ref slot = self._storage[]._slot[T]()
            if not slot.device_cache:
                slot.device_cache = ResourceDeviceCache(context)
            var reuse = (
                self._storage[]._device_copy_current[T]()
                and not Self._mutable_adapted[T]
            )
            # Copies the kernel may write are unknown until commit_device.
            if not reuse or Self.spec._mode[T] != 1:
                slot.invalidate_device()
            ref source = self._storage[]._value[T]()
            ref cache = slot.device_cache.value()
            if cache.context != context:
                raise Error(
                    "Resource cache belongs to a different device context"
                )
            comptime if conforms_to(T, DevicePassableResource):
                comptime assert conforms_to(T, DevicePassableResource)
                if not reuse:
                    cache._uploaded = _TransferStats()
                    cache._downloads.clear()
                    comptime if Self.spec._mode[T] == 1:
                        var view = T.Adapter.prepare_device(
                            Pointer(to=source).unsafe_bitcast[
                                T.Adapter.Source
                            ]()[],
                            cache,
                        )
                        _ = cache._descriptor(view)
                    else:
                        var view = T.Adapter.prepare_device_mutable[
                            Self.spec.access[T]
                        ](
                            Pointer(to=source).unsafe_bitcast[
                                T.Adapter.Source
                            ]()[],
                            cache,
                        )
                        _ = cache._descriptor(view)
                    frame.uploaded.add(cache._uploaded)
                result[i] = rebind[
                    DevicePointer[mut=True, DType.uint8, MutUntrackedOrigin]
                ](cache._buffers[-1].device_ptr())
            else:
                var descriptor = cache._ensure(-1, max(1, size_of[T]()))
                if size_of[T]() > 0 and not reuse:
                    frame.upload(
                        descriptor.create_sub_buffer[DType.uint8](
                            0, size_of[T]()
                        ),
                        Pointer(to=source)
                        .unsafe_bitcast[UInt8]()
                        .unsafe_mut_cast[False](),
                    )
                result[i] = rebind[
                    DevicePointer[mut=True, DType.uint8, MutUntrackedOrigin]
                ](cache._buffers[-1].device_ptr())
        # DevicePointer borrows the cached DeviceBuffer object itself. Never
        # form it from the temporary native handle returned by _ensure.
        return result^

    def commit_device(mut self):
        """Records device copies after successful synchronization and publication.

        Advances the revision of every resource the kernel could write, since
        publication changed its host value. With device copy reuse enabled,
        stamps each device copy with the revision it now matches. Mutable
        adapted sources are never reused, so they receive no record.
        """
        ref storage = self._storage[]
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            comptime if Self.spec._mode[T] != 1:
                _ = storage._touch[T]()
            comptime if not Self._mutable_adapted[T]:
                ref slot = storage._slot[T]()
                if storage._reuse_device and slot.device_cache:
                    slot.device_revision = slot.revision

    def download(mut self, mut frame: _TransferFrame) raises:
        """Stages mutable resource outputs without publishing partial results.

        Plain read_write resources download their bytes. Mutable adapted
        sources stage their outputs through the adapter.

        Args:
            frame: Invocation's staged output owner.

        Raises:
            Error: If enqueueing a resource download fails.
        """
        comptime for i in range(len(Self.spec)):
            comptime T = Self.spec.ResourceTypes[i]
            comptime if Self._mutable_adapted[T]:
                comptime assert conforms_to(T, DevicePassableResource)
                ref source = self._storage[]._value[T]()
                ref cache = self._storage[]._slot[T]().device_cache.value()
                try:
                    T.Adapter.stage_device_results[Self.spec.access[T]](
                        Pointer(to=source).unsafe_bitcast[T.Adapter.Source]()[],
                        cache,
                    )
                finally:
                    while len(cache._downloads) > 0:
                        frame.downloads.append(cache._downloads.pop())
            elif Self.spec._mode[T] == 3 and size_of[T]() > 0:
                ref source = self._storage[]._value[T]()
                frame.download(
                    self._storage[]
                    ._slot[T]()
                    .device_cache.value()
                    ._buffers[-1]
                    .create_sub_buffer[DType.uint8](0, size_of[T]()),
                    Pointer[UInt8, MutUntrackedOrigin](
                        unsafe_from_address=Int(Pointer(to=source))
                    ),
                )


def _synchronize_queue(context: DeviceContext[]) raises:
    """Confirms completion on the invocation's device queue.

    Args:
        context: Queue to drain.

    Raises:
        Error: If completion cannot be confirmed.
    """
    context.synchronize()


def _drain_failed_device[
    Resources: ResourceTypeList,
    //,
    Sync: def(DeviceContext[]) raises thin -> None = _synchronize_queue,
](
    mut resources: ResourceStorage[Resources],
    context: DeviceContext[],
    var error: Error,
    mut world_unusable: Bool,
) raises:
    """Drains failed work, poisoning execution if completion remains unknown.

    Parameters:
        Resources: Resource types declared by the storage.
        Sync: Queue completion operation; substitutable for deterministic tests.

    Args:
        resources: Source storage disabled after unconfirmed completion.
        context: Queue used by the failed invocation.
        error: Original failure, preserved when draining succeeds.
        world_unusable: World-level flag retained across resource storage replacement.

    Raises:
        Error: Original failure or combined operation/completion failures.
    """
    try:
        Sync(context)
    except drain_error:
        world_unusable = True
        resources._poisoned = True
        raise Error(
            t"Device failure: {String(error)}; completion unconfirmed:"
            t" {String(drain_error)}"
        )
    raise error^
