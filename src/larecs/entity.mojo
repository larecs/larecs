"""Entity identifiers and lightweight accessors.

Provides `Entity`, the recyclable ID/generation pair used to identify
entities, and `EntityAccessor`, a non-owning accessor to a single entity's
components.
"""

from std.bit import bit_reverse
from std.builtin.variadics import TypeList
from std.hash import Hasher

from tracy import Zone

from ._disjoint_origins import DisjointOrigins
from .component import ComponentType
from .filter import Filter
from .types import EntityId
from .archetype import Archetype, ArchetypeRowAccessor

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

    Each component's references get their own origin within `origin`, so the
    borrow checker rejects passing one component mutably twice into a call,
    including from accessors of nested loops over the same context, and
    accepts different components.

    Parameters:
        mut: Whether `origin` is mutable. Only a mutable accessor writes
            components.
        filter: The comptime [..filter.Filter] controlling which components are accessible via this accessor.
        origin: The origin the component references borrow from. Kernels use
            their context's origin. The default is immutable and untracked, as
            used for row layout policies and removal predicates.
    """

    # Mojo checks a reference's mutability while parsing the call, before
    # `Filter.writes` can be evaluated. This reduction folds with builtin
    # operations only, so the parser sees the mutability.
    comptime _writes[T: ComponentType] = TypeList[
        Self.filter._written.ComponentTypes.values
    ]().reduce[False, _match_type[T, _, _]] if Self.mut else False

    comptime _Origins = DisjointOrigins[len(Self.filter)]
    """One origin per included component, projected from `origin`."""

    comptime _ComponentOrigin[T: ComponentType] = type_of(
        Pointer[
            NoneType,
            Self._Origins.SlotOrigin[Self.origin, Self.filter.index_of[T]()],
        ](unsafe_from_address=1).unsafe_mut_cast[Self._writes[T]]()
    ).origin
    """The origin of `T` within `origin`, immutable unless it is mutable and
    the filter declares `T` writable."""

    var idx: Int
    """The index of the entity row in the component table."""

    var _component_table_base: Array[
        Pointer[UInt8, MutUntrackedOrigin], len(Self.filter)
    ]
    """The base pointers to the component columns in the component table."""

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
        return (
            self._component_table_base[comp_idx]
            .unsafe_bitcast[T]()
            .unsafe_offset(self.idx)
            .unsafe_mut_cast[Self._writes[T]]()
            .unsafe_origin_cast[Self._ComponentOrigin[T]]()[]
        )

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
        self._component_table_base[comp_idx].unsafe_bitcast[T]()[
            unsafe_offset=self.idx
        ] = (component^)
