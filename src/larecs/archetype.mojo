"""Column-based storage for entities sharing the same set of components.

Provides `Archetype`, which stores component data for all entities with an
identical component composition in contiguous, SIMD-friendly columns.
"""

from std.sys.defines import is_defined
from std.reflection import reflect
from std.memory import (
    Layout,
    ThinAllocation,
    alloc,
    dealloc,
    unsafe_uninit_copy_n,
    unsafe_uninit_move_n,
    unsafe_destroy_n,
)
from std.bit import next_power_of_two
from std.collections.check_bounds import check_bounds

from tracy import Zone

from .entity import Entity, _match_type
from .component import (
    ComponentType,
    ComponentManager,
)
from ._disjoint_origins import DisjointOrigins
from .bitmask import BitMask
from .filter import Filter
from .pool import EntityPool
from .types import ComponentId
from ._utils import (
    _assert_range_in_bounds,
    assert_unreachable,
)
from .error import LarecsError, ComponentError


@always_inline
def _retained_component_mask(
    source: BitMask, destination: BitMask, excluded: BitMask
) -> BitMask:
    """Select initialized source values that may be moved without destruction.

    Args:
        source: Components initialized in the source rows.
        destination: Components present in the destination archetype.
        excluded: Removed or replaced components that must stay in the source.

    Returns:
        Shared components whose ownership transfers to the destination.
    """
    return source & destination & ~excluded


comptime DEFAULT_CAPACITY = 32
"""Default capacity of an archetype."""

comptime MutArchetypeRowAccessor = ArchetypeRowAccessor[
    archetype_mutability=True, ...
]
"""An accessor with mutable references to an archetype row and its components."""


struct ArchetypeRowAccessor[
    archetype_mutability: Bool,
    //,
    archetype_origin: Origin[mut=archetype_mutability],
    *ComponentTypes: ComponentType,
    filter: Filter = Filter(),
](Movable):
    """Accessor for an Entity.

    Caution: use this only in the context it was created in.
    In particular, do not store it anywhere.

    Parameters:
        archetype_mutability: Whether the reference to the list is mutable.
        archetype_origin: The lifetime of the List.
        ComponentTypes: The types of the components.
        filter: The compile-time [..filter.Filter] this accessor was
            created with, if any. When a component is included by
            `filter`, `get[T]()` accesses it with a compile-time
            guarantee that it exists, instead of `unsafe_get[T]()`'s
            runtime check. Accessors created without a filter (the
            default) can only use `unsafe_get`/`has`.
    """

    comptime Archetype = Archetype[*Self.ComponentTypes]
    """The archetype of the entity."""

    # As in `EntityAccessor`, this folds with builtin operations only, so the
    # parser sees the mutability of the reference that `get` returns.
    comptime _writes[T: ComponentType] = TypeList[
        Self.filter._written.ComponentTypes.values
    ]().reduce[
        False, _match_type[T, _, _]
    ] if Self.archetype_mutability else False

    comptime _Origins = DisjointOrigins[len(Self.ComponentTypes)]
    """One origin per component type, projected from `archetype_origin`."""

    comptime _StoredOrigin[T: ComponentType] = Self._Origins.SlotOrigin[
        Self.archetype_origin,
        ComponentManager[*Self.ComponentTypes].get_id[T](),
    ]
    """The origin of `T` within `archetype_origin`."""

    comptime _ComponentOrigin[T: ComponentType] = type_of(
        Pointer[NoneType, Self._StoredOrigin[T]](
            unsafe_from_address=1
        ).unsafe_mut_cast[Self._writes[T]]()
    ).origin
    """The origin of `T` within `archetype_origin`, immutable unless it is
    mutable and the filter declares `T` writable."""

    var _archetype: Pointer[Self.Archetype, Self.archetype_origin]
    """Pointer to the archetype that owns this entity row."""
    var _index_in_archetype: Int
    """Index of the entity row within the archetype."""

    @doc_hidden
    def __init__(
        out self: ArchetypeRowAccessor[
            Self.archetype_origin, *Self.ComponentTypes, filter=Self.filter
        ],
        ref[Self.archetype_origin] archetype: Self.Archetype,
        index_in_archetype: Int,
    ):
        """
        Args:
            archetype: The archetype of the entity.
            index_in_archetype: The index of the entity in the archetype.
        """
        with Zone(
            function_name=(
                "ArchetypeRowAccessor.__init__(ref archetype: Self.Archetype,"
                " index_in_archetype: Int)"
            )
        ):
            self._archetype = Pointer(to=archetype)
            self._index_in_archetype = index_in_archetype

    @always_inline
    def get_entity(self) -> Entity:
        """Returns the entity of the accessor.

        Returns:
            The entity of the accessor.
        """

        with Zone(function_name="ArchetypeRowAccessor.get_entity()"):
            return self._archetype[].get_entity(self._index_in_archetype)

    @__unsafe_nested_origins_read_only
    @always_inline
    def get[
        T: ComponentType
    ](ref self) raises LarecsError -> ref[Self._ComponentOrigin[T]] T:
        """Returns a reference to a component guaranteed by this accessor's filter.

        Parameters:
            T: The type of the component.

        Raises:
            LarecsError: Never in practice -- `T`'s presence is guaranteed
                by `filter` (see Constraints below). Declared because the
                underlying storage lookup is, in general, a runtime check.

        Returns:
            A reference to the component of the entity. It is mutable only
            when the accessor is mutable and the filter declares `T` writable
            (via `Filter.write` or `Filter.read_write`).

        Constraints:
            `T` must be included by the [..filter.Filter] this accessor
            was created with and declared readable (via `Filter.read` or
            `Filter.read_write`), as `EntityAccessor.get` requires. Every
            archetype an accessor with that filter can be created for is
            guaranteed to carry `T`, so this is enforced at compile time
            rather than by a runtime check. Use `unsafe_get[T]()` for
            components the filter doesn't guarantee, or `has[T]()` to check
            first.
        """
        with Zone(function_name="ArchetypeRowAccessor.get[T: ComponentType]()"):
            comptime assert Self.filter.includes[T](), (
                "Component type is not included by this accessor's"
                " filter. Use unsafe_get[T]() to access components not"
                " guaranteed by the filter, or has[T]() to check first."
            )
            comptime assert Self.filter.reads[T], (
                "Component type is declared write-only by this accessor's"
                " filter (via Filter.write) -- it cannot be read. Use"
                " Filter.read or Filter.read_write to make it readable."
            )

            return (
                Pointer(
                    to=self._archetype[].get_component[T](
                        self._index_in_archetype,
                    )
                )
                .unsafe_mut_cast[Self._writes[T]]()
                .unsafe_origin_cast[Self._ComponentOrigin[T]]()[]
            )

    @__unsafe_nested_origins_read_only
    @always_inline
    def unsafe_get[
        T: ComponentType
    ](ref self) raises LarecsError -> ref[Self._StoredOrigin[T]] T:
        """Returns a reference to the given component, checked at runtime.

        Unlike `get[T]()`, `T` need not be included by this accessor's
        filter -- this is the escape hatch for components that may or
        may not be present on the underlying archetype. Check with
        `has[T]()` first, or catch the raised error.

        Parameters:
            T: The type of the component.

        Raises:
            LarecsError: If the entity's archetype does not contain the component.

        Returns:
            A reference to the component of the entity.
        """
        with Zone(
            function_name="ArchetypeRowAccessor.unsafe_get[T: ComponentType]()"
        ):
            self._archetype[].assert_has_components[T]()

            return Pointer(
                to=self._archetype[].get_component[T](
                    self._index_in_archetype,
                )
            ).unsafe_origin_cast[Self._StoredOrigin[T]]()[]

    @always_inline
    def set[
        *Ts: ComponentType
    ](
        self, var *components: *Ts
    ) raises LarecsError where Self.archetype_origin.mut:
        """
        Overwrites components for an [..entity.Entity], using the given content.

        Parameters:
            Ts:        The types of the components.

        Args:
            components: The new components.

        Raises:
            LarecsError: If the entity's archetype does not contain one of the components.

        Constraints:
            A component that the accessor's [..filter.Filter] includes must
            be declared writable (via `Filter.write` or `Filter.read_write`).
            Components the filter does not include are not checked, like
            `unsafe_get`.
        """
        with Zone(
            function_name=(
                "ArchetypeRowAccessor.set[*Ts: ComponentType](var *components:"
                " *Ts)"
            )
        ):
            ComponentManager[*Self.ComponentTypes].assert_unique_components[
                *Ts
            ]()

            comptime for i in range(len(Ts)):
                comptime assert (
                    not Self.filter.includes[Ts[i]]()
                    or Self.filter.writes[Ts[i]]
                ), (
                    "Component type is declared read-only by this accessor's"
                    " filter (via Filter.read) -- it cannot be written. Use"
                    " Filter.write or Filter.read_write to make it writable."
                )

            ref archetype = self._archetype.unsafe_mut_cast[True]()[]
            archetype.set_components[*Ts](
                self._index_in_archetype, *components^
            )

    @always_inline
    def has[T: ComponentType](self) -> Bool:
        """
        Returns whether an [..entity.Entity] has a given component.

        Parameters:
            T: The type of the component.

        Returns:
            Whether the entity has the component.
        """
        with Zone(function_name="ArchetypeRowAccessor.has[T: ComponentType]()"):
            return self._archetype[].has_components[T]()


struct _ComponentColumn(Copyable, Deinitable, Movable):
    """Owns one type-erased component column allocation.

    The allocation is erased only while it is stored. Lifecycle operations keep
    the concrete component type through callbacks installed by the constructor.
    """

    comptime Data = Optional[ThinAllocation[Byte]]
    """Type-erased optional allocation used to store component data."""

    var _data: Self.Data
    """The allocation containing the column's component values."""
    var _destroy: def(
        var allocation: ThinAllocation[Byte], length: Int, capacity: Int
    ) thin
    """Callback that destroys initialized values and frees a column allocation."""
    var _copy: def(
        data: Self.Data, length: Int, capacity: Int
    ) thin -> Self.Data
    """Callback that copies initialized values into a new allocation."""
    var _resize: def(
        mut data: Self.Data,
        length: Int,
        old_capacity: Int,
        new_capacity: Int,
    ) thin -> Self.Data
    """Callback that moves values into an allocation with a new capacity."""
    var _swap_remove: def(
        mut data: Self.Data, length: Int, remove_idx: Int
    ) thin
    """Callback that removes and destroys one value from a column."""
    var _swap_rows: def(mut data: Self.Data, first: Int, second: Int) thin
    """Callback that exchanges two initialized values using typed movement."""
    var _clear_values: def(mut data: Self.Data, length: Int) thin
    """Callback that destroys initialized values without freeing the allocation."""

    @staticmethod
    def _empty_destroy(
        var data: ThinAllocation[Byte], length: Int, capacity: Int
    ):
        """Frees an empty column allocation without destroying values."""
        with Zone(
            function_name=(
                "_ComponentColumn._empty_destroy(var data:"
                " ThinAllocation[Byte], length: Int, capacity: Int)"
            )
        ):
            dealloc(data^.unsafe_with_layout(Layout[Byte](length=capacity)))

    @staticmethod
    def _empty_copy(data: Self.Data, length: Int, capacity: Int) -> Self.Data:
        """Returns no allocation for an untyped empty column."""
        with Zone(
            function_name=(
                "_ComponentColumn._empty_copy(data: Self.Data, length: Int,"
                " capacity: Int)"
            )
        ):
            return None

    @staticmethod
    def _empty_resize(
        mut data: Self.Data,
        length: Int,
        old_capacity: Int,
        new_capacity: Int,
    ) -> Self.Data:
        """Leaves an untyped empty column without allocating storage."""
        with Zone(
            function_name=(
                "_ComponentColumn._empty_resize(mut data: Self.Data, length:"
                " Int, old_capacity: Int, new_capacity: Int)"
            )
        ):
            return None

    @staticmethod
    def _empty_swap_remove(mut data: Self.Data, length: Int, remove_idx: Int):
        """Does nothing because an untyped empty column has no values."""
        with Zone(
            function_name=(
                "_ComponentColumn._empty_swap_remove(mut data: Self.Data,"
                " length: Int, remove_idx: Int)"
            )
        ):
            pass

    @staticmethod
    def _empty_swap_rows(mut data: Self.Data, first: Int, second: Int):
        """Leaves an untyped empty column unchanged.

        Args:
            data: The absent column allocation.
            first: The first row index.
            second: The second row index.
        """
        pass

    @staticmethod
    def _swap_rows_t[
        T: ComponentType
    ](mut data: Self.Data, first: Int, second: Int):
        """Exchanges two initialized values without copying or destroying them.

        Parameters:
            T: The component type stored by this column.

        Args:
            data: The active column allocation.
            first: The first row index.
            second: The second row index.
        """
        var ptr = data.value().unsafe_ptr().unsafe_bitcast[T]()
        var first_ptr = ptr.unsafe_offset(first)
        var second_ptr = ptr.unsafe_offset(second)
        var temporary = first_ptr.unsafe_take_pointee()
        first_ptr.unsafe_write(second_ptr.unsafe_take_pointee())
        second_ptr.unsafe_write(temporary^)

    @staticmethod
    def _empty_clear_values(mut data: Self.Data, length: Int):
        """Does nothing because an untyped empty column has no values."""
        with Zone(
            function_name=(
                "_ComponentColumn._empty_clear_values(mut data: Self.Data,"
                " length: Int)"
            )
        ):
            pass

    def __init__(out self):
        """
        Initializes an empty _ComponentColumn.
        """
        with Zone(function_name="_ComponentColumn.__init__()"):
            self._data = None
            self._destroy = Self._empty_destroy
            self._copy = Self._empty_copy
            self._resize = Self._empty_resize
            self._swap_remove = Self._empty_swap_remove
            self._clear_values = Self._empty_clear_values
            self._swap_rows = Self._empty_swap_rows

    @staticmethod
    def _destroy_t[
        T: ComponentType
    ](var byte_thin: ThinAllocation[Byte], length: Int, capacity: Int):
        """Destroys initialized values of type `T` and frees their allocation.

        Parameters:
            T: The component type stored by this column.

        Args:
            byte_thin: The type-erased allocation containing the values.
            length: The number of initialized values.
            capacity: The allocation capacity.
        """
        with Zone(
            function_name=(
                "_ComponentColumn._destroy_t[T: ComponentType](var byte_thin:"
                " ThinAllocation[Byte], length: Int, capacity: Int)"
            )
        ):
            var allocation = rebind_var[ThinAllocation[T]](
                byte_thin^
            ).unsafe_with_layout(Layout[T](length=capacity))
            unsafe_destroy_n(pointer=allocation.unsafe_ptr(), count=length)
            dealloc(allocation^)

    @staticmethod
    def _copy_t[
        T: ComponentType
    ](data: Self.Data, length: Int, capacity: Int) -> Self.Data:
        """Copies initialized values of type `T` into a new allocation.

        Parameters:
            T: The component type stored by this column.

        Args:
            data: The source allocation, if present.
            length: The number of values to copy.
            capacity: The capacity of the new allocation.

        Returns:
            A type-erased allocation containing the copied values, or `None`.
        """
        with Zone(
            function_name=(
                "_ComponentColumn._copy_t[T: ComponentType](data: Self.Data,"
                " length: Int, capacity: Int)"
            )
        ):
            if data:
                var copy_allocation = alloc(Layout[T](length=capacity))
                unsafe_uninit_copy_n[overlapping=False](
                    dest=copy_allocation.unsafe_ptr(),
                    src=data.value().unsafe_ptr().unsafe_bitcast[T](),
                    count=length,
                )
                return {
                    rebind_var[ThinAllocation[Byte]](
                        copy_allocation^.into_thin()
                    )
                }
            return None

    @staticmethod
    def _resize_t[
        T: ComponentType
    ](
        mut data: Self.Data,
        length: Int,
        old_capacity: Int,
        new_capacity: Int,
    ) -> Self.Data:
        """Moves values of type `T` into storage with a new capacity.

        Parameters:
            T: The component type stored by this column.

        Args:
            data: The existing allocation, if present.
            length: The number of initialized values.
            old_capacity: The capacity of the existing allocation.
            new_capacity: The capacity of the new allocation.

        Returns:
            A type-erased allocation with the moved values.
        """
        with Zone(
            function_name=(
                "_ComponentColumn._resize_t[T: ComponentType](mut data:"
                " Self.Data, length: Int, old_capacity: Int, new_capacity: Int)"
            )
        ):
            var new_allocation = alloc[T](Layout[T](length=new_capacity))
            if data:
                var old_data = data.take()
                unsafe_uninit_move_n[overlapping=False](
                    dest=new_allocation.unsafe_ptr(),
                    src=old_data.unsafe_ptr().unsafe_bitcast[T](),
                    count=length,
                )
                dealloc(
                    old_data
                    ^.unsafe_with_layout(
                        Layout[T](length=old_capacity).as_byte_layout()
                    )
                )
            return {
                rebind_var[ThinAllocation[Byte]](new_allocation^.into_thin())
            }

    @staticmethod
    def _swap_remove_t[
        T: ComponentType
    ](mut data: Self.Data, length: Int, remove_idx: Int):
        """Destroys one value of type `T` and fills its slot from the end.

        Parameters:
            T: The component type stored by this column.

        Args:
            data: The column allocation.
            length: The current number of values.
            remove_idx: The index of the value to remove.
        """
        with Zone(
            function_name=(
                "_ComponentColumn._swap_remove_t[T: ComponentType](mut data:"
                " Self.Data, length: Int, remove_idx: Int)"
            )
        ):
            var ptr = data.value().unsafe_ptr().unsafe_bitcast[T]()
            unsafe_destroy_n(ptr.unsafe_offset(remove_idx), count=1)
            if remove_idx != length - 1:
                unsafe_uninit_move_n[overlapping=False](
                    dest=ptr.unsafe_offset(remove_idx).as_unsafe_any_origin(),
                    src=ptr.unsafe_offset(length - 1),
                    count=1,
                )

    @staticmethod
    def _clear_values_t[T: ComponentType](mut data: Self.Data, length: Int):
        """Destroys all initialized values of type `T` without freeing the allocation.

        Parameters:
            T: The component type stored by this column.

        Args:
            data: The column allocation, if present.
            length: The number of initialized values.
        """
        with Zone(
            function_name=(
                "_ComponentColumn._clear_values_t[T: ComponentType](mut"
                " data: Self.Data, length: Int)"
            )
        ):
            if data:
                unsafe_destroy_n(
                    data.value().unsafe_ptr().unsafe_bitcast[T](),
                    count=length,
                )

    @staticmethod
    def create[
        T: ComponentType
    ](out column: Self, *, preallocate: Bool, capacity: Int):
        """Creates a column whose callbacks operate on component type `T`.

        Parameters:
            T: The component type stored by this column.

        Args:
            preallocate: Whether to allocate storage immediately.
            capacity: The initial allocation capacity.
        """
        with Zone(
            function_name=(
                "_ComponentColumn.create[T: ComponentType](out column: Self,"
                " preallocate: Bool, capacity: Int)"
            )
        ):
            column = Self()
            column._destroy = Self._destroy_t[T]
            column._copy = Self._copy_t[T]
            column._resize = Self._resize_t[T]
            column._swap_remove = Self._swap_remove_t[T]
            column._clear_values = Self._clear_values_t[T]
            column._swap_rows = Self._swap_rows_t[T]
            var empty: Self.Data = None
            if preallocate and capacity > 0:
                column._data^.deinit_assert_empty()
                column._data = Self._resize_t[T](empty, 0, 0, capacity)
            empty^.deinit_assert_empty()

    def __init__(out self, *, copy: Self):
        """Initializes an empty column with the source column's callbacks."""
        with Zone(function_name="_ComponentColumn.__init__(copy: Self)"):
            self._data = None
            self._destroy = copy._destroy
            self._copy = copy._copy
            self._resize = copy._resize
            self._swap_remove = copy._swap_remove
            self._clear_values = copy._clear_values
            self._swap_rows = copy._swap_rows

    def __deinit__(deinit self):
        """Asserts that the column allocation was explicitly destroyed."""
        with Zone(function_name="_ComponentColumn.__del__()"):
            self._data^.deinit_assert_empty()

    def copy_data_from(mut self, source: Self, length: Int, capacity: Int):
        """Copies initialized values from another column into this column.

        Args:
            source: The source column.
            length: The number of values to copy.
            capacity: The capacity of the copied allocation.
        """
        with Zone(
            function_name=(
                "_ComponentColumn.copy_data_from(source: Self, length: Int,"
                " capacity: Int)"
            )
        ):
            self._data^.deinit_assert_empty()
            self._data = self._copy(source._data, length, capacity)

    def resize(mut self, length: Int, old_capacity: Int, new_capacity: Int):
        """Resizes the column allocation while preserving initialized values.

        Args:
            length: The number of initialized values.
            old_capacity: The current allocation capacity.
            new_capacity: The requested allocation capacity.
        """
        with Zone(
            function_name=(
                "_ComponentColumn.resize(length: Int, old_capacity: Int,"
                " new_capacity: Int)"
            )
        ):
            var old_data = self._data^
            self._data = self._resize(
                old_data, length, old_capacity, new_capacity
            )
            old_data^.deinit_assert_empty()

    def swap_remove(mut self, length: Int, remove_idx: Int):
        """Removes a value by replacing it with the final value in the column.

        Args:
            length: The current number of values.
            remove_idx: The index of the value to remove.
        """
        with Zone(
            function_name=(
                "_ComponentColumn.swap_remove(length: Int, remove_idx: Int)"
            )
        ):
            self._swap_remove(self._data, length, remove_idx)

    def clear_values(mut self, length: Int):
        """Destroys all initialized values, retaining the allocation.

        Args:
            length: The number of initialized values to destroy.
        """
        with Zone(function_name="_ComponentColumn.clear_values(length: Int)"):
            self._clear_values(self._data, length)

    def destroy(mut self, length: Int, capacity: Int):
        """Destroys initialized values and releases the column allocation.

        Args:
            length: The number of initialized values.
            capacity: The allocation capacity.
        """
        with Zone(
            function_name="_ComponentColumn.destroy(length: Int, capacity: Int)"
        ):
            if self._data:
                self._destroy(self._data.take(), length, capacity)

    def get_ptr[
        T: ComponentType
    ](ref self) -> Pointer[T, UntrackedOrigin[mut=origin_of(self).mut]]:
        """Returns a typed pointer to the first value in the column.

        Parameters:
            T: The component type stored by this column.

        Returns:
            A pointer to the column's component values.
        """
        with Zone(function_name="_ComponentColumn.get_ptr[T: ComponentType]()"):
            return (
                self._data.value()
                .unsafe_ptr()
                .unsafe_bitcast[T]()
                .unsafe_origin_cast[UntrackedOrigin[mut=origin_of(self).mut]]()
            )


struct _ComponentTable[*ComponentTypes: ComponentType](
    Copyable, Deinitable, Movable, Sized
):
    """
    Internal struct to store component data for an archetype.

    Optional[ThinAllocation] to the component buffers are stored in a sparse Array indexed by component ID (position in the ComponentTypes TypeList).
    Only Optional[ThinAllocation] for active components (those contained in the archetype) have a value and are allocated; inactive components are stored as None and must not be dereferenced.

    Layout example for 3 component types where only components 0 and 2 are active:
    ```
    +========================+==================================+========================+
    |      Component 0       |      Component 1 (inactive)      |      Component 2       |
    +========================+==================================+========================+
    | alloc[Type0](capacity) | None (inactive)                  | alloc[Type2](capacity) |
    +------------------------+----------------------------------+------------------------+
    ```

    Parameters:
        ComponentTypes: The component types of the world.
    """

    comptime component_manager = ComponentManager[*Self.ComponentTypes]
    """The component manager for the component types. Provides utilities for mapping component types to IDs and validating component types.
    """

    comptime _Columns = Array[_ComponentColumn, length=len(Self.ComponentTypes)]
    """Homogeneous storage for type-erased component columns."""

    var _capacity: Int
    """The capacity of the component storage, i.e. how many entities can be stored without reallocating."""
    var _length: Int
    """The current length of the component storage, i.e. how many entities are currently stored."""
    var _columns: Self._Columns
    """The component data, with lifecycle operations erased per column."""

    var _active_component_mask: BitMask
    """Ids of the active components in the archetype."""

    var _incarnation: UInt64
    """Identity of this store object assigned by its host storage; 0 is unknown.

    Device copy records (decision 0021) only match stamped stores, so a
    reclaimed index reused by a new store never matches an old record.
    """
    var _clock: UInt64
    """Last store-local revision issued."""
    var _row_revision: UInt64
    """Revision of the last change to row positions or all columns."""
    var _column_revisions: Array[UInt64, len(Self.ComponentTypes)]
    """Revision of the last possible write to each column."""

    def __init__(
        out self,
        active_component_mask: BitMask,
        *,
        length: Int = 0,
        capacity: Int = DEFAULT_CAPACITY,
    ):
        """Initializes component storage for a specific archetype mask.

        Args:
            active_component_mask: The mask describing which component buffers are active.
            length: The initial number of populated entity rows.
            capacity: The initial storage capacity.
        """
        with Zone(
            function_name=(
                "_ComponentTable.__init__(active_component_mask: BitMask,"
                " length: Int, capacity: Int)"
            )
        ):
            self._columns = Self._Columns(fill=_ComponentColumn())
            self._capacity = capacity
            self._length = length
            self._active_component_mask = active_component_mask
            self._incarnation = 0
            self._clock = 0
            self._row_revision = 0
            self._column_revisions = {fill = 0}

            comptime for id in range(len(Self.ComponentTypes)):
                comptime T = Self.ComponentTypes[id]
                self._columns[id] = _ComponentColumn.create[T](
                    preallocate=active_component_mask.get(id),
                    capacity=capacity,
                )

    def __init__(out self, *, copy: Self):
        """Deep-copies the component storage to a new instance, including allocating new buffers and copying component data.

        Returns:
            A deep copy of the component storage with its own allocations.
        """
        with Zone(function_name="_ComponentTable.__init__(copy: Self)"):
            self._columns = Self._Columns(fill=_ComponentColumn())
            self._capacity = copy._capacity
            self._length = copy._length
            self._active_component_mask = copy._active_component_mask
            self._incarnation = copy._incarnation
            self._clock = copy._clock
            self._row_revision = copy._row_revision
            self._column_revisions = copy._column_revisions.copy()

            comptime for id in range(len(Self.ComponentTypes)):
                comptime T = Self.ComponentTypes[id]
                self._columns[id] = _ComponentColumn.create[T](
                    preallocate=False, capacity=self._capacity
                )
                self._columns[id].copy_data_from(
                    copy._columns[id],
                    self._length,
                    self._capacity,
                )

    @always_inline
    def _touch_rows(mut self):
        """Advances every column's revision after a row or layout change."""
        self._clock += 1
        self._row_revision = self._clock

    @always_inline
    def _touch_column(mut self, id: Int):
        """Advances one column's revision after a possible write.

        Args:
            id: Component ID of the column.
        """
        self._clock += 1
        self._column_revisions[id] = self._clock

    @always_inline
    def _column_revision(self, id: Int) -> UInt64:
        """Returns the revision of one column.

        Args:
            id: Component ID of the column.

        Returns:
            The later of the last row change and the last column write.
        """
        return max(self._row_revision, self._column_revisions[id])

    @always_inline
    def __len__(self) -> Int:
        """
        Gets the current length (number of stored entities) of the component storage.

        Returns:
            The current length of the component storage.
        """
        with Zone(function_name="_ComponentTable.__len__()"):
            return self._length

    @always_inline
    def __deinit__(deinit self):
        """Destroys and frees all active component buffers."""

        with Zone(function_name="_ComponentTable.__del__()"):
            var capacity = self._capacity
            var length = self._length

            def destroy_column(var column: _ComponentColumn) {imm}:
                column.destroy(length, capacity)

            self._columns^.deinit_with(destroy_column)

    @always_inline
    def get_component_count(self) -> Int:
        """Returns the number of active components in the storage.

        Returns:
            The number of active component types.
        """
        with Zone(function_name="_ComponentTable.get_component_count()"):
            return self._active_component_mask.total_bits_set()

    @always_inline
    def add_entity(mut self) -> Int:
        """Adds an entity to the storage (increments length, checks capacity).

        Returns:
            The index of the newly added entity.
        """
        self._touch_rows()
        with Zone(function_name="_ComponentTable.add_entity()"):
            if self._length == self._capacity:
                self.reserve(max(self._capacity * 2, 8))
            var idx = self._length
            self._length += 1
            return idx

    @always_inline
    def clear(mut self):
        """Removes all entities from the storage (resets length to 0).

        Destroys all currently initialized values of active components.
        Does not free any memory: the allocation is retained for reuse.
        """
        self._touch_rows()
        with Zone(function_name="_ComponentTable.clear()"):
            comptime for id in range(len(Self.ComponentTypes)):
                if self._active_component_mask.get(id):
                    self._columns[id].clear_values(self._length)

            self._length = 0

    @always_inline
    def reserve(mut self, new_capacity: Int):
        """Extends the capacity of the storage to at least the specified number of entities.

        Uses a power-of-2 allocation strategy. The actual allocated capacity will be the next
        power of 2 greater than or equal to the requested capacity.

        Does nothing if the requested capacity is not larger than the current capacity.

        Args:
            new_capacity: The minimum required capacity. The actual allocated capacity
                         will be `next_power_of_two(new_capacity)` to maintain power-of-2 growth.
        """
        with Zone(function_name="_ComponentTable.reserve(new_capacity: Int)"):
            debug_assert(
                0 < new_capacity, "New capacity must be greater than zero."
            )

            if new_capacity <= self._capacity:
                return

            var new_pow2_capacity = next_power_of_two(new_capacity)
            var old_capacity = self._capacity

            if old_capacity > 0 or self._length == 0:
                # Only resize columns for active components. `_resize_t`
                # unconditionally allocates a buffer for a `None` input (it
                # is also used to perform a column's very first allocation),
                # so calling it on an inactive column would wrongly turn its
                # `_data` from `None` into `Some(uninitialized allocation)`,
                # making the column look initialized to code that branches
                # on `column._data`.
                comptime for id in range(len(Self.ComponentTypes)):
                    if self._active_component_mask.get(id):
                        self._columns[id].resize(
                            self._length, old_capacity, new_pow2_capacity
                        )

            self._capacity = new_pow2_capacity

    @always_inline
    def reserve(mut self, *, add: Int):
        """
        Reserves additional capacity for at least `add` amount of entities.

        Args:
            add: The minimum number of additional entities to reserve capacity for.
        """

        with Zone(function_name="_ComponentTable.reserve(add: Int)"):
            debug_assert(
                0 <= add, "Amount of additional entities must be non-negative"
            )

            self.reserve(self._length + add)

    @always_inline
    def swap_remove_entity(mut self, remove_idx: Int) -> Bool:
        """Performs a swap-remove operation for entity at idx, moving last entity to idx.

        Swaps component data for all active components between idx and new_size (last entity).

        Args:
            remove_idx: The index of the entity to remove.

        Returns:
            Whether a swap was performed (i.e. idx was not the last entity).
        """
        self._touch_rows()
        with Zone(
            function_name="_ComponentTable.swap_remove_entity(remove_idx: Int)"
        ):
            check_bounds(remove_idx, length=self._length)

            self._length -= 1

            var need_swap = remove_idx != self._length

            for ref column in self._columns:
                if column._data:
                    column.swap_remove(self._length + 1, remove_idx)
            return need_swap

    @always_inline
    def unsafe_swap_remove_entity_after_moving_shared_components(
        mut self, remove_idx: Int, destination_mask: BitMask
    ) -> Bool:
        """Removes a row after its shared components were moved elsewhere.

        Shared component values at `remove_idx` are already uninitialized and
        therefore must not be destroyed. Components absent from the destination
        are still initialized and are removed normally.

        Args:
            remove_idx: The index of the row whose shared values were moved.
            destination_mask: The component mask of the move destination.

        Returns:
            Whether the final row was moved into `remove_idx`.

        Constraints:
            Every component active in both this table and `destination_mask`
            must already have been moved out of `remove_idx`.
        """
        self._touch_rows()
        with Zone(
            function_name=(
                "_ComponentTable.unsafe_swap_remove_entity_after_moving_shared_components(remove_idx:"
                " Int, destination_mask: BitMask)"
            )
        ):
            check_bounds(remove_idx, length=self._length)

            self._length -= 1
            var need_swap = remove_idx != self._length

            comptime for id in range(len(Self.ComponentTypes)):
                if not self._active_component_mask.get(id):
                    continue

                if destination_mask.get(id):
                    if need_swap:
                        comptime T = Self.ComponentTypes[id]
                        var ptr = self._columns[id].get_ptr[T]()
                        unsafe_uninit_move_n[overlapping=False](
                            dest=ptr.unsafe_offset(
                                remove_idx
                            ).as_unsafe_any_origin(),
                            src=ptr.unsafe_offset(self._length),
                            count=1,
                        )
                else:
                    self._columns[id].swap_remove(self._length + 1, remove_idx)

            return need_swap

    @always_inline
    def get_component_ptr[
        T: ComponentType,
    ](ref self) raises LarecsError -> Pointer[
        T, UntrackedOrigin[mut=origin_of(self).mut]
    ]:
        """Returns the base pointer for the given component type.

        Parameters:
            T: The type of the component.

        Returns:
            The pointer to the component.

        Raises:
            LarecsError: If the component is not contained in the storage.
        """
        with Zone(
            function_name=(
                "_ComponentTable.get_component_ptr[T: ComponentType]()"
            )
        ):
            Self.component_manager.assert_valid_components[T]()
            comptime id = Self.component_manager.get_id[T]()

            self.assert_has_components[T]()

            return self._columns[id].get_ptr[T]()

    @always_inline
    def get_component_span[
        T: ComponentType,
    ](ref self) raises LarecsError -> Span[
        T, UntrackedOrigin[mut=origin_of(self).mut]
    ]:
        """Returns a span over all instances in `_ComponentTable` for the given component type.

        Parameters:
            T: The type of the component.

        Returns:
            The span over the component, empty when the store has no rows.
            Empty stores do not require a column allocation.

        Raises:
            LarecsError: If the component is not contained in the storage.
        """
        with Zone(
            function_name=(
                "_ComponentTable.get_component_span[T: ComponentType]()"
            )
        ):
            Self.component_manager.assert_valid_components[T]()
            comptime id = Self.component_manager.get_id[T]()

            self.assert_has_components[T]()

            if self._length == 0:
                return Span[T, UntrackedOrigin[mut=origin_of(self).mut]]()

            return Span(
                unsafe_ptr=self._columns[id].get_ptr[T](), length=len(self)
            )

    @always_inline
    def has_components[*Ts: ComponentType](self) -> Bool:
        """Returns whether the storage contains all the given component types.
        """
        with Zone(
            function_name="_ComponentTable.has_components[*Ts: ComponentType]()"
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            comptime comp_mask = BitMask(
                Self.component_manager.get_id_arr[*Ts]()
            )
            return self._active_component_mask.contains(comp_mask)

    @always_inline
    def assert_has_components[*Ts: ComponentType](self) raises LarecsError:
        """Raises if the storage does not contain all the given component types.

        Parameters:
            Ts: The types of the components to check.

        Raises:
            LarecsError: If at least one of the components is not contained in the storage.
        """
        with Zone(
            function_name=(
                "_ComponentTable.assert_has_components[*Ts: ComponentType]()"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()

        if not self.has_components[*Ts]():
            raise LarecsError(
                ComponentError.missing_components_on_assert.with_components(
                    BitMask(Self.component_manager.get_id_arr[*Ts]())
                )
            )

    @always_inline
    def set_components[
        *Ts: ComponentType
    ](mut self, entity_idx: Int, var *components: *Ts) raises LarecsError:
        """Sets the component with the given Type T at the given index.

        Parameters:
            Ts: The types of the components to set. Constraints: Must be contained in the component manager and must be unique.

        Args:
            entity_idx: The index of the entity.
            components: The new values of the components.

        Raises:
            LarecsError: If at least one of the components is not present.
        """
        comptime for i in range(len(Ts)):
            self._touch_column(Self.component_manager.get_id[Ts[i]]())
        with Zone(
            function_name=(
                "_ComponentTable.set_components[*Ts:"
                " ComponentType](entity_idx: Int, var *components: *Ts)"
            )
        ):
            Self.component_manager.assert_unique_components[*Ts]()
            check_bounds(entity_idx, length=self._length)

            Self.component_manager.assert_valid_components[*Ts]()
            self.assert_has_components[*Ts]()

            @always_inline
            def set_component[
                comp_id: Int
            ](var component: Ts[comp_id]) {mut self, imm entity_idx}:
                comptime T = Ts[comp_id]
                var base_comp_ptr: Pointer[
                    T, UntrackedOrigin[mut=origin_of(self).mut]
                ]
                try:
                    base_comp_ptr = self.get_component_ptr[T]()
                except:
                    return assert_unreachable(
                        "Not reachable as component presence was asserted"
                        " before."
                    )
                base_comp_ptr[unsafe_offset=entity_idx] = component^

            (components^).consume_elements(set_component)

    @always_inline
    def init_components[
        *Ts: ComponentType
    ](mut self, entity_idx: Int, var *components: *Ts) raises LarecsError:
        """Initializes component values in an uninitialized entity row.

        Parameters:
            Ts: The component types to initialize.

        Args:
            entity_idx: The uninitialized entity row index.
            components: The component values to move into the row.

        Raises:
            LarecsError: If at least one component is not present.
        """
        self._touch_rows()
        with Zone(
            function_name=(
                "_ComponentTable.init_components[*Ts:"
                " ComponentType](entity_idx: Int, var *components: *Ts)"
            )
        ):
            Self.component_manager.assert_unique_components[*Ts]()
            check_bounds(entity_idx, length=self._length)

            Self.component_manager.assert_valid_components[*Ts]()
            self.assert_has_components[*Ts]()

            @always_inline
            def init_component[
                comp_id: Int
            ](var component: Ts[comp_id]) {mut self, imm entity_idx}:
                comptime T = Ts[comp_id]
                var base_comp_ptr: Pointer[
                    T, UntrackedOrigin[mut=origin_of(self).mut]
                ]
                try:
                    base_comp_ptr = self.get_component_ptr[T]()
                except:
                    return assert_unreachable(
                        "Not reachable as component presence was asserted"
                        " before."
                    )
                base_comp_ptr.unsafe_offset(entity_idx).unsafe_write(component^)

            (components^).consume_elements(init_component)

    @always_inline
    def unsafe_move_shared_components_from[
        source_origin: MutOrigin,
    ](
        mut self,
        to_idx: Int,
        source: Pointer[Self, source_origin],
        count: Int,
        from_idx: Int = 0,
        excluded_components: BitMask = BitMask(),
    ):
        """Move-initializes shared component columns from another table.

        Parameters:
            source_origin: The mutable origin of the source table.

        Args:
            to_idx: The first uninitialized destination row.
            source: The distinct source table.
            count: The number of rows to move.
            from_idx: The first initialized source row.
            excluded_components: Components to leave initialized in the source.

        Constraints:
            Source and destination must be distinct. Destination rows must be
            uninitialized, and callers must subsequently remove the moved-out
            source rows without destroying moved component values. Excluded
            components remain initialized and must be destroyed by the caller.
        """
        self._touch_rows()
        with Zone(
            function_name=(
                "_ComponentTable.unsafe_move_shared_components_from(to_idx:"
                " Int, source: Pointer, count: Int, from_idx: Int)"
            )
        ):
            debug_assert(0 <= count, "Count must be non-negative.")
            _assert_range_in_bounds(to_idx, count, self._length)
            _assert_range_in_bounds(from_idx, count, source[]._length)

            if count == 0:
                return

            var retained = _retained_component_mask(
                source[]._active_component_mask,
                self._active_component_mask,
                excluded_components,
            )
            comptime for id in range(len(Self.ComponentTypes)):
                comptime T = Self.ComponentTypes[id]
                if retained.get(id):
                    try:
                        unsafe_uninit_move_n[overlapping=False](
                            dest=self.get_component_ptr[T]()
                            .unsafe_offset(to_idx)
                            .unsafe_origin_cast[MutUnsafeAnyOrigin](),
                            src=source[]
                            .get_component_ptr[T]()
                            .unsafe_offset(from_idx)
                            .unsafe_origin_cast[MutUnsafeAnyOrigin](),
                            count=count,
                        )
                    except:
                        assert_unreachable(
                            "Not reachable as component presence was checked"
                            " before."
                        )

    @always_inline
    def copy_component_from[
        T: ComponentType
    ](
        mut self,
        to_idx: Int,
        storage: _ComponentTable,
        count: Int,
        from_idx: Int = 0,
    ) raises LarecsError:
        """Sets the component with the given Type T for multiple consecutive entities starting with the given index.

        Parameters:
            T: The type of the component. Constraints: Must be contained in the component manager.

        Args:
            to_idx: The index of the first entity to set.
            storage: The storage to copy components from. Must not be the same as self!
            count: The number of elements to set.
            from_idx: The index of the first entity in the storage to copy from.

        Raises:
            LarecsError: If the component is not present in the storage.
        """
        self._touch_rows()
        with Zone(
            function_name=(
                "_ComponentTable.copy_component_from[T:"
                " ComponentType](to_idx: Int, storage: _ComponentTable,"
                " count: Int, from_idx: Int)"
            )
        ):
            _assert_range_in_bounds(to_idx, count, self._length)
            _assert_range_in_bounds(from_idx, count, storage._length)

            if count == 0:
                return

            unsafe_destroy_n(
                self.get_component_ptr[T]().unsafe_offset(to_idx), count=count
            )

            unsafe_uninit_copy_n[overlapping=False](
                dest=self.get_component_ptr[T]().unsafe_offset(to_idx),
                src=storage.get_component_ptr[T]().unsafe_offset(from_idx),
                count=count,
            )

    @always_inline
    def unsafe_copy_shared_components_from[
        source_origin: Origin,
    ](
        mut self,
        to_idx: Int,
        source: Pointer[Self, source_origin],
        count: Int,
        from_idx: Int = 0,
    ):
        """Copies shared component columns from an unsafe source storage.

        This helper intentionally erases the source origin so callers can copy
        between two distinct archetypes that originate from the same parent
        list. Only components that are active in both storages are copied.

        Args:
            to_idx: The index of the first destination row.
            source: An unsafe pointer to the source storage. Must not point to self!
            count: The number of rows to copy.
            from_idx: The index of the first source row.

        Constraints:
            The source and destination storages must be distinct and their
            shared component columns must have identical layouts.
        """
        self._touch_rows()
        with Zone(
            function_name=(
                "_ComponentTable.unsafe_copy_shared_components_from(to_idx:"
                " Int, source: Pointer, count: Int, from_idx: Int)"
            )
        ):
            debug_assert(0 <= count, "Count must be non-negative.")
            _assert_range_in_bounds(to_idx, count, self._length)
            _assert_range_in_bounds(from_idx, count, source[]._length)

            if count == 0:
                return

        comptime for id in range(len(Self.ComponentTypes)):
            comptime T = Self.ComponentTypes[id]
            if self.has_components[T]() and source[].has_components[T]():
                try:
                    unsafe_destroy_n(
                        self.get_component_ptr[T]().unsafe_offset(to_idx),
                        count=count,
                    )
                    unsafe_uninit_copy_n[overlapping=False](
                        dest=self.get_component_ptr[T]().unsafe_offset(to_idx),
                        src=source[]
                        .get_component_ptr[T]()
                        .unsafe_offset(from_idx),
                        count=count,
                    )
                except:
                    assert_unreachable(
                        "Not reachable as component presence was checked"
                        " before."
                    )


struct Archetype[
    *ComponentTypes: ComponentType,
](Boolable, Copyable, Movable, Sized):
    """
    Archetype represents an ECS archetype.

    Parameters:
        ComponentTypes: The component types of the archetype.
    """

    comptime Index = UInt32
    """The type of the index of entities."""

    comptime max_size = BitMask.total_bits
    """The maximal number of components in the archetype."""

    comptime RowAccessor = ArchetypeRowAccessor[
        _,
        *Self.ComponentTypes,
    ]
    """The type of the entity accessors generated by the archetype.

    Created without a filter; see `get_row_accessor` for a filtered
    accessor.
    """

    var _storage: _ComponentTable[*Self.ComponentTypes]
    """The component storage of the archetype."""

    var _entities: List[Entity]
    """The entities stored in this archetype."""

    var _partition_key: Optional[UInt64]
    """Cluster identity for a physical block; None denotes staging storage."""

    var _node_index: Int
    """Index of this archetype's node in the archetype graph."""

    var _mask: BitMask
    """Component mask represented by this archetype."""

    @always_inline
    def __init__(
        out self,
    ):
        """Initializes the zero archetype without any component.

        Returns:
            The zero archetype.
        """
        with Zone(function_name="Archetype.__init__()"):
            self = Self.__init__(0, BitMask(), 0)

    @always_inline
    def __init__(
        out self,
        node_index: Int,
        mask: BitMask,
        capacity: Int = DEFAULT_CAPACITY,
    ):
        """Initializes the archetype based on a given mask.

        Args:
            node_index: The index of the archetype's node in the archetype graph.
            mask: The mask of the archetype's node in the archetype graph.
            capacity: The initial capacity of the archetype.

        Returns:
            The archetype based on the given mask.
        """
        with Zone(
            function_name=(
                "Archetype.__init__(node_index: Int, mask: BitMask, capacity:"
                " Int)"
            )
        ):
            debug_assert(
                0 <= capacity, "Capacity must be greater or equal to zero."
            )
            # `node_index` identifies this archetype's node in the (unbounded)
            # archetype graph, so it grows with the number of distinct
            # archetypes -- it is not bounded by `Self.max_size` (the maximum
            # number of *components*, i.e. `BitMask.total_bits`). Bounding it
            # by `max_size` would wrongly reject the 257th distinct archetype.
            debug_assert(0 <= node_index, "node_index must be non-negative.")

            self._mask = mask

            self._storage = _ComponentTable[*Self.ComponentTypes](
                mask, capacity=capacity
            )

            self._entities = List[Entity](capacity=capacity)
            self._node_index = node_index
            self._partition_key = None

    @always_inline
    def __init__(out self, *, copy: Self):
        """Copies the data from an existing archetype to a new one.

        Args:
            copy: The archetype to copy from.
        """
        with Zone(function_name="Archetype.__init__(copy: Self)"):
            # Copy the attributes that can be trivially
            # copied via a simple assignment
            self._entities = copy._entities.copy()
            self._node_index = copy._node_index
            self._partition_key = copy._partition_key
            self._mask = copy._mask

            # Copy the data
            self._storage = copy._storage.copy()

    @always_inline
    def __len__(self) -> Int:
        """Returns the number of entities in the archetype.

        Returns:
            The number of entities in the archetype.
        """
        with Zone(function_name="Archetype.__len__()"):
            return len(self._storage)

    @always_inline
    def __bool__(self) -> Bool:
        """Returns whether the archetype contains entities.

        Returns:
            Whether the archetype contains entities.
        """
        with Zone(function_name="Archetype.__bool__()"):
            return Bool(self._entities)

    @always_inline
    def get_node_index(self) -> Int:
        """Returns the index of the archetype's node in the archetype graph.

        Returns:
            The index of the archetype's node in the archetype graph.
        """
        with Zone(function_name="Archetype.get_node_index()"):
            return self._node_index

    @always_inline
    def get_mask(self) -> ref[self._mask] BitMask:
        """Returns the mask of the archetype's node in the archetype graph.

        Returns:
            The mask of the archetype's node in the archetype graph.
        """
        with Zone(function_name="Archetype.get_mask()"):
            return self._mask

    @always_inline
    def reserve(mut self):
        """Extends the capacity of the archetype by factor 2 using power-of-2 allocation strategy.

        Doubles the current capacity (minimum 8) to provide exponential growth that minimizes
        the frequency of memory reallocations while maintaining reasonable memory usage.
        This follows standard container growth patterns optimized for amortized performance.
        """
        with Zone(function_name="Archetype.reserve()"):
            self.reserve(max(self._storage._capacity * 2, 8))

    @always_inline
    def reserve(mut self, new_capacity: Int):
        """Extends the capacity of the archetype to at least the specified number of entities.

        Uses a power-of-2 allocation strategy to ensure optimal memory alignment and reduce
        fragmentation. The actual allocated capacity will be the next power of 2 greater than
        or equal to the requested capacity.

        Does nothing if the requested capacity is not larger than the current capacity,
        avoiding unnecessary work and maintaining existing memory layout.

        Args:
            new_capacity: The minimum required capacity. The actual allocated capacity
                         will be `next_power_of_two(new_capacity)` to maintain power-of-2 growth.

        Example:

        ```mojo
        # Requesting 100 entities will allocate capacity for 128 (next power of 2)
        archetype.reserve(100)  # Actually reserves 128

        # Requesting 64 entities allocates exactly 64 (already power of 2)
        archetype.reserve(64)   # Actually reserves 64
        ```
        """
        with Zone(function_name="Archetype.reserve(new_capacity: Int)"):
            self._storage.reserve(new_capacity)
            self._entities.reserve(self._storage._capacity)

    @always_inline
    def get_entity(
        self, idx: Int
    ) -> ref[origin_of(self._entities[idx])] Entity:
        """Returns the entity at the given index.

        Args:
            idx: The index of the entity.

        Returns:
            A reference to the entity at the given index.
        """
        with Zone(function_name="Archetype.get_entity(idx: Int)"):
            check_bounds(idx, length=self._storage._length)

            return self._entities[idx]

    @__unsafe_nested_origins_read_only
    @always_inline
    def get_row_accessor[
        filter: Filter = Filter()
    ](
        ref self,
        idx: Int,
        out accessor: ArchetypeRowAccessor[
            origin_of(self), *Self.ComponentTypes, filter=filter
        ],
    ):
        """Returns an accessor for the entity at the given index.

        Parameters:
            filter: The compile-time [..filter.Filter] the accessor is
                created with, if any. See `ArchetypeRowAccessor`'s
                `filter` parameter.

        Args:
            idx: The index of the entity.

        Returns:
            An accessor for the entity at the given index.
        """
        with Zone(
            function_name=(
                "Archetype.get_row_accessor[filter: Filter](idx: Int, out"
                " accessor: ArchetypeRowAccessor)"
            )
        ):
            check_bounds(idx, length=self._storage._length)

            accessor = ArchetypeRowAccessor[
                origin_of(self), *Self.ComponentTypes, filter=filter
            ](
                self,
                idx,
            )

    @always_inline
    def get_component[
        T: ComponentType
    ](ref self, entity_idx: Int) raises LarecsError -> ref[origin_of(self)] T:
        """Returns the component with the given Type T at the given index.

        Parameters:
            T: The type of the component. Constraints: Must be contained in the component manager.

        Args:
            entity_idx: The index of the entity.

        Raises:
            LarecsError: If the component is not present.

        Returns:
            A reference to the component. Mutable access advances its device
            revision; immutable access preserves cached copies.
        """
        with Zone(
            function_name=(
                "Archetype.get_component[T: ComponentType](entity_idx: Int)"
            )
        ):
            check_bounds(entity_idx, length=self._storage._length)

            comptime if origin_of(self).mut:
                # Ref-polymorphic methods require an explicit mutable pointer
                # after the compile-time origin check.
                ref storage = Pointer(to=self._storage).unsafe_mut_cast[
                    True
                ]()[]
                storage._touch_column(storage.component_manager.get_id[T]())
            return self._storage.get_component_ptr[T]()[
                unsafe_offset=entity_idx
            ]

    @always_inline
    def set_components[
        *Ts: ComponentType
    ](mut self, entity_idx: Int, var *components: *Ts) raises LarecsError:
        """Sets the component with the given Type T at the given index.

        Parameters:
            Ts: The types of the components to set. Constraints: Must be contained in the component manager and must be unique.

        Args:
            entity_idx: The index of the entity.
            components: The new values of the components.

        Raises:
            LarecsError: If at least one of the components is not present.
        """
        with Zone(
            function_name=(
                "Archetype.set_components[*Ts: ComponentType](entity_idx: Int,"
                " var *components: *Ts)"
            )
        ):
            self._storage.set_components[*Ts](entity_idx, *components^)

    @always_inline
    def init_components[
        *Ts: ComponentType
    ](mut self, entity_idx: Int, var *components: *Ts) raises LarecsError:
        """Initializes components in an uninitialized entity row.

        Parameters:
            Ts: The component types to initialize.

        Args:
            entity_idx: The uninitialized entity row index.
            components: The component values to move into the row.

        Raises:
            LarecsError: If at least one component is not present.
        """
        with Zone(
            function_name=(
                "Archetype.init_components[*Ts: ComponentType](entity_idx: Int,"
                " var *components: *Ts)"
            )
        ):
            self._storage.init_components[*Ts](entity_idx, *components^)

    @always_inline
    def set_component_range[
        T: ComponentType
    ](mut self, start_entity_idx: Int, count: Int, value: T) raises LarecsError:
        """Overwrites the component with the given Type T for multiple consecutive, already-initialized entities starting with the given index.

        Caution: This destroys the existing value at each target row before
        writing the new one, so every row in `[start_entity_idx, start_entity_idx
        + count)` must already hold a valid, initialized `T` value. Use
        [.Archetype.init_component_range] instead for rows that were just
        appended or migrated and have not been initialized for `T` yet.

        Parameters:
            T: The type of the component. Constraints: Must be contained in the component manager.

        Args:
            start_entity_idx: The index of the first entity to set.
            count: The number of elements to set.
            value: The value to fill the component with.

        Raises:
            LarecsError: If the component is not present.
        """
        self._storage._touch_column(self._storage.component_manager.get_id[T]())
        with Zone(
            function_name=(
                "Archetype.set_component_range[T:"
                " ComponentType](start_entity_idx: Int, count: Int, value: T)"
            )
        ):
            _assert_range_in_bounds(
                start_entity_idx, count, self._storage._length
            )

            if count == 0:
                return

            var comp_ptr = self._storage.get_component_ptr[T]()
            Span(
                unsafe_ptr=comp_ptr.unsafe_offset(start_entity_idx),
                length=count,
            ).fill(value)

    @always_inline
    def init_component_range[
        T: ComponentType
    ](mut self, start_entity_idx: Int, count: Int, value: T) raises LarecsError:
        """Initializes the component with the given Type T for multiple consecutive, uninitialized entities starting with the given index.

        Unlike [.Archetype.set_component_range], this does not destroy any
        prior value at the target rows: it places a fresh copy of `value`
        directly into each row. Use this for rows that were just appended
        (e.g. via [.Archetype.extend]) or migrated (e.g. via
        [.Archetype.unsafe_move_all_from_archetype]) and therefore hold
        uninitialized memory for `T`.

        Parameters:
            T: The type of the component. Constraints: Must be contained in the component manager.

        Args:
            start_entity_idx: The index of the first uninitialized entity row.
            count: The number of elements to initialize.
            value: The value to fill the component with.

        Raises:
            LarecsError: If the component is not present.
        """
        self._storage._touch_rows()
        with Zone(
            function_name=(
                "Archetype.init_component_range[T:"
                " ComponentType](start_entity_idx: Int, count: Int, value: T)"
            )
        ):
            _assert_range_in_bounds(
                start_entity_idx, count, self._storage._length
            )

            if count == 0:
                return

            var comp_ptr = self._storage.get_component_ptr[T]()
            for i in range(count):
                comp_ptr.unsafe_offset(start_entity_idx + i).unsafe_write(
                    value.copy()
                )

    @always_inline
    def copy_component_from[
        T: ComponentType
    ](
        mut self,
        to_idx: Int,
        archetype: Archetype,
        count: Int,
        from_idx: Int = 0,
    ) raises LarecsError:
        """Sets the component with the given Type T for multiple consecutive entities starting with the given index.

        Parameters:
            T: The type of the component. Constraints: Must be contained in the component manager.

        Args:
            to_idx: The index of the first entity to set.
            archetype: The archetype to copy components from.
            count: The number of elements to set.
            from_idx: The index of the first entity in the archetype to copy from.

        Raises:
            LarecsError: If the component is not present.
        """
        self._storage._touch_rows()

        with Zone(
            function_name=(
                "Archetype.copy_component_from[T: ComponentType](to_idx: Int,"
                " archetype: Archetype, count: Int, from_idx: Int)"
            )
        ):
            self._storage.copy_component_from[T](
                to_idx, archetype._storage, count, from_idx
            )

    @always_inline
    def get_entities(self) -> ref[self._entities] List[Entity]:
        """Returns the entities in the archetype.

        Returns:
            A reference to the entities in the archetype.
        """
        with Zone(function_name="Archetype.get_entities()"):
            return self._entities

    @always_inline
    def has_components[*Ts: ComponentType](self) -> Bool:
        """Returns whether the archetype contains the given component id.

        Parameters:
            Ts: The types of the component. Constraints: Must be contained in the component manager of the storage.

        Returns:
            Whether the archetype contains the component.
        """
        with Zone(
            function_name="Archetype.has_components[*Ts: ComponentType]()"
        ):
            return self._storage.has_components[*Ts]()

    @always_inline
    def assert_has_components[*Ts: ComponentType](self) raises LarecsError:
        """Raises if the archetype does not contain the given component id.

        Parameters:
            Ts: The types of the component. Constraints: Must be contained in the component manager of the storage.

        Raises:
            LarecsError: If the archetype does not contain the component.
        """
        with Zone(
            function_name=(
                "Archetype.assert_has_components[*Ts: ComponentType]()"
            )
        ):
            self._storage.assert_has_components[*Ts]()

    def _reorder_rows(mut self, source_rows: List[Int]) raises LarecsError:
        """Applies a destination-to-source permutation to IDs and active columns.

        The owner must enforce structural locks and repair entity locations.
        Validation and swap-plan allocation finish before any values move.
        Typed swaps allocate no storage and cannot raise recoverable errors.
        An identity permutation performs no component movement.

        Args:
            source_rows: Old row index for each new row, a bijection over rows.

        Raises:
            LarecsError: If the length, bounds, or uniqueness are invalid;
                the archetype is unchanged in that case.
        """
        self._storage._touch_rows()
        var length = len(self)
        if len(source_rows) != length:
            raise Error("Row permutation length must match archetype length")
        var positions = List[Int](capacity=length)
        var current = List[Int](capacity=length)
        var plan = List[Int](capacity=length)
        for row in range(length):
            positions.append(-1)
            current.append(row)
        for row in range(length):
            var source = source_rows[row]
            if source < 0 or source >= length:
                raise Error("Row permutation index is out of bounds")
            if positions[source] != -1:
                raise Error("Row permutation contains duplicate indices")
            positions[source] = row
        for row in range(length):
            positions[row] = row
        for row in range(length):
            var other = positions[source_rows[row]]
            plan.append(other)
            var displaced = current[row]
            current[row], current[other] = current[other], current[row]
            positions[displaced] = other
            positions[source_rows[row]] = row
        for row in range(length):
            var other = plan[row]
            if row == other:
                continue
            for column_id in range(len(Self.ComponentTypes)):
                if self._mask.get(column_id):
                    ref column = self._storage._columns[column_id]
                    column._swap_rows(column._data, row, other)
            self._entities[row], self._entities[other] = (
                self._entities[other],
                self._entities[row],
            )

    @always_inline
    def remove(mut self, idx: Int) -> Bool:
        """Removes an entity and its components from the archetype.

        Performs a swap-remove and reports whether a swap was necessary
        (i.e. not the last entity that was removed).

        Args:
            idx: The index of the entity to remove.

        Returns:
            Whether a swap was necessary.
        """
        self._storage._touch_rows()
        with Zone(function_name="Archetype.remove(idx: Int)"):
            var swapped = self._storage.swap_remove_entity(idx)

            if swapped:
                ref entity = self._entities.pop()
                self._entities[idx] = entity
            else:
                _ = self._entities.pop()

            return swapped

    @always_inline
    def unsafe_remove_after_moving_shared_components(
        mut self, idx: Int, destination_mask: BitMask
    ) -> Bool:
        """Removes an entity after moving its retained components.

        Args:
            idx: The entity row whose shared components were moved out.
            destination_mask: The component mask of the move destination.

        Returns:
            Whether the final entity row was moved into `idx`.

        Constraints:
            Every component shared with `destination_mask` must already have
            been moved out of row `idx`.
        """
        self._storage._touch_rows()
        with Zone(
            function_name=(
                "Archetype.unsafe_remove_after_moving_shared_components(idx:"
                " Int, destination_mask: BitMask)"
            )
        ):
            var swapped = self._storage.unsafe_swap_remove_entity_after_moving_shared_components(
                idx, destination_mask
            )

            if swapped:
                ref entity = self._entities.pop()
                self._entities[idx] = entity
            else:
                _ = self._entities.pop()

            return swapped

    @always_inline
    def clear(mut self):
        """Removes all entities from the archetype.

        Note: does not free any memory.
        """
        self._storage._touch_rows()
        with Zone(function_name="Archetype.clear()"):
            self._entities.clear()
            self._storage.clear()

    @always_inline
    def add_entity(mut self, entity: Entity) -> Int:
        """Adds an entity to the archetype.

        Args:
            entity: The entity to add.

        Returns:
            The index of the entity in the archetype.
        """
        self._storage._touch_rows()
        with Zone(function_name="Archetype.add(entity: Entity)"):
            debug_assert(
                len(self._entities) == len(self._storage),
                (
                    "`Archetype._entities` and `Archetype._storage` length"
                    " mismatch."
                ),
            )
            var idx = self._storage.add_entity()
            self._entities.insert(idx, entity)

            return idx

    @always_inline
    def unsafe_move_all_from_archetype[
        source_origin: MutOrigin,
    ](
        mut self,
        source: Pointer[Self, source_origin],
        excluded_components: BitMask = BitMask(),
    ) -> Int:
        """Moves all entities and shared components from another archetype.

        This helper is intended for internal batch migration paths where the
        caller has already proven that source and destination archetypes are
        distinct, but Mojo's alias analysis cannot express that relationship.
        Components absent from the destination or excluded from moving are
        destroyed in the source.

        Parameters:
            source_origin: The origin of the source archetype.

        Args:
            source: An unsafe pointer to the source archetype. Must not point to self!
            excluded_components: Components to destroy instead of moving.

        Returns:
            The index of the first newly appended entity.

        Constraints:
            The source and destination archetypes must be distinct.
        """
        self._storage._touch_rows()
        with Zone(
            function_name=(
                "Archetype.unsafe_move_all_from_archetype(source: Pointer)"
            )
        ):
            ref source_archetype = source.unsafe_mut_cast[True]()[]
            source_archetype._storage._touch_rows()
            debug_assert(
                Pointer(to=self) != Pointer(to=source_archetype),
                "Source and destination archetypes must be distinct.",
            )

            var count = len(source_archetype)
            var start_index = self._storage._length

            if count == 0:
                return start_index

            self._storage.reserve(add=count)
            self._storage._length += count
            self._entities.reserve(self._storage._capacity)

            for i in range(count):
                self._entities.append(source_archetype._entities[i])

            debug_assert(
                start_index + count <= self._storage._length,
                "Destination range must be valid after extending the storage.",
            )

            self._storage.unsafe_move_shared_components_from(
                start_index,
                Pointer(to=source_archetype._storage).unsafe_mut_cast[True](),
                count,
                excluded_components=excluded_components,
            )

            # Shared source values were moved and are now uninitialized. Only
            # destroy initialized components absent from destination or excluded.
            var retained = _retained_component_mask(
                source_archetype.get_mask(),
                self.get_mask(),
                excluded_components,
            )
            var initialized = source_archetype.get_mask() & ~retained
            comptime for id in range(len(Self.ComponentTypes)):
                if initialized.get(id):
                    source_archetype._storage._columns[id].clear_values(count)

            source_archetype._storage._length = 0
            source_archetype._entities.clear()

            return start_index

    @always_inline
    def extend(
        mut self,
        count: Int,
        mut entity_pool: EntityPool,
    ) -> Int:
        """Extends the archetype by `count` entities from the provided pool.

        Args:
            count: The number of entities to add.
            entity_pool: The pool to get the entities from.

        Returns:
            The index of the first newly added entity in the
            archetype. The other new entities are at consecutive
            `count` indices.
        """
        self._storage._touch_rows()
        with Zone(
            function_name=(
                "Archetype.extend(count: Int, mut entity_pool: EntityPool)"
            )
        ):
            debug_assert(count > 0, "Count must be positive.")

            var start_index = self._storage._length

            self._storage.reserve(
                add=count
            )  # `reserve` handles calculating a good capacity to use
            self._storage._length += count
            self._entities.reserve(
                self._storage._capacity
            )  # use the capacity calculated by `reserve` for the entities list as well

            for _ in range(count):
                self._entities.append(entity_pool.get())

            return start_index
