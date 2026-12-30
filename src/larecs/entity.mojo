"""Entity identifiers and lightweight accessors.

Provides `Entity`, the recyclable ID/generation pair used to identify
entities, and `EntityAccessor`, a non-owning accessor to a single entity's
components.
"""

from std.builtin.variadics import TypeList
from std.hash import Hasher

from tracy import Zone

from .component import ComponentType
from .filter import Filter
from .types import EntityId
from .archetype import ArchetypeRowAccessor

# # Reflection type of an [Entity].
# var entityType = reflect.TypeOf(Entity{})

# # Size of an [Entity] in memory, in bytes.
# var entitySize uint32 = uint32(entityType.Size())

# # Size of an [entityIndex] in memory.
# var entityIndexSize uint32 = uint32(reflect.TypeOf(entityIndex{}).Size())


struct Entity(
    Boolable,
    Equatable,
    Hashable,
    ImplicitlyCopyable,
    KeyElement,
    TrivialRegisterPassable,
    Writable,
):
    """Entity identifier.
    Holds an entity ID and it's generation for recycling.

    Entities are only created via the [..world.World], using [..host_storage.HostStorage.add_entity].


    ⚠️ Important:
    Entities are intended to be stored and passed around via copy, not via pointers!
    The zero value should be used to indicate "nil", and can be checked with [.Entity.is_zero].
    """

    var _id: EntityId
    """Entity ID"""
    var _generation: UInt32
    """Entity generation"""

    @doc_hidden
    @always_inline
    def __init__(out self, id: EntityId = 0, generation: UInt32 = 0):
        """Initializes an entity from an ID and generation.

        Args:
            id: The entity ID.
            generation: The entity generation.
        """
        with Zone(
            function_name="Entity.__init__(id: EntityId, generation: UInt32)"
        ):
            self._id = id
            self._generation = generation

    @implicit
    @always_inline
    def __init__(out self, accessor: ArchetypeRowAccessor):
        """
        Initializes the entity from an [..archetype.ArchetypeRowAccessor].

        Args:
            accessor: The entity accessor to initialize from.
        """
        with Zone(
            function_name="Entity.__init__(accessor: ArchetypeRowAccessor)"
        ):
            self = accessor.get_entity()

    @always_inline
    def __eq__(self, other: Entity) -> Bool:
        """
        Compares two entities for equality.

        Args:
            other: The other entity to compare to.

        Returns:
            True if both entities have the same ID and generation.
        """
        with Zone(function_name="Entity.__eq__(other: Entity)"):
            return (
                self._id == other._id and self._generation == other._generation
            )

    @always_inline
    def __ne__(self, other: Entity) -> Bool:
        """
        Compares two entities for inequality.

        Args:
            other: The other entity to compare to.

        Returns:
            True if the entities differ in ID or generation.
        """
        with Zone(function_name="Entity.__ne__(other: Entity)"):
            return not (self == other)

    @always_inline
    def __bool__(self) -> Bool:
        """
        Returns whether this entity is not the zero entity.

        Returns:
            True if this entity is not the zero entity.
        """
        with Zone(function_name="Entity.__bool__()"):
            return self._id != 0

    @deprecated(use=write_to)
    @always_inline
    def __str__(self) -> String:
        """
        Returns a string representation of the entity.

        Returns:
            A string of the form "Entity(id, generation)".
        """
        with Zone(function_name="Entity.__str__()"):
            return (
                "Entity("
                + String(self._id)
                + ", "
                + String(self._generation)
                + ")"
            )

    @always_inline
    def __hash__[H: Hasher](self, mut hasher: H):
        """Returns a unique hash of the entity.

        Parameters:
            H: The hasher type to use.

        Args:
            hasher: The hasher to update with the entity's ID and generation.
        """
        with Zone(function_name="Entity.__hash__[H: Hasher](mut hasher: H)"):
            self._id.__hash__(hasher)
            self._generation.__hash__(hasher)

    @always_inline
    def get_id(self) -> EntityId:
        """Returns the entity's ID.

        Returns:
            The entity's ID.
        """
        with Zone(function_name="Entity.get_id()"):
            return self._id

    @always_inline
    def get_generation(self) -> UInt32:
        """Returns the entity's generation.

        Returns:
            The entity's generation.
        """
        with Zone(function_name="Entity.get_generation()"):
            return self._generation

    @always_inline
    def is_zero(self) -> Bool:
        """Returns whether this entity is the reserved zero entity.

        Returns:
            True if this entity is the reserved zero entity.
        """
        with Zone(function_name="Entity.is_zero()"):
            return self._id == 0


@fieldwise_init
struct EntityLocation(ImplicitlyCopyable, TrivialRegisterPassable):
    """Indicates where an entity is currently stored."""

    # Entity's current row in a dense physical store
    var entity_index: Int
    """Entity's current row in its physical store."""

    # Entity's current archetype
    var archetype_index: Int
    """Physical store index currently storing the entity."""


@fieldwise_init
struct EntityRange(ImplicitlyCopyable, TrivialRegisterPassable):
    """A bounded contiguous set of entity rows in one physical store.

    Args:
        archetype_index: The physical store index containing the rows (a partition block when enabled).
        first_row: The first included row in the archetype.
        row_count: The number of included rows.
    """

    var archetype_index: Int
    """Physical store index containing the rows."""
    var first_row: Int
    """Index of the first included row."""
    var row_count: Int
    """Number of included rows."""


comptime _match_type[
    T: ComponentType, Prev: Bool, From: ComponentType
] = True if Prev else (True if From == T else False)
"""Reduces a component type list to whether it contains ``T``."""


struct _KernelColumn[T: ComponentType](
    Defaultable, ImplicitlyCopyable, TrivialRegisterPassable
):
    """Points to the first row of one component column.

    Parameters:
        T: The component type stored by the column.
    """

    var data: Pointer[Self.T, MutUntrackedOrigin]
    """The column's first row, in host or device memory."""

    @always_inline
    def __init__(out self):
        """Creates a dangling pointer, to be replaced before the first read."""
        self.data = Pointer[Self.T, MutUntrackedOrigin].unsafe_dangling()


trait _ColumnSource:
    """Holds component columns that `_FilteredRows` can point to."""

    def _get_column_ptr[
        origin: ImmOrigin, //, T: ComponentType
    ](ref[origin] self) -> Pointer[T, origin]:
        """Returns the first row of one column.

        Parameters:
            origin: The borrow of the source that the pointer keeps.
            T: The component type, whose column must exist in the source.

        Returns:
            The column's first row, in host or device memory, borrowed
            immutably from the source.
        """
        ...


struct _FilteredRows[filter: Filter](Copyable):
    """The rows of one physical store or kernel chunk, limited to the
    components a filter includes.

    Holds one pointer per included component. The pointers are tuple elements,
    so Mojo gives each component its own origin within an instance. Component
    references from kernels borrow from these elements, because a kernel sees
    columns of its filter only and never the archetype that owns them.

    Parameters:
        filter: The comptime [..filter.Filter] whose included components the
            rows have.
    """

    comptime _ColumnTrait = Copyable & Defaultable & Deinitable
    """Requirements of the tuple elements, so the tuple is copyable and default
    constructible."""

    comptime _Column[i: Int]: Self._ColumnTrait = _KernelColumn[
        Self.filter._include.ComponentTypes[i]
    ]
    """The column pointer type at a filter position."""

    comptime ColumnOrigin[parent: Origin, T: ComponentType] = origin_of(
        Pointer[Self, parent](unsafe_from_address=1)[]._columns[
            Self.filter.index_of[T]()
        ]
    )
    """The origin of `T`'s column in an instance whose origin is `parent`.

    Columns of different component types do not alias.
    """

    # Mojo checks a reference's mutability while parsing the call, before
    # `Filter.writes` can be evaluated. This reduction folds with builtin
    # operations only, so the parser sees the mutability.
    comptime _writes[T: ComponentType] = TypeList[
        Self.filter._written.ComponentTypes.values
    ]().reduce[False, _match_type[T, _, _]]

    comptime ComponentOrigin[parent: Origin, T: ComponentType] = type_of(
        Pointer[NoneType, Self.ColumnOrigin[parent, T]](
            unsafe_from_address=1
        ).unsafe_mut_cast[Self._writes[T] if parent.mut else False]()
    ).origin
    """`ColumnOrigin`, immutable unless `parent` is mutable and the filter
    declares `T` writable."""

    var _columns: Tuple[
        *TypeList.Tabulate[
            Trait=Self._ColumnTrait, len(Self.filter), Self._Column[_]
        ]()
    ]
    """One column pointer per included component, in filter order."""

    def __init__[
        Source: _ColumnSource
    ](out self, source: Source, *, first_row: Int = 0):
        """Points to the columns of a source.

        Does not record writes: callers that let a kernel write through these
        rows advance the column revisions themselves (decision 0021).

        Parameters:
            Source: The type that holds the columns.

        Args:
            source: Holds a column for every component the filter includes, and
                must outlive these rows.
            first_row: The row of the source that index 0 refers to.
        """
        self._columns = type_of(self._columns)()
        comptime for i in range(len(Self.filter)):
            comptime T = Self.filter._include.ComponentTypes[i]
            # Kernel signatures cannot name the source's origin, so it ends
            # here. `get_ptr` restores mutability only for components that the
            # filter declares writable.
            rebind[_KernelColumn[T]](self._columns[i]).data = (
                source._get_column_ptr[T]()
                .unsafe_offset(first_row)
                .unsafe_mut_cast[True]()
                .unsafe_origin_cast[MutUntrackedOrigin]()
            )

    @always_inline
    def at(self, index: Int) -> EntityAccessor[Self.filter]:
        """Returns a read-only accessor for one row.

        Kernels receive writable accessors from their context instead.

        Args:
            index: The row, counted from the first row of this instance.

        Returns:
            An accessor that must not outlive the columns.
        """
        return EntityAccessor[Self.filter](index, self.copy())

    @always_inline
    def get_ptr[
        parent: Origin, T: ComponentType
    ](self) -> Pointer[T, Self.ComponentOrigin[parent, T]]:
        """Returns the first row of one column.

        Accessors hold copies of their context's column pointers, so the
        caller names the instance to borrow from instead of borrowing `self`.

        Parameters:
            parent: The origin of the instance the pointer borrows from.
            T: The component type, which the filter must include.

        Returns:
            The column's first row, mutable only when `parent` is
            mutable and the filter declares `T` writable.
        """
        return (
            rebind[_KernelColumn[T]](self._columns[Self.filter.index_of[T]()])
            .data.unsafe_mut_cast[Self.ComponentOrigin[parent, T].mut]()
            .unsafe_origin_cast[Self.ComponentOrigin[parent, T]]()
        )


@fieldwise_init
struct EntityAccessor[
    mut: Bool,
    //,
    filter: Filter,
    origin: Origin[mut=mut] = ImmUntrackedOrigin,
](Copyable):
    """Non-owning accessor for a single entity.

    Kernels, row layout policies, and removal predicates receive this type.
    Its filter declares which components it reads and writes.

    Each component's references borrow from that component's column, so the
    borrow checker rejects passing one component mutably twice into a call,
    including from accessors of nested loops over the same context, and
    accepts different components.

    Parameters:
        mut: Whether `origin` is mutable. Only a mutable accessor writes
            components.
        filter: The comptime [..filter.Filter] controlling which components are accessible via this accessor.
        origin: The origin of the columns the component references borrow
            from. Kernels use the origin of their context's columns. The
            default is immutable and untracked, as used for row layout policies
            and removal predicates.
    """

    comptime _ComponentOrigin[T: ComponentType] = _FilteredRows[
        Self.filter
    ].ComponentOrigin[Self.origin, T]
    """The origin of `T`'s column, immutable unless `origin` is mutable and the
    filter declares `T` writable."""

    var idx: Int
    """The index of the entity row in the component table."""

    var _rows: _FilteredRows[Self.filter]
    """The rows that `idx` counts from."""

    def get[T: ComponentType](self) -> ref[Self._ComponentOrigin[T]] T:
        """Loads an included component value for this entity.

        Returns a mutable reference when the accessor is mutable and its filter
        marked ``T`` writable (via `Filter.read_write` or `Filter.write`), and
        an immutable reference otherwise. This is enforced by the compiler:
        the returned reference's type differs between the two cases, so
        writing through an immutable reference is a compile error.

        Parameters:
            T: The component type to load.

        Returns:
            A reference to the component value for this entity.

        Constraints:
            ``T`` must be included by the accessor's filter and marked
            readable (via `Filter.read` or `Filter.read_write`). A device
            kernel never receives a write-only component's previous value, so
            reading it would read uninitialized or stale memory; use `set` to
            write it instead.
        """
        comptime comp_idx = Self.filter.index_of[T]()
        comptime assert (
            comp_idx != -1
        ), "Component type is not included by the kernel filter"
        comptime assert Self.filter.reads[T], (
            "Component type is declared write-only by the kernel filter"
            " (via Filter.write) -- its previous value is never uploaded"
            " to the kernel. Use set[T]() to write it, or Filter.read /"
            " Filter.read_write to make it readable."
        )
        return self._rows.get_ptr[Self.origin, T]()[unsafe_offset=self.idx]

    def set[T: ComponentType](self, var component: T):
        """Stores a component value for this entity.

        Parameters:
            T: The component type to store.

        Args:
            component: The component value to store.

        Constraints:
            ``T`` must be included by the accessor's filter and marked
            writable (via `Filter.write` or `Filter.read_write`), and the
            accessor must be mutable. Spatial classifiers and removal
            predicates receive immutable accessors.
        """
        comptime assert (
            Self.mut
        ), "This accessor borrows its components immutably"
        comptime comp_idx = Self.filter.index_of[T]()
        comptime assert (
            comp_idx != -1
        ), "Component type is not included by the kernel filter"
        comptime assert Self.filter.writes[T], (
            "Component type is declared read-only by the kernel filter"
            " (via Filter.read) -- it cannot be written. Use Filter.write"
            " or Filter.read_write to make it writable."
        )
        # The checks above prove write access, which the pointer type cannot
        # express for a component type computed in a `comptime for` loop.
        self._rows.get_ptr[Self.origin, T]().unsafe_mut_cast[True]()[
            unsafe_offset=self.idx
        ] = (component^)
