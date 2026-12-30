"""Entity identifiers and row locations.

Provides `Entity`, the recyclable ID/generation pair used to identify
entities, and `EntityRange`, a contiguous range of entity rows.
"""

from std.hash import Hasher

from tracy import Zone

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
