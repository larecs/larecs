"""Host-side entity and component storage.

Provides `HostStorage`, which holds all archetypes, entities, and their
component data for a world, along with `Replacer` for atomically replacing
an entity's components.
"""

from .archetype import (
    Archetype,
    _retained_component_mask,
)
from .bitmask import BitMask
from .component import (
    ComponentType,
    ComponentManager,
)
from .entity import (
    Entity,
    EntityLocation,
    EntityRange,
)
from .error import (
    LarecsError,
    WorldError,
    ComponentError,
    EntityError,
)
from .graph import BitMaskGraph
from .lock import LockManager
from .pool import EntityPool
from .iteration import (
    LockedEntityRange,
    _ArchetypeIterator,
)
from .filter import Components, Filter, BitMaskFilter
from .filtered_rows import EntityAccessor
from .static_optional import StaticOptional
from .types import _INVALID_COMPONENT_ID, ComponentId
from ._utils import concatenate_arrays, assert_unreachable

from std.sys import size_of
from std.memory import ArcPointer

from tracy import Zone


@always_inline
def _reaches_into(rows: EntityRange, next: EntityRange) -> Bool:
    """Checks whether a range does not end before another one starts.

    Args:
        rows: The range expected first.
        next: The range expected after it.

    Returns:
        Whether the ranges overlap or are in the wrong order.
    """
    return rows.archetype_index > next.archetype_index or (
        rows.archetype_index == next.archetype_index
        and rows.first_row + rows.row_count > next.first_row
    )


def _sort_entity_ranges(mut ranges: List[EntityRange]):
    """Sort ranges by archetype and first row in O(n log n) time.

    Args:
        ranges: Ranges to order in place.
    """
    var scratch = ranges.copy()
    var width = 1
    while width < len(ranges):
        var start = 0
        while start < len(ranges):
            var middle = min(start + width, len(ranges))
            var end = min(middle + width, len(ranges))
            var left = start
            var right = middle
            for destination in range(start, end):
                if right == end or (
                    left < middle
                    and (
                        ranges[left].archetype_index
                        < ranges[right].archetype_index
                        or (
                            ranges[left].archetype_index
                            == ranges[right].archetype_index
                            and ranges[left].first_row
                            <= ranges[right].first_row
                        )
                    )
                ):
                    scratch[destination] = ranges[left]
                    left += 1
                else:
                    scratch[destination] = ranges[right]
                    right += 1
            start = end
        for index in range(len(ranges)):
            ranges[index] = scratch[index]
        width *= 2


struct _ComponentMigration:
    """Partition a structural change before touching initialized storage.

    Removed values exclude replacements; both remain initialized in the source
    until destruction. Only retained values may be moved to the destination.
    """

    var retained: BitMask
    """Source values transferred without destruction."""
    var removed: BitMask
    """Source values destroyed without a replacement."""
    var replaced: BitMask
    """Source values destroyed before installing new values of the same type."""
    var added: BitMask
    """New component types requiring initialization."""
    var missing: BitMask
    """Requested removals absent from the source."""
    var overlap: BitMask
    """Requested additions that illegally overlap retained values."""

    @always_inline
    def __init__(out self, source: BitMask, remove: BitMask, add: BitMask):
        """Compute lifecycle sets and validation failures for a source mask.

        Args:
            source: Components present in the source archetype or filter.
            remove: Requested removals, including types supplied again.
            add: Requested new values, including replacements.
        """
        self.retained = _retained_component_mask(source, source | add, remove)
        self.removed = source & remove & ~add
        self.replaced = source & remove & add
        self.added = add & ~source
        self.missing = remove & ~source
        self.overlap = self.retained & add


@always_inline
def _without_context[
    filter: Filter, Predicate: def(EntityAccessor[filter]) thin -> Bool
](entity: EntityAccessor[filter], context: NoneType) -> Bool:
    """Adapts a predicate without shared values to the removal pass.

    Parameters:
        filter: Component access declarations of the accessor.
        Predicate: The caller's predicate.

    Args:
        entity: Read-only view of one entity.
        context: Unused.

    Returns:
        The predicate's result.
    """
    return Predicate(entity)


@fieldwise_init
struct _RemovalSpan(TrivialRegisterPassable):
    """One physical store's slice of the rows collected for removal."""

    var archetype_index: Int
    """Physical store index losing rows."""
    var first: Int
    """Position of the store's first entry in the collected row list."""
    var end: Int
    """Position after the store's last entry in the collected row list."""


struct HostStorage[*ComponentTypes: ComponentType](Copyable):
    """
    Holds all the component and entity data for a world.

    This is always used in combination with a [..world.World] instance, e.g. as a member of it.

    Parameters:
        ComponentTypes: A variadic list with all possible component types for this storage.

    Examples:
        ```mojo
        var world = World[Position, Velocity]()
        world.storage.add_entitiy(Position(10.0, 20.0))
        ```
    """

    comptime component_manager = ComponentManager[*Self.ComponentTypes]
    """The component manager assigning IDs to `ComponentTypes`."""

    # If *Ts is empty, this results in a zero-sized Array, else this
    # results in an Array of component IDs.
    comptime _optional_component_ids[
        *Ts: ComponentType
    ] = Self.component_manager.get_id_arr[*Ts]()
    """Component ID array type for an optional component type pack."""

    comptime Iterator[
        archetype_mutability: Bool,
        //,
        archetype_origin: Origin[mut=archetype_mutability],
        lock_origin: MutOrigin,
        *,
        row_filter: Filter = Filter(),
        has_ranges: Bool = False,
    ] = LockedEntityRange[
        archetype_origin,
        lock_origin,
        *Self.ComponentTypes,
        row_filter=row_filter,
        has_ranges=has_ranges,
    ]
    """
    Locked storage range type for queries and low-level batch results.

    These iterators are copyable. Each copy preserves its source's current
    traversal position and acquires a distinct structural-change lock that is
    released independently. Copying aborts if no lock is available; moving an
    iterator transfers its existing lock without acquiring another one.

    Parameters:
        archetype_mutability: Whether the iterator allows mutable access to archetypes.
        archetype_origin: The origin of the archetype data accessed by the iterator.
        lock_origin: The origin of the locks preventing structural changes.
        row_filter: The compile-time [..filter.Filter] the yielded row
            accessors are created with, if any. Only `query` passes this;
            other callers leave it at the default, so their accessors only
            support `unsafe_get`/`has`.
        has_ranges: Enables exact bounded ranges for low-level batch results.
    """

    comptime ArchetypeIterator[
        archetype_mutability: Bool,
        //,
        archetype_origin: Origin[mut=archetype_mutability],
        has_exclude_mask: Bool = False,
    ] = _ArchetypeIterator[
        archetype_origin,
        *Self.ComponentTypes,
    ]
    """
    Archetype iterator type for iterating over archetypes matching a query.

    Parameters:
        archetype_mutability: Whether the iterator allows mutable access to archetypes.
        archetype_origin: The origin of the archetype data accessed by the iterator.
        has_exclude_mask: Whether the query has a without mask, which requires additional checks during iteration.
    """

    var _locks: LockManager
    """Lock manager guarding mutation during active iteration."""

    var _row_layout_grouping: Bool
    """Whether maintenance places eligible rows in growable cluster stores."""
    var _row_layout_free_blocks: List[Int]
    """Reclaimed physical slots; graph-owned staging slots are never recycled."""

    var _row_layout_enabled: Bool
    """Whether row layout invalidation is active."""
    var _row_layout_inputs: BitMask
    """Policy input components requiring invalidation on mutable access."""
    var _row_layout_full: Bool
    """Whether the next boundary must rebuild all keys."""
    var _row_layout_dirty: List[Entity]
    """Deduplicated full identities with potentially changed inputs."""
    var _row_layout_marked: List[Bool]
    """Sparse membership indexed by entity ID, rebuilt after structural changes."""
    var _row_layout_keys: List[UInt64]
    """Committed row layout keys, independent of current row locations."""

    var _entity_pool: EntityPool  # Pool for entities.
    """Pool used to allocate and recycle entity IDs."""
    var _entity_locations: List[EntityLocation]
    """Mapping from entity IDs to their current archetype location."""

    comptime Archetype = Archetype[*Self.ComponentTypes]
    """Type alias for an archetype owned by this storage ."""

    comptime Archetypes = List[Self.Archetype]
    """Type alias for the list of archetypes owned by this storage."""

    var _archetypes: Self.Archetypes
    """Physical stores: logical staging archetypes, partition blocks, and tombstones."""

    var _archetype_map: BitMaskGraph[-1]
    """Graph mapping component masks to canonical logical staging indices."""

    var _id: ArcPointer[UInt8]
    """Allocation identity of this storage (decision 0021).

    Fresh instances and copies allocate distinct tokens. Device storage retains
    the token while records can reference it, preventing allocator address reuse.
    Moves preserve it; no process-global counter or construction lock is needed.
    """
    var _clock: UInt64
    """Last issued store incarnation (decision 0021)."""

    def __init__(out self):
        """
        Initializes the storage with the zero archetype and zero entity location.

        Constraints:
            The storage's component types must be pair-wise different.
        """
        Self.component_manager.assert_unique_components[*Self.ComponentTypes]()

        with Zone(function_name="HostStorage.__init__()"):
            self._entity_locations = [EntityLocation(0, 0)]
            self._entity_pool = EntityPool()
            self._row_layout_grouping = False
            self._row_layout_free_blocks = List[Int]()
            self._row_layout_enabled = False
            self._row_layout_inputs = BitMask()
            self._row_layout_full = False
            self._row_layout_dirty = List[Entity]()
            self._row_layout_marked = List[Bool]()
            self._row_layout_keys = List[UInt64]()

            self._archetype_map = BitMaskGraph[-1](0)
            self._archetypes = [Self.Archetype()]
            self._locks = LockManager()
            self._id = ArcPointer(UInt8(0))
            self._clock = 0
            self._stamp_store(0)

    def __init__(out self, *, copy: Self):
        """Copies the storage under a new storage identity.

        Args:
            copy: The storage to copy.
        """
        self._locks = copy._locks.copy()
        self._row_layout_grouping = copy._row_layout_grouping
        self._row_layout_free_blocks = copy._row_layout_free_blocks.copy()
        self._row_layout_enabled = copy._row_layout_enabled
        self._row_layout_inputs = copy._row_layout_inputs.copy()
        self._row_layout_full = copy._row_layout_full
        self._row_layout_dirty = copy._row_layout_dirty.copy()
        self._row_layout_marked = copy._row_layout_marked.copy()
        self._row_layout_keys = copy._row_layout_keys.copy()
        self._entity_pool = copy._entity_pool.copy()
        self._entity_locations = copy._entity_locations.copy()
        self._archetypes = copy._archetypes.copy()
        self._archetype_map = copy._archetype_map.copy()
        self._id = ArcPointer(UInt8(0))
        self._clock = copy._clock

    @always_inline
    def _stamp_store(mut self, index: Int):
        """Gives a newly created or replaced store a fresh incarnation.

        Args:
            index: Index of the store in `_archetypes`.
        """
        self._clock += 1
        self._archetypes[index]._storage._incarnation = self._clock

    def read[
        T: ComponentType
    ](self, entity: Entity) raises LarecsError -> ref[
        ImmOrigin(
            origin_of(
                self._archetypes.unsafe_get(
                    self._entity_locations[entity.get_id()].archetype_index
                )
            )
        )
    ] T:
        """Returns an immutable reference to a component of an entity.

        Unlike `get`, this does not count as a possible write, so the
        component's device copy stays reusable in worlds that opted into
        `World.reuse_device_copies`.

        Parameters:
            T: The type of the component. Constraints: Must be in the component manager.

        Args:
            entity: The entity whose component to read.

        Raises:
            LarecsError: If the entity is not alive or does not have the component.

        Returns:
            An immutable reference to the component value.
        """
        Self.component_manager.assert_valid_components[T]()
        self.assert_alive(entity)
        var entity_loc = self._entity_locations[entity.get_id()]
        if not self._archetypes.unsafe_get(
            entity_loc.archetype_index
        ).has_components[T]():
            raise LarecsError(
                ComponentError.missing_components_on_assert.with_components(
                    BitMask(Self.component_manager.get_id[T]())
                )
            )
        return self._archetypes.unsafe_get(
            entity_loc.archetype_index
        ).get_component[T](entity_loc.entity_index)

    def invalidate_row_layout(mut self):
        """Requests a full key rebuild at the next explicit boundary.

        Use after untracked raw-pointer writes or external policy changes.
        This only invalidates metadata; it never computes keys or moves rows.
        """
        if self._row_layout_enabled:
            self._row_layout_full = True

    def mark_row_layout_dirty(mut self, entity: Entity) raises LarecsError:
        """Marks a live identity for deferred key computation.

        Args:
            entity: Entity whose row layout policy inputs may have changed.

        Raises:
            LarecsError: If the entity is not alive.
        """
        self.assert_alive(entity)
        if self._row_layout_enabled and not self._row_layout_full:
            self._enqueue_row_layout_dirty(entity)

    @always_inline
    def _enqueue_row_layout_dirty(mut self, entity: Entity):
        """Deduplicates a current identity without storing a row location.

        Args:
            entity: Live entity; membership capacity matches the last rebuild.
        """
        var id = Int(entity.get_id())
        if not self._row_layout_marked[id]:
            self._row_layout_marked[id] = True
            self._row_layout_dirty.append(entity)

    @always_inline
    def _mark_row_layout_write[*Ts: ComponentType](mut self, entity: Entity):
        """Conservatively invalidates mutable access to policy inputs.

        Parameters:
            Ts: Potentially written component types.

        Args:
            entity: Valid current entity identity.
        """
        if not self._row_layout_enabled or self._row_layout_full:
            return
        comptime for i in range(len(Ts)):
            if self._row_layout_inputs.get(
                Self.component_manager.get_id[Ts[i]]()
            ):
                self._enqueue_row_layout_dirty(entity)
                return

    @always_inline
    def _mark_row_layout_range[
        filter: Filter
    ](mut self, archetype_index: Int, first_row: Int, row_count: Int):
        """Invalidates a matching execution range before potential writes.

        Parameters:
            filter: Kernel access declaration.

        Args:
            archetype_index: Archetype that matches the filter.
            first_row: First selected row.
            row_count: Number of selected rows.
        """
        if not self._row_layout_enabled or self._row_layout_full:
            return
        var overlaps = False
        comptime for i in range(len(filter)):
            comptime T = filter._include.ComponentTypes[i]
            comptime if filter.writes[T]:
                overlaps |= self._row_layout_inputs.get(
                    Self.component_manager.get_id[T]()
                )
        if overlaps:
            for row in range(first_row, first_row + row_count):
                self._enqueue_row_layout_dirty(
                    self._archetypes[archetype_index].get_entity(row)
                )

    @staticmethod
    def filter[filter: Filter]() -> filter.BitMaskFilterType:
        """Returns the runtime representation of a compile-time filter.

        Parameters:
            filter: The compile-time filter to materialize.

        Returns:
            A bitmask filter for this storage's component types.
        """
        with Zone(function_name="HostStorage.filter[filter: Filter]()"):
            comptime bitmask_filter = filter.get_bitmask_filter[
                *Self.ComponentTypes
            ]()
            return bitmask_filter

    @always_inline
    def query[
        filter: Filter
    ](
        mut self,
        out iterator: Self.Iterator[
            ImmOrigin(origin_of(self._archetypes)),
            origin_of(self._locks),
            row_filter=filter,
        ],
    ) raises LarecsError:
        """
        Returns a locked, read-only iterator over all [..entity.Entity Entities] matching the filter.

        The lock is acquired immediately and held for the iterator's
        lifetime, preventing structural changes to the world until it is
        dropped. The iterator can be copied; every copy preserves the current
        traversal position and acquires a distinct lock that is released
        independently. Copying aborts if no lock is available. Component
        values are read-only through this iterator; mutate components from
        inside a system instead, via [..system.WorldAccessor.run].

        The yielded [..archetype.ArchetypeRowAccessor]'s `get[T]()` is
        checked at compile time against `filter`: `T` must be included by
        `filter` and declared readable (via `Filter.read` or
        `Filter.read_write`), since only then is every matching archetype
        guaranteed to carry it and its value meant to be read. Use
        `unsafe_get[T]()` for a component `filter` doesn't guarantee, or
        `has[T]()` to check first.

        Parameters:
            filter: The compile-time [..filter.Filter] specifying which
                components to include or exclude.

        Raises:
            LarecsError: If no lock is available.

        Returns:
            A copyable, locked iterator over all entities matching the filter,
            with read-only component access. Each copy owns a distinct lock.
        """
        with Zone(
            function_name="HostStorage.query[filter: Filter](mut self, ...)"
        ):
            comptime bitmask_filter = filter.get_bitmask_filter[
                *Self.ComponentTypes
            ]()
            iterator = Self.Iterator[
                ImmOrigin(origin_of(self._archetypes)),
                origin_of(self._locks),
                row_filter=filter,
            ](
                Pointer(to=self._archetypes).as_imm(),
                bitmask_filter,
                Pointer(to=self._locks),
            )

    @always_inline
    def _get_archetype_index[
        size: Int, //
    ](
        mut self,
        components: Array[ComponentId, size],
        start_node_index: Int = 0,
    ) -> Int:
        """Returns the archetype list index of the archetype
        with the given component indices.

        If necessary, creates a new archetype.

        Args:
            components:       The components that distinguish the archetypes.
            start_node_index: The index of the start archetype's node.

        Returns:
            The archetype list index of the archetype differing from the start
            archetype by the components at the given indices.

        Constraints:
            `size` must be non-negative.
        """
        with Zone(
            function_name=(
                "Components._get_archetype_index[size: Int, //](components:"
                " Array[ComponentId, size], start_node_index: Int)"
            )
        ):
            comptime assert 0 <= size, "Size must be non-negative."
            return self._get_node_archetype_index(
                self._archetype_map.get_node_index(components, start_node_index)
            )

    @always_inline
    def _get_union_archetype_index[
        size: Int
    ](
        mut self,
        components: Array[ComponentId, size],
        start_node_index: Int,
    ) -> Int:
        """Returns the index of the archetype holding the start archetype's
        components and the given components.

        If necessary, creates a new archetype. In contrast to
        `_get_archetype_index`, components that the start archetype already
        has stay part of the result.

        Parameters:
            size: The number of component IDs.

        Args:
            components: The component IDs to include.
            start_node_index: The index of the start archetype's node.

        Returns:
            The archetype list index of the combined archetype.
        """
        var node_index = start_node_index
        comptime for i in range(size):
            if not self._archetype_map.get_node_mask(node_index).get(
                components[i]
            ):
                node_index = self._archetype_map.get_node_index(
                    Array[ComponentId, 1](fill=components[i]), node_index
                )
        return self._get_node_archetype_index(node_index)

    @always_inline
    def _get_node_archetype_index(mut self, node_index: Int) -> Int:
        """Returns the archetype list index of a graph node's archetype.

        If necessary, creates the archetype.

        Args:
            node_index: The index of the archetype's node.

        Returns:
            The archetype list index.
        """
        if self._archetype_map.has_value(node_index):
            return self._archetype_map[node_index]

        var archetype_index = len(self._archetypes)
        self._archetypes.insert(
            archetype_index,
            Self.Archetype(
                node_index,
                self._archetype_map.get_node_mask(node_index),
            ),
        )

        self._archetype_map[node_index] = archetype_index
        self._stamp_store(archetype_index)

        return archetype_index

    @always_inline
    def _get_archetype_index_by_mask(mut self, var mask: BitMask) -> Int:
        """Returns the archetype list index for an exact component mask.

        Args:
            mask: The exact component mask to find or create.

        Returns:
            The archetype list index for the mask.
        """
        with Zone(
            function_name=(
                "Components._get_archetype_index_by_mask(mask: BitMask)"
            )
        ):
            for i in range(len(self._archetypes)):
                if (
                    not self._archetypes[i]._partition_key
                    and self._archetypes[i].get_node_index() >= 0
                    and self._archetypes[i].get_mask() == mask
                ):
                    return i

            var node_index = self._archetype_map.add_node(mask.copy())
            var archetype_index = len(self._archetypes)
            self._archetypes.append(Self.Archetype(node_index, mask))
            self._archetype_map[node_index] = archetype_index
            self._stamp_store(archetype_index)
            return archetype_index

    def add_entity[
        *Ts: ComponentType
    ](mut self, var *components: *Ts) raises LarecsError -> Entity:
        """Returns a new or recycled [..entity.Entity].

        The given component types are added to the entity.
        Do not use during [.HostStorage.query] iteration!

        ⚠️ Important:
        Entities are intended to be stored and passed around via copy, not via pointers! See [..entity.Entity].

        Example:

        ```mojo {doctest="add_entity_comps" global=true hide=true}
        from larecs import World

        @fieldwise_init
        struct Position(Copyable, Movable):
            var x: Float64
            var y: Float64

        @fieldwise_init
        struct Velocity(Copyable, Movable):
            var x: Float64
            var y: Float64
        ```

        ```mojo {doctest="add_entity_comps"}
        world = World[Position, Velocity]()
        e = world.add_entity(
            Position(0, 0),
            Velocity(0.5, -0.5),
        )
        ```

        Parameters:
            Ts: The components to add to the entity. Constraints: Must contain no duplicates and all components must be in the component manager.

        Args:
            components: The components to add to the entity.

        Raises:
            Error: If the world is [.HostStorage.is_locked locked].

        Returns:
            The new or recycled [..entity.Entity].

        """
        with Zone(
            function_name=(
                "HostStorage.add_entity[*Ts: ComponentType](var *components:"
                " *Ts)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            self._assert_unlocked()
            self.invalidate_row_layout()

            comptime component_count = len(Ts)

            var archetype_index: Int
            comptime if component_count:
                archetype_index = self._get_archetype_index(
                    Self.component_manager.get_id_arr[*Ts]()
                )
            else:
                archetype_index = 0

            var entity_index = self._create_entities(archetype_index, 1)

            comptime if component_count:
                self._archetypes[archetype_index].init_components[*Ts](
                    entity_index, *components^
                )

            # TODO
            # if self._listener != nil:
            #     var newRel *Id
            #     if arch.HasRelationComponent:
            #         newRel = &arch.RelationComponent

            #     var bits = subscription(true, false, len(comps) > 0, false, newRel != nil, newRel != nil)
            #     var trigger = self._listener.Subscriptions() & bits
            #     if trigger != 0 && subscribes(trigger, &arch.Mask, nil, self._listener.Components(), nil, newRel):
            #         self._listener.Notify(self, EntityEventEntity: entity, Added: arch.Mask, AddedIDs: comps, NewRelation: newRel, EventTypes: bits)

            return self._archetypes[archetype_index].get_entity(entity_index)

    def add_entities[
        *Ts: ComponentType
    ](
        mut self,
        *components: *Ts,
        count: Int,
        out iterator: Self.Iterator[
            origin_of(self._archetypes),
            origin_of(self._locks),
            row_filter=Components.read_write[*Ts](),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """Adds a batch of [..entity.Entity Entities].

        Each row supports `get[T]()` for every supplied component type.
        Do not use during [.HostStorage.query] iteration!

        Example:

        ```mojo {doctest="add_entity_comps" global=true hide=true}
        from larecs import World

        @fieldwise_init
        struct Position(Copyable, Movable):
            var x: Float64
            var y: Float64

        @fieldwise_init
        struct Velocity(Copyable, Movable):
            var x: Float64
            var y: Float64
        ```

        ```mojo {doctest="add_entity_comps"}
        var world = World[Position, Velocity]()
        for row in world.storage.add_entities(
            Position(0, 0),
            Velocity(0.5, -0.5),
            count = 5
        ):
            print(row.get[Position]().x)
        ```

        Parameters:
            Ts: The components to add to the entity. Constraints: Must contain no duplicates and all components must be in the component manager.

        Args:
            components: The components to add to the entity.
            count: The number of entities to add.

        Raises:
            LarecsError: If the world is [.HostStorage.is_locked locked].
            LarecsError: If `count` is negative.

        Returns:
            A `LockedEntityRange` over exactly the new or recycled entity rows.

        """
        with Zone(
            function_name=(
                "HostStorage.add_entities[*Ts: ComponentType](*components: *Ts,"
                " count: Int, out iterator: Self.Iterator)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            if count < 0:
                raise LarecsError(WorldError.negative_count)

            if count == 0:
                try:
                    iterator = {
                        Self.ArchetypeIterator[origin_of(self._archetypes)](
                            Pointer(to=self._archetypes), []
                        ),
                        Pointer(to=self._locks),
                        [],
                    }
                    return
                except _:
                    raise LarecsError(WorldError.out_of_locks)

            self._assert_unlocked()
            self.invalidate_row_layout()

            comptime component_count = len(Ts)

            var archetype_index: Int
            comptime if component_count:
                archetype_index = self._get_archetype_index(
                    Self.component_manager.get_id_arr[*Ts]()
                )
            else:
                archetype_index = 0

            var first_index_in_archetype = self._create_entities(
                archetype_index, count
            )

            ref archetype = self._archetypes.unsafe_get(archetype_index)

            comptime for i in range(component_count):
                comptime T = Ts[i]
                Self.component_manager.assert_valid_components[T]()
                # These rows were just appended by `_create_entities` and
                # hold uninitialized memory for `T`, so they must be
                # initialized rather than assigned.
                archetype.init_component_range[T](
                    first_index_in_archetype, count, components[i]
                )

            try:
                iterator = {
                    Self.ArchetypeIterator[origin_of(self._archetypes)](
                        Pointer(to=self._archetypes), [archetype_index]
                    ),
                    Pointer(to=self._locks),
                    [
                        EntityRange(
                            archetype_index, first_index_in_archetype, count
                        )
                    ],
                }
            except _:
                raise LarecsError(WorldError.out_of_locks)

    @always_inline
    def _create_entities(mut self, archetype_index: Int, count: Int) -> Int:
        """
        Creates multiple [..entity.Entity Entities] and adds them to the given archetype.

        Returns:
            The index of the first newly created entity in the archetype.
        """
        with Zone(
            function_name=(
                "HostStorage._create_entities(archetype_index: Int, count: Int)"
            )
        ):
            debug_assert(count > 0, "Count must be positive.")
            self.invalidate_row_layout()
            ref archetype = self._archetypes.unsafe_get(archetype_index)
            var arch_start_idx = archetype.extend(count, self._entity_pool)
            var entities_size = (
                archetype.get_entity(arch_start_idx + count - 1).get_id() + 1
            )
            if entities_size > len(self._entity_locations):
                if entities_size > self._entity_locations.capacity():
                    self._entity_locations.reserve(
                        max(
                            entities_size, 2 * self._entity_locations.capacity()
                        )
                    )

                self._entity_locations.resize(
                    entities_size, EntityLocation(0, archetype_index)
                )

            for i in range(arch_start_idx, arch_start_idx + count):
                var entity_id = archetype.get_entity(i).get_id()
                self._entity_locations[
                    entity_id
                ].archetype_index = archetype_index
                self._entity_locations[entity_id].entity_index = i

            return arch_start_idx

    def remove_entity(mut self, entity: Entity) raises LarecsError:
        """
        Removes an [..entity.Entity], making it eligible for recycling.

        Do not use during [.HostStorage.query] iteration!

        Args:
            entity: The entity to remove.

        Raises:
            LarecsError: If the world is locked or the entity does not exist.
        """
        self._assert_unlocked()
        self.invalidate_row_layout()
        self.assert_alive(entity)

        with Zone(function_name="HostStorage.remove_entity(entity: Entity)"):
            self._remove_entity_at(self._entity_locations[entity.get_id()])

    def _remove_entity_at(mut self, location: EntityLocation):
        """Deletes a live row and repairs the location of its swapped survivor.

        Args:
            location: Current location of the row to delete.
        """
        ref archetype = self._archetypes.unsafe_get(location.archetype_index)
        var entity = archetype.get_entity(location.entity_index)
        var swapped = archetype.remove(location.entity_index)

        try:
            self._entity_pool.recycle(entity)
        except:
            assert_unreachable(
                "A live archetype row cannot contain a zero Entity"
            )

        if swapped:
            var survivor = archetype.get_entity(location.entity_index)
            self._entity_locations[
                survivor.get_id()
            ].entity_index = location.entity_index

    def _remove_entities_in_ranges(
        mut self, ranges: List[EntityRange], manager_address: Int, lock: Int
    ) raises LarecsError:
        """Deletes exact rows under a selection's structural lock.

        Args:
            ranges: Selected row ranges to delete.
            manager_address: Address of the owning selection's lock manager.
            lock: The owning selection's active lock bit.

        Raises:
            LarecsError: If authorization fails or any range is invalid.
        """
        self._assert_selection_authorized(manager_address, lock)
        if not ranges:
            return
        var ordered_ranges = ranges.copy()
        _sort_entity_ranges(ordered_ranges)
        self._validate_entity_ranges(ordered_ranges)

        self.invalidate_row_layout()
        for range_index in range(len(ordered_ranges) - 1, -1, -1):
            var selected = ordered_ranges[range_index]
            # Swap-removal only pulls from the tail, so pending lower rows stay put.
            for row in range(
                selected.first_row + selected.row_count - 1,
                selected.first_row - 1,
                -1,
            ):
                self._remove_entity_at(
                    EntityLocation(row, selected.archetype_index)
                )

    @always_inline
    def remove_entities[filter: Filter](mut self) raises LarecsError:
        """Removes all entities matching a compile-time filter.

        Parameters:
            filter: The compile-time filter specifying which entities to
                remove.

        Raises:
            LarecsError: If the storage is locked.
        """
        with Zone(
            function_name="HostStorage.remove_entities[filter: Filter]()"
        ):
            self.remove_entities(Self.filter[filter]())

    def remove_entities[
        filter: Filter,
        Predicate: def(EntityAccessor[filter]) thin -> Bool,
    ](mut self) raises LarecsError:
        """Removes every entity matching a filter for which a predicate holds.

        The predicate runs once per matching entity. All results are collected
        before any entity is removed. Each archetype is then compacted by
        moving one tail survivor into every removed row below its new length,
        and the removed IDs become eligible for recycling.

        Parameters:
            filter: The compile-time filter selecting the candidate entities.
            Predicate: Returns `True` for each entity to remove. Its accessor
                reads the components `filter` includes.

        Raises:
            LarecsError: If the storage is locked.
        """
        self._remove_entities_where[
            filter, _without_context[filter, Predicate]
        ](None)

    def _remove_entities_where[
        Context: AnyType,
        //,
        filter: Filter,
        Predicate: def(EntityAccessor[filter], Context) thin -> Bool,
    ](mut self, context: Context) raises LarecsError:
        """Removes the matching entities for which a predicate holds.

        Parameters:
            Context: Values shared by all predicate calls.
            filter: The compile-time filter selecting the candidate entities.
            Predicate: Returns `True` for each entity to remove.

        Args:
            context: Passed unchanged to every predicate call.

        Raises:
            LarecsError: If the storage is locked.
        """
        self._assert_unlocked()

        with Zone(function_name="HostStorage._remove_entities_where()"):
            # Rows to remove, ascending within each store's span.
            var rows = List[Int]()
            var spans = List[_RemovalSpan]()

            for matching in self._matching_ranges(Self.filter[filter]()):
                var archetype_index = matching.archetype_index
                var candidates = self._archetypes.unsafe_get(
                    archetype_index
                ).rows[filter]()
                var first = len(rows)
                for row in range(matching.row_count):
                    if Predicate(candidates.at(row), context):
                        rows.append(row)
                if len(rows) > first:
                    spans.append(
                        _RemovalSpan(archetype_index, first, len(rows))
                    )

            if not spans:
                return
            self.invalidate_row_layout()

            for span in spans:
                var length = len(
                    self._archetypes.unsafe_get(span.archetype_index)
                )
                if span.end - span.first == length:
                    Self._remove_all_rows(
                        self._archetypes.unsafe_get(span.archetype_index),
                        self._entity_pool,
                    )
                    continue
                # Each step shortens the store by one row. A removed last row
                # is dropped without a move; a surviving last row fills the
                # lowest remaining hole.
                var low = span.first
                var high = span.end - 1
                while low <= high:
                    length -= 1
                    var row: Int
                    if rows[high] == length:
                        row = rows[high]
                        high -= 1
                    else:
                        row = rows[low]
                        low += 1
                    self._remove_entity_at(
                        EntityLocation(row, span.archetype_index)
                    )

    @staticmethod
    def _remove_all_rows(
        mut archetype: Archetype[*Self.ComponentTypes],
        mut entity_pool: EntityPool,
    ):
        """Destroys every row of a store and recycles its entity IDs.

        The caller checks structural locks and invalidates spatial metadata.

        Args:
            archetype: The store to empty.
            entity_pool: The pool that receives the removed IDs.
        """
        for entity in archetype.get_entities():
            try:
                entity_pool.recycle(entity)
            except:
                assert_unreachable(
                    "A live archetype row cannot contain a zero Entity"
                )
        archetype.clear()

    def remove_entities(mut self, filter: BitMaskFilter) raises LarecsError:
        """
        Removes multiple [..entity.Entity Entities] based on the provided query, making them eligible for recycling.

        Example:

        ```mojo {doctest="remove_entities" global=true hide=true}
        from larecs import World, Filter
        from testing import assert_equal, assert_false
        ```

        ```mojo {doctest="remove_entities"}
        world = World[Float32, Float64]()
        _ = world.storage.add_entity(Float32(0))
        _ = world.storage.add_entity(Float32(0), Float64(0))
        _ = world.storage.add_entity(Float64(0))

        # Remove all entities with a Float32 component.
        world.storage.remove_entities[Components.read_write[Float32]()]()
        ```

        Args:
            filter: The filter to determine which entities to remove.

        Raises:
            LarecsError: If the world is locked.
        """
        self._assert_unlocked()
        self.invalidate_row_layout()

        with Zone(
            function_name="HostStorage.remove_entities(query: QueryInfo)"
        ):
            for ref archetype in self._get_archetype_iterator(
                filter.include_mask, filter.exclude_mask
            ):
                Self._remove_all_rows(archetype, self._entity_pool)

            # if self._listener != nil:
            #     var oldRel *Id
            #     if old_archetype.HasRelationComponent:
            #         oldRel = &old_archetype.RelationComponent

            #     var oldIds []Id
            #     if len(old_archetype.node.Ids) > 0:
            #         oldIds = old_archetype.node.Ids

            #     var bits = subscription(false, true, false, len(oldIds) > 0, oldRel != nil, oldRel != nil)
            #     var trigger = self._listener.Subscriptions() & bits
            #     if trigger != 0 && subscribes(trigger, nil, &old_archetype.Mask, self._listener.Components(), oldRel, nil):
            #         var lock = self.lock()
            #         self._listener.Notify(self, EntityEventEntity: entity, Removed: old_archetype.Mask, RemovedIDs: oldIds, OldRelation: oldRel, OldTarget: old_archetype.RelationTarget, EventTypes: bits)
            #         self.unlock(lock)

    @always_inline
    def is_alive(self, entity: Entity) -> Bool:
        """
        Reports whether an [..entity.Entity] is still alive.

        Args:
            entity: The entity to check.

        Returns:
            True if the entity is still alive.
        """
        with Zone(function_name="HostStorage.is_alive(entity: Entity)"):
            return self._entity_pool.is_alive(entity)

    @always_inline
    def assert_alive(self, entity: Entity) raises LarecsError:
        """Ensures that an [..entity.Entity] is still alive.

        Args:
            entity: The entity to validate.

        Raises:
            LarecsError: If the entity does not exist.
        """
        with Zone(function_name="HostStorage.assert_alive(entity: Entity)"):
            if not self.is_alive(entity):
                raise LarecsError(
                    EntityError.non_existent_entity.with_entities(entity)
                )

    @always_inline
    def has[T: ComponentType](self, entity: Entity) raises LarecsError -> Bool:
        """
        Returns whether an [..entity.Entity] has a given component.

        Parameters:
            T: The type of the component. Constraints: Must be in the component manager.

        Args:
            entity: The entity to check.

        Raises:
            LarecsError: If the entity does not exist.

        Returns:
            True if the entity has the component.
        """
        with Zone(
            function_name="HostStorage.has[T: ComponentType](entity: Entity)"
        ):
            Self.component_manager.assert_valid_components[T]()
            self.assert_alive(entity)
            return self._archetypes.unsafe_get(
                index(self._entity_locations[entity.get_id()].archetype_index)
            ).has_components[T]()

    @__unsafe_nested_origins_read_only
    @always_inline
    def get[
        T: ComponentType
    ](mut self, entity: Entity) raises LarecsError -> ref[
        origin_of(
            self._archetypes.unsafe_get(
                self._entity_locations[entity.get_id()].archetype_index
            )
        )
    ] T:
        """Returns a reference to the given component of an [..entity.Entity].

        Parameters:
            T: The type of the component. Constraints: Must be in the component manager.

        Args:
            entity: The entity whose component to access.

        Raises:
            LarecsError: If the entity is not alive or does not have the component.

        Returns:
            A mutable reference to the component value. Access to a registered
            policy input conservatively invalidates this entity even when
            the reference is used only to read. Do not retain it across maintenance.
        """
        Self.component_manager.assert_valid_components[T]()
        self.assert_alive(entity)
        var entity_loc = self._entity_locations[entity.get_id()]

        with Zone(
            function_name="HostStorage.get[T: ComponentType](entity: Entity)"
        ):
            if not self._archetypes.unsafe_get(
                entity_loc.archetype_index
            ).has_components[T]():
                raise LarecsError(
                    ComponentError.missing_components_on_assert.with_components(
                        BitMask(Self.component_manager.get_id[T]())
                    )
                )

            self._mark_row_layout_write[T](entity)
            return self._archetypes.unsafe_get(
                entity_loc.archetype_index
            ).get_component[T](entity_loc.entity_index)

    @always_inline
    def set[
        T: ComponentType
    ](mut self, entity: Entity, var component: T) raises LarecsError:
        """
        Overwrites a component for an [..entity.Entity], using the given content.

        Parameters:
            T:         The type of the component. Constraints: Must be in the component manager.

        Args:
            entity:    The entity to modify.
            component: The new component.

        Raises:
            Error: If the [..entity.Entity] does not exist.
        """
        with Zone(
            function_name=(
                "HostStorage.set[T: ComponentType](entity: Entity, var"
                " component: T)"
            )
        ):
            Self.component_manager.assert_valid_components[T]()
            self.assert_alive(entity)
            var entity_loc = self._entity_locations[entity.get_id()]
            self._archetypes.unsafe_get(
                entity_loc.archetype_index
            ).set_components[T](entity_loc.entity_index, component^)
            self._mark_row_layout_write[T](entity)

    @always_inline
    def set[
        *Ts: ComponentType
    ](mut self, entity: Entity, var *components: *Ts) raises LarecsError:
        """
        Overwrites components for an [..entity.Entity] using the given content.

        Parameters:
            Ts:        The types of the components. Constraints: Must be in the component manager and contain no duplicates.

        Args:
            entity:    The entity to modify.
            components: The new components.

        Raises:
            Error: If the entity does not exist.
            Error: If the entity does not have one of the components.
        """
        with Zone(
            function_name=(
                "HostStorage.set[*Ts: ComponentType](entity: Entity, var"
                " *components: *Ts)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            self.assert_alive(entity)
            var entity_loc = self._entity_locations[entity.get_id()]
            self._archetypes.unsafe_get(
                entity_loc.archetype_index
            ).set_components[*Ts](entity_loc.entity_index, *components^)
            self._mark_row_layout_write[*Ts](entity)

    def add[
        *Ts: ComponentType
    ](mut self, entity: Entity, var *add_components: *Ts) raises LarecsError:
        """
        Adds components to an [..entity.Entity].

        Parameters:
            Ts: The types of the components to add.

        Args:
            entity:         The entity to modify.
            add_components: The components to add.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be added because they are already present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "HostStorage.add[*Ts: ComponentType](entity: Entity, var"
                " *add_components: *Ts)"
            )
        ):
            self._remove_and_add(entity, *add_components^)

    def add[
        *Ts: ComponentType
    ](mut self, var *add_components: *Ts, entity: Entity) raises LarecsError:
        """
        Adds components to an [..entity.Entity].

        Parameters:
            Ts: The types of the components to add.

        Args:
            add_components: The components to add.
            entity:         The entity to modify.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be added because they are already present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "HostStorage.add[*Ts: ComponentType](var *add_components: *Ts,"
                " entity: Entity)"
            )
        ):
            self._remove_and_add(entity, *add_components^)

    def add[
        *Ts: ComponentType
    ](
        mut self,
        filter: BitMaskFilter[_],
        var *add_components: *Ts,
        out iterator: Self.Iterator[
            origin_of(self._archetypes),
            origin_of(self._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """
        Adds components to multiple [..entity.Entity Entities] at once that are matched by the [..filter.BitMaskFilter].
        The provided filter must ensure that matching entities do not already have one or more of the
        components to add.

        **Example:**

        ```mojo {doctest="add_query_comps" global=true}
        from larecs import World, Components

        @fieldwise_init
        struct Position(Copyable, Movable):
            var x: Float64
            var y: Float64

        @fieldwise_init
        struct Velocity(Copyable, Movable):
            var x: Float64
            var y: Float64

        world = World[Position, Velocity]()
        _ = world.storage.add_entities(Position(0, 0), count=100)

        for entity in world.storage.add[
            Velocity,
            filter=Components.read_write[Position].exclude[Velocity](),
        ](
            Velocity(0.5, -0.5),
        ):
            velocity = entity.unsafe_get[Velocity]()
            position = entity.unsafe_get[Position]()
            entity.set[Position](Position(position.x + velocity.x, position.y + velocity.y))
            entity.set[Velocity](Velocity(velocity.x - 0.05, velocity.y - 0.05))
        ```

        Parameters:
            Ts: The types of the components to add. Constraints: Must be in the component manager and contain no duplicates.

        Args:
            filter: The filter specifying which entities to modify. The filter must explicitly exclude existing entities
                that already have some of the components to add.
            add_components: The components to add.

        Raises:
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
            Error: when called with a filter that could match existing entities that already have at least one of the
                components to add.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """
        with Zone(
            function_name=(
                "HostStorage.add[has_exclude_mask: Bool, *Ts:"
                " ComponentType](filter: BitMaskFilter, var *add_components:"
                " *Ts, out iterator: Self.Iterator)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            return self._batch_remove_and_add(
                filter,
                *add_components^,
            )

    @always_inline
    def add[
        *Ts: ComponentType,
        filter: Filter,
    ](
        mut self,
        var *add_components: *Ts,
        out iterator: Self.Iterator[
            origin_of(self._archetypes),
            origin_of(self._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """Adds components to all entities matching a compile-time filter.

        Parameters:
            Ts: The types of the components to add.
            filter: The compile-time filter specifying which entities to
                modify.

        Args:
            add_components: The component values to add.

        Raises:
            LarecsError: If the storage is locked or the filter can match an
                entity already carrying an added component.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """
        with Zone(
            function_name=(
                "HostStorage.add[*Ts: ComponentType, filter: Filter](var"
                " *add_components: *Ts, out iterator: Self.Iterator)"
            )
        ):
            return self.add(Self.filter[filter](), *add_components^)

    def remove[*Ts: ComponentType](mut self, entity: Entity) raises LarecsError:
        """
        Removes components from an [..entity.Entity].

        Parameters:
            Ts: The types of the components to remove.

        Args:
            entity: The entity to modify.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "HostStorage.remove[*Ts: ComponentType](entity: Entity)"
            )
        ):
            Self.component_manager.assert_unique_components[*Ts]()

            self._remove_and_add[
                rem_size=len(Ts),
                remove_ids=Self._optional_component_ids[*Ts],
            ](
                entity,
            )

    def remove[
        *Ts: ComponentType
    ](
        mut self,
        filter: BitMaskFilter[_],
        out iterator: Self.Iterator[
            origin_of(self._archetypes),
            origin_of(self._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """
        Removes components from entities matched by the [..filter.BitMaskFilter] at once.
        The filter must ensure that matching entities have all of the components that should get removed.

        Example:

        ```mojo {doctest="remove_query_comps" global=true}
        from larecs import World, Components

        @fieldwise_init
        struct Position(Copyable, Movable):
            var x: Float64
            var y: Float64

        @fieldwise_init
        struct Velocity(Copyable, Movable):
            var x: Float64
            var y: Float64

        world = World[Position, Velocity]()
        _ = world.storage.add_entities(Position(0, 0), Velocity(1, 0), count=100)

        for entity in world.storage.remove[
            Velocity, filter=Components.read_write[Position, Velocity]()
        ]():
            position = entity.unsafe_get[Position]()
        ```

        Parameters:
            Ts: The types of the components to remove. Constraints: Must be in the component manager and contain no duplicates.

        Args:
            filter: The filter to determine which entities to modify.

        Raises:
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
            Error: when called with a filter that could match entities that don't have all of the components to remove.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """

        with Zone(
            function_name=(
                "HostStorage.remove[*Ts: ComponentType](filter: BitMaskFilter,"
                " out iterator: Self.Iterator)"
            )
        ):
            # Note:
            #     This operation can never map multiple archetypes onto one, due to the requirement that components to remove
            #     must be already present on archetypes matched by the filter. Therefore, we can apply the transformation to
            #     each matching archetype individually, without checking for edge cases where multiple archetypes get merged
            #     into one.  This also enables potential parallelization optimizations.
            Self.component_manager.assert_unique_components[*Ts]()
            Self.component_manager.assert_valid_components[*Ts]()

            return self._batch_remove_and_add[
                rem_size=len(Ts),
                remove_ids=Self._optional_component_ids[*Ts],
            ](filter)

    @always_inline
    def remove[
        *Ts: ComponentType,
        filter: Filter,
    ](
        mut self,
        out iterator: Self.Iterator[
            origin_of(self._archetypes),
            origin_of(self._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """Removes components from entities matching a compile-time filter.

        Parameters:
            Ts: The types of the components to remove.
            filter: The compile-time filter specifying which entities to
                modify.

        Raises:
            LarecsError: If the storage is locked or the filter can match an
                entity missing a removed component.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """
        with Zone(
            function_name=(
                "HostStorage.remove[*Ts: ComponentType, filter: Filter](out"
                " iterator: Self.Iterator)"
            )
        ):
            return self.remove[*Ts](Self.filter[filter]())

    @always_inline
    def replace[
        *Ts: ComponentType
    ](mut self) -> Replacer[
        origin_of(self),
        len(Ts),
        *Self.ComponentTypes,
        remove_ids=Self.component_manager.get_id_arr[*Ts](),
    ]:
        """
        Returns a [..host_storage.Replacer] for removing and adding components to an [..entity.Entity] in one go.

        Use as `world.replace[Comp1, Comp2]().by(comp3, comp4, comp5, entity=entity)`.

        The number of removed components does not need to match the number of added components.

        Parameters:
            Ts: The types of the components to remove.

        Returns:
            A [..host_storage.Replacer] configured to remove the given component types.
        """
        with Zone(function_name="HostStorage.replace[*Ts: ComponentType]()"):
            Self.component_manager.assert_unique_components[*Ts]()

            return {Pointer(to=self)}

    @always_inline
    def _remove_and_add[
        *Ts: ComponentType,
        rem_size: Int = 0,
        remove_ids: Array[ComponentId, rem_size] = Array[ComponentId, rem_size](
            fill=_INVALID_COMPONENT_ID
        ),
    ](mut self, entity: Entity, var *add_components: *Ts) raises LarecsError:
        """
        Adds and removes components to an [..entity.Entity].

        Parameters:
            Ts:          The types of the components to add. Constraints: Must be in the component manager and contain no duplicates.
            rem_size:    The number of components to remove.
            remove_ids:     The IDs of the components to remove.

        Args:
            entity:         The entity to modify.
            add_components: The components to add.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be added because they are already present.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "HostStorage._remove_and_add[*Ts: ComponentType, rem_size: Int,"
                " remove_ids: Array[ComponentId, rem_size]](entity:"
                " Entity, var *add_components: *Ts)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            comptime add_size = len(Ts)
            comptime add_ids = Self.component_manager.get_id_arr[*Ts]()

            self._assert_unlocked()
            self.invalidate_row_layout()
            self.assert_alive(entity)

            # Reserve space for the possibility that a new archetype gets created
            # This ensure that no further allocations can happen in this function and
            # therefore all pointers to the current memory space stay valid!
            self._archetypes.reserve(len(self._archetypes) + 1)

            var entity_loc = self._entity_locations[entity.get_id()]

            var old_archetype_idx = entity_loc.archetype_index
            ref old_archetype_before = self._archetypes.unsafe_get(
                old_archetype_idx
            )
            var old_archetype_mask = old_archetype_before.get_mask()

            var migration = _ComponentMigration(
                old_archetype_mask,
                BitMask(materialize[remove_ids]()),
                BitMask(materialize[add_ids]()),
            )
            comptime if rem_size:
                if migration.missing != BitMask():
                    raise LarecsError(
                        ComponentError.missing_components_on_remove.with_components(
                            migration.missing
                        )
                    )
            comptime if add_size:
                if migration.overlap != BitMask():
                    raise LarecsError(
                        ComponentError.existing_components_on_add.with_components(
                            migration.overlap
                        )
                    )

            comptime if not add_size and not rem_size:
                return
            comptime component_ids = concatenate_arrays(remove_ids, add_ids)

            var index_in_old_archetype = entity_loc.entity_index
            var new_archetype_idx = self._get_archetype_index(
                materialize[component_ids](),
                old_archetype_before.get_node_index(),
            )
            ref old_archetype = self._archetypes.unsafe_get(old_archetype_idx)

            # Removing and re-adding the same component set keeps the entity
            # in its current archetype. These rows are initialized, so replace
            # their values in place rather than appending and moving onto self.
            if (
                old_archetype.get_node_index()
                == self._archetypes[new_archetype_idx].get_node_index()
            ):
                old_archetype.set_components[*Ts](
                    index_in_old_archetype, *add_components^
                )
                return

            self._migrate_entity(
                entity, new_archetype_idx, migration, *add_components^
            )

    @always_inline
    def _migrate_entity[
        *Ts: ComponentType
    ](
        mut self,
        entity: Entity,
        new_archetype_idx: Int,
        migration: _ComponentMigration,
        var *add_components: *Ts,
    ) raises LarecsError:
        """Moves one entity's row into another store and installs new values.

        Parameters:
            Ts: Component types to initialize in the destination row.

        Args:
            entity: A live entity stored outside the destination.
            new_archetype_idx: Index of the existing destination store.
            migration: Which source values to retain, destroy, or replace.
            add_components: Values for the added and replaced components.

        Raises:
            LarecsError: If the destination lacks one of `Ts`.
        """
        var entity_loc = self._entity_locations[entity.get_id()]
        ref old_archetype = self._archetypes.unsafe_get(
            entity_loc.archetype_index
        )
        ref new_archetype = self._archetypes.unsafe_get(new_archetype_idx)
        var index_in_new_archetype = new_archetype.add_entity(entity)

        # Move component data from old archetype to new archetype.
        # `index_in_new_archetype` is a row that `add_entity` just
        # appended, so it holds uninitialized memory and must be
        # initialized rather than assigned.
        new_archetype._storage.unsafe_move_shared_components_from(
            index_in_new_archetype,
            Pointer(to=old_archetype._storage).as_unsafe_any_origin(),
            1,
            entity_loc.entity_index,
            excluded_components=migration.removed | migration.replaced,
        )

        new_archetype.init_components[*Ts](
            index_in_new_archetype, *add_components^
        )

        # Only retained values were moved; removed/replaced values are
        # still initialized and must be destroyed during swap removal.
        var swapped = (
            old_archetype.unsafe_remove_after_moving_shared_components(
                entity_loc.entity_index, migration.retained
            )
        )
        if swapped:
            var swap_entity = old_archetype.get_entity(entity_loc.entity_index)
            self._entity_locations[
                swap_entity.get_id()
            ].entity_index = entity_loc.entity_index

        self._entity_locations[entity.get_id()] = EntityLocation(
            index_in_new_archetype, new_archetype_idx
        )

    def _set_or_add[
        *Ts: ComponentType
    ](mut self, entity: Entity, var *components: *Ts) raises LarecsError:
        """Overwrites an entity's present components and adds the missing ones.

        Parameters:
            Ts: The types of the components. Constraints: Must be in the
                component manager and contain no duplicates.

        Args:
            entity: The entity to modify.
            components: The component values.

        Raises:
            LarecsError: If the storage is locked or the entity is not alive.
        """
        with Zone(
            function_name=(
                "HostStorage._set_or_add[*Ts: ComponentType](entity: Entity,"
                " var *components: *Ts)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            self._assert_unlocked()
            self.assert_alive(entity)

            comptime if len(Ts):
                comptime ids = Self.component_manager.get_id_arr[*Ts]()
                var entity_loc = self._entity_locations[entity.get_id()]
                ref archetype = self._archetypes.unsafe_get(
                    entity_loc.archetype_index
                )
                var mask = BitMask(materialize[ids]())
                var migration = _ComponentMigration(
                    archetype.get_mask(), mask, mask
                )

                # Without new components the row stays in its current store,
                # which may be a cluster store sharing the logical node.
                if migration.added == BitMask():
                    archetype.set_components[*Ts](
                        entity_loc.entity_index, *components^
                    )
                    self._mark_row_layout_write[*Ts](entity)
                    return

                var old_node_index = archetype.get_node_index()
                self.invalidate_row_layout()
                var new_archetype_idx = self._get_union_archetype_index(
                    materialize[ids](), old_node_index
                )
                self._migrate_entity(
                    entity, new_archetype_idx, migration, *components^
                )

    @always_inline
    def _assert_selection_authorized(
        self, manager_address: Int, lock: Int
    ) raises LarecsError:
        """Validates a selection's narrow structural-mutation authority.

        Args:
            manager_address: Address of the lock manager owned by the selection.
            lock: The selection's active lock bit.

        Raises:
            LarecsError: If the manager identity differs or another lock exists.
        """
        if manager_address != Int(
            Pointer(to=self._locks)
        ) or not self._locks.owns_only(lock):
            raise LarecsError(WorldError.world_is_locked)

    def _remove_and_add_authorized[
        *Ts: ComponentType,
        rem_size: Int = 0,
        remove_ids: Array[ComponentId, rem_size] = Array[ComponentId, rem_size](
            fill=_INVALID_COMPONENT_ID
        ),
    ](
        mut self,
        entity: Entity,
        manager_address: Int,
        lock: Int,
        *add_components: *Ts,
    ) raises LarecsError -> EntityLocation:
        """Mutates one entity under a selection-owned structural lock.

        Parameters:
            Ts: Component types to add or replace.
            rem_size: Number of component types to remove.
            remove_ids: Component IDs to remove.

        Args:
            entity: The selected entity to mutate.
            manager_address: Address of the owning selection's lock manager.
            lock: The owning selection's active lock bit.
            add_components: Values to add or replace.

        Raises:
            LarecsError: If authorization is invalid or the entity mutation is
                invalid.

        Returns:
            The entity's exact location after mutation.
        """
        Self.component_manager.assert_valid_components[*Ts]()
        Self.component_manager.assert_unique_components[*Ts]()
        self._assert_selection_authorized(manager_address, lock)
        self.invalidate_row_layout()
        self.assert_alive(entity)

        comptime add_size = len(Ts)
        comptime add_ids = Self.component_manager.get_id_arr[*Ts]()
        comptime ComponentIdsType = Array[ComponentId, add_size + rem_size]
        var runtime_add_ids = materialize[add_ids]()
        var runtime_remove_ids = materialize[remove_ids]()
        var entity_loc = self._entity_locations[entity.get_id()]
        var old_archetype_idx = entity_loc.archetype_index
        var old_mask = self._archetypes[old_archetype_idx].get_mask().copy()
        var migration = _ComponentMigration(
            old_mask, BitMask(runtime_remove_ids), BitMask(runtime_add_ids)
        )

        comptime if rem_size:
            var remove_mask = BitMask(runtime_remove_ids)
            if not old_mask.contains(remove_mask):
                raise LarecsError(
                    ComponentError.missing_components_on_remove.with_components(
                        remove_mask & ~old_mask
                    )
                )

        comptime if add_size:
            var compare_mask = old_mask.copy()
            comptime if rem_size:
                compare_mask.set(runtime_remove_ids, False)
            var add_mask = BitMask(runtime_add_ids)
            if compare_mask.contains_any(add_mask):
                raise LarecsError(
                    ComponentError.existing_components_on_add.with_components(
                        compare_mask & add_mask
                    )
                )

        comptime if add_size + rem_size == 0:
            return entity_loc

        var component_ids: ComponentIdsType
        comptime if add_size and rem_size:
            comptime concatenated = concatenate_arrays(remove_ids, add_ids)
            component_ids = materialize[concatenated]()
        elif Bool(add_size):
            component_ids = rebind_var[ComponentIdsType](runtime_add_ids^)
        else:
            component_ids = rebind_var[ComponentIdsType](runtime_remove_ids^)

        var old_node_index = self._archetypes[
            old_archetype_idx
        ].get_node_index()
        var new_archetype_idx = self._get_archetype_index(
            component_ids, old_node_index
        )

        if (
            old_node_index
            == self._archetypes[new_archetype_idx].get_node_index()
        ):
            ref archetype = self._archetypes.unsafe_get(old_archetype_idx)
            comptime for i in range(add_size):
                comptime T = Ts[i]
                archetype.set_components[T](
                    entity_loc.entity_index, add_components[i].copy()
                )
            return entity_loc

        ref old_archetype = self._archetypes.unsafe_get(old_archetype_idx)
        ref new_archetype = self._archetypes.unsafe_get(new_archetype_idx)
        var new_row = new_archetype.add_entity(entity)
        new_archetype._storage.unsafe_move_shared_components_from(
            new_row,
            Pointer(to=old_archetype._storage).as_unsafe_any_origin(),
            1,
            entity_loc.entity_index,
            excluded_components=migration.removed | migration.replaced,
        )
        comptime for i in range(add_size):
            comptime T = Ts[i]
            new_archetype.init_components[T](new_row, add_components[i].copy())

        var swapped = (
            old_archetype.unsafe_remove_after_moving_shared_components(
                entity_loc.entity_index, migration.retained
            )
        )
        if swapped:
            var swapped_entity = old_archetype.get_entity(
                entity_loc.entity_index
            )
            self._entity_locations[
                swapped_entity.get_id()
            ].entity_index = entity_loc.entity_index

        var result = EntityLocation(new_row, new_archetype_idx)
        self._entity_locations[entity.get_id()] = result
        return result

    def _validate_entity_ranges(
        self, ranges: List[EntityRange]
    ) raises LarecsError:
        """Checks that ranges are in bounds and do not overlap.

        Allocates only if the ranges are not ordered by archetype and row.

        Args:
            ranges: Row ranges to validate against the current archetypes.

        Raises:
            LarecsError: If a range is out of bounds or overlaps another range.
        """
        var ordered = True
        for index in range(len(ranges)):
            var rows = ranges[index]
            if (
                rows.archetype_index < 0
                or rows.archetype_index >= len(self._archetypes)
                or rows.first_row < 0
                or rows.row_count < 0
                or rows.row_count
                > len(self._archetypes[rows.archetype_index]) - rows.first_row
            ):
                raise Error("Entity range is outside its archetype")
            if index > 0:
                ordered &= not _reaches_into(ranges[index - 1], rows)
        if ordered:
            return

        var sorted_ranges = ranges.copy()
        _sort_entity_ranges(sorted_ranges)
        for index in range(1, len(sorted_ranges)):
            if _reaches_into(sorted_ranges[index - 1], sorted_ranges[index]):
                raise Error("Entity ranges overlap")

    @always_inline
    def _is_matching_range[
        has_exclude_mask: Bool, //
    ](
        self,
        filter: BitMaskFilter[is_excluding=has_exclude_mask],
        rows: EntityRange,
    ) -> Bool:
        """Checks whether an operation on a filter visits a range.

        Parameters:
            has_exclude_mask: Whether ``filter`` has an exclusion mask.

        Args:
            filter: The mask the archetype must match.
            rows: A range within its archetype.

        Returns:
            Whether the range has rows and its archetype matches.
        """
        return rows.row_count > 0 and filter.matches(
            self._archetypes.unsafe_get(rows.archetype_index).get_mask()
        )

    @always_inline
    def _is_matching_range[filter: Filter](self, rows: EntityRange) -> Bool:
        """Checks whether a kernel run visits a range.

        Keeps the mask a compile-time value, which small runs depend on.

        Parameters:
            filter: The compile-time filter the archetype must match.

        Args:
            rows: A range within its archetype.

        Returns:
            Whether the range has rows and its archetype matches.
        """
        comptime bitmask_filter = filter.get_bitmask_filter[
            *Self.ComponentTypes
        ]()
        return self._is_matching_range(bitmask_filter, rows)

    @always_inline
    def _all_rows(self, archetype_index: Int) -> EntityRange:
        """Returns the range of all rows of one archetype.

        Args:
            archetype_index: The index of an existing archetype.

        Returns:
            The range, which is empty if the archetype has no rows.
        """
        return EntityRange(
            archetype_index,
            0,
            len(self._archetypes.unsafe_get(archetype_index)),
        )

    def _matching_ranges[
        has_exclude_mask: Bool, //
    ](self, filter: BitMaskFilter[is_excluding=has_exclude_mask]) -> List[
        EntityRange
    ]:
        """Returns all rows of every nonempty archetype matching a filter.

        Parameters:
            has_exclude_mask: Whether ``filter`` has an exclusion mask.

        Args:
            filter: The mask archetypes must match.

        Returns:
            One range per matching archetype, in archetype order.
        """
        var matching = List[EntityRange]()
        for index in range(len(self._archetypes)):
            var rows = self._all_rows(index)
            if self._is_matching_range(filter, rows):
                matching.append(rows)
        return matching^

    def _matching_ranges[
        has_exclude_mask: Bool, //
    ](
        self,
        filter: BitMaskFilter[is_excluding=has_exclude_mask],
        ranges: List[EntityRange],
    ) raises LarecsError -> List[EntityRange]:
        """Returns the nonempty saved ranges whose archetype matches a filter.

        Validates every range, including those that do not match.

        Parameters:
            has_exclude_mask: Whether ``filter`` has an exclusion mask.

        Args:
            filter: The mask archetypes must match.
            ranges: Saved row ranges, such as those of a batch.

        Raises:
            LarecsError: If a range is out of bounds or overlaps another range.

        Returns:
            The matching ranges in the order they were saved.
        """
        self._validate_entity_ranges(ranges)
        var matching = List[EntityRange](capacity=len(ranges))
        for rows in ranges:
            if self._is_matching_range(filter, rows):
                matching.append(rows)
        return matching^

    def _batch_remove_and_add_ranges[
        *Ts: ComponentType,
        rem_size: Int = 0,
        remove_ids: Array[ComponentId, rem_size] = Array[ComponentId, rem_size](
            fill=_INVALID_COMPONENT_ID
        ),
        has_exclude_mask: Bool = False,
    ](
        mut self,
        ranges: List[EntityRange],
        filter: BitMaskFilter[is_excluding=has_exclude_mask],
        manager_address: Int,
        lock: Int,
        *add_components: *Ts,
        out result_ranges: List[EntityRange],
    ) raises LarecsError:
        """Mutates the exact selected rows matching an operation filter.

        Predictable authorization, bounds, overlap, and component-validity
        failures are checked before any row changes. After preflight, component
        copies are non-raising; allocation failure remains the only practical
        non-transactional failure.

        Parameters:
            Ts: Component types to add or replace.
            rem_size: Number of component types to remove.
            remove_ids: Component IDs to remove.
            has_exclude_mask: Whether ``filter`` has an exclusion mask.

        Args:
            ranges: Exact source ranges owned by the selection.
            filter: Additional operation filter intersected with ``ranges``.
            manager_address: Address of the owning selection's lock manager.
            lock: The owning selection's active lock bit.
            add_components: Values to add or replace.

        Raises:
            LarecsError: If authorization, ranges, or component requests are
                invalid.

        Returns:
            Coalesced exact post-mutation ranges containing only changed rows.
        """
        Self.component_manager.assert_valid_components[*Ts]()
        Self.component_manager.assert_unique_components[*Ts]()
        self._assert_selection_authorized(manager_address, lock)
        self.invalidate_row_layout()
        result_ranges = List[EntityRange]()

        comptime add_size = len(Ts)
        comptime if add_size + rem_size == 0:
            return

        var entities = List[Entity]()
        var runtime_add_ids = materialize[
            Self.component_manager.get_id_arr[*Ts]()
        ]()
        var runtime_remove_ids = materialize[remove_ids]()
        var add_mask = BitMask(runtime_add_ids)
        var remove_mask = BitMask(runtime_remove_ids)

        var ordered_ranges = ranges.copy()
        _sort_entity_ranges(ordered_ranges)
        for selected_range in self._matching_ranges(filter, ordered_ranges):
            ref archetype = self._archetypes.unsafe_get(
                selected_range.archetype_index
            )
            var archetype_mask = archetype.get_mask().copy()
            comptime if rem_size:
                if not archetype_mask.contains(remove_mask):
                    raise LarecsError(
                        ComponentError.missing_components_on_remove.with_components(
                            remove_mask & ~archetype_mask
                        )
                    )
            comptime if add_size:
                var compare_mask = archetype_mask.copy()
                comptime if rem_size:
                    compare_mask.set(runtime_remove_ids, False)
                if compare_mask.contains_any(add_mask):
                    raise LarecsError(
                        ComponentError.existing_components_on_add.with_components(
                            compare_mask & add_mask
                        )
                    )

            for row in range(
                selected_range.first_row,
                selected_range.first_row + selected_range.row_count,
            ):
                entities.append(archetype.get_entity(row))

        self._archetypes.reserve(len(self._archetypes) + len(entities))
        for entity in entities:
            _ = self._remove_and_add_authorized[
                *Ts, rem_size=rem_size, remove_ids=remove_ids
            ](
                entity,
                manager_address,
                lock,
                *add_components,
            )

        var locations = List[EntityRange](capacity=len(entities))
        for entity in entities:
            var location = self._entity_locations[entity.get_id()]
            locations.append(
                EntityRange(location.archetype_index, location.entity_index, 1)
            )

        # Stable ordering is not promised, but sorting locations makes exact
        # adjacent rows cheap to coalesce into a compact range list.
        _sort_entity_ranges(locations)

        for location in locations:
            if len(result_ranges) > 0:
                ref last = result_ranges[len(result_ranges) - 1]
                if (
                    last.archetype_index == location.archetype_index
                    and last.first_row + last.row_count == location.first_row
                ):
                    last.row_count += 1
                    continue
            result_ranges.append(location)

    @always_inline
    def _batch_remove_and_add[
        *Ts: ComponentType,
        rem_size: Int = 0,
        remove_ids: Array[ComponentId, rem_size] = Array[ComponentId, rem_size](
            fill=_INVALID_COMPONENT_ID
        ),
        has_exclude_mask: Bool = False,
    ](
        mut self,
        filter: BitMaskFilter[is_excluding=has_exclude_mask],
        var *add_components: *Ts,
        out iterator: Self.Iterator[
            origin_of(self._archetypes),
            origin_of(self._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """
        Adds and removes components to multiple [..entity.Entity Entities] matched by the [..filter.BitMaskFilter].

        Parameters:
            Ts:                 The types of the components to add. Constraints: Must be in the component manager and contain no duplicates.
            rem_size:           The number of components to remove.
            remove_ids:         The IDs of the components to remove.
            has_exclude_mask:   Whether the query has a without mask.

        Args:
            filter:          The filter to determine which entities to modify.
            add_components: The components to add.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.

        Raises:
            LarecsError: when called with a filter that could match existing entities that already have at least one of the
                components to add.
            LarecsError: when called with a filter that could match entities that don't have all of the components to remove.
            LarecsError: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "HostStorage._batch_remove_and_add[*Ts: ComponentType,"
                " rem_size: Int, remove_ids: Array[ComponentId, rem_size],"
                " has_exclude_mask: Bool](filter: BitMaskFilter, var"
                " *add_components: *Ts, out iterator: Self.Iterator)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            comptime add_size = len(Ts)
            comptime add_ids = Self.component_manager.get_id_arr[*Ts]()

            # Note:
            #    This operation can never map multiple archetypes onto one, due to the requirement that components to add
            #    must be excluded in the query. Therefore, we can apply the transformation to each matching archetype
            #    individually without checking for edge cases where multiple archetypes get merged into one.
            #    This also enables potential parallelization optimizations.

            var add_mask = BitMask(materialize[add_ids]())
            var remove_mask = BitMask(materialize[remove_ids]())
            var filter_migration = _ComponentMigration(
                filter.include_mask, remove_mask, add_mask
            )

            comptime if add_size:
                # If the filter could match archetypes that already have at least one of the components, raise an error
                # FIXME: When https://github.com/modular/modular/issues/5347 is fixed, we can use short-circuiting here.

                var strict_check_needed: Bool

                comptime if has_exclude_mask:
                    strict_check_needed = not filter.exclude_mask[].contains(
                        add_mask
                    )
                else:
                    strict_check_needed = True

                if strict_check_needed:
                    for archetype in self._get_archetype_iterator(
                        filter.include_mask, filter.exclude_mask
                    ):
                        var migration = _ComponentMigration(
                            archetype.get_mask(), remove_mask, add_mask
                        )
                        if archetype and migration.overlap != BitMask():
                            raise LarecsError(
                                ComponentError.existing_components_on_add_query.with_components(
                                    migration.overlap
                                )
                            )

            comptime if rem_size:
                # If the filter could match archetypes that don't have all of the components, raise an error
                if filter_migration.missing != BitMask():
                    raise LarecsError(
                        ComponentError.missing_components_on_remove_query.with_components(
                            filter_migration.missing
                        )
                    )

                comptime if has_exclude_mask:
                    if filter.exclude_mask[].contains_any(remove_mask):
                        raise LarecsError(
                            ComponentError.missing_components_on_remove_query.with_components(
                                filter.exclude_mask[] & remove_mask
                            )
                        )

            comptime component_ids = concatenate_arrays(remove_ids, add_ids)
            comptime if not add_size and not rem_size:
                # Nothing to do. Just return empty iterator.
                try:
                    iterator = {
                        Self.ArchetypeIterator(
                            Pointer(to=self._archetypes), List[Int]()
                        ),
                        Pointer(to=self._locks),
                        List[EntityRange](),
                    }
                except _:
                    raise LarecsError(WorldError.out_of_locks)
                return

            self._assert_unlocked()
            self.invalidate_row_layout()

            comptime _2kb_of_UInt_or_Int = (1024 * 2) // size_of[UInt]()
            var changed_ranges = List[EntityRange](
                capacity=min(len(self._archetypes), _2kb_of_UInt_or_Int)
            )
            var changed_archetype_idcs = List[Int](
                capacity=min(len(self._archetypes), _2kb_of_UInt_or_Int)
            )

            # Search for the archetypes that match the filter
            with self._locked():
                for ref old_archetype1 in self._get_archetype_iterator(
                    filter.include_mask, filter.exclude_mask
                ):
                    # Two cases per matching archetype A:
                    # 1. If an archetype B with the new component combination exists, move entities from A to B
                    #    and insert new component data for moved entities.
                    # 2. If an archetype with the new component combination does not exist yet,
                    #    create new archetype B = A.different_by(component_ids) and move entities and component data from A to B.
                    var old_node_index = old_archetype1.get_node_index()
                    var old_archetype_idx = self._entity_locations[
                        old_archetype1.get_entity(0).get_id()
                    ].archetype_index
                    var new_archetype_idx = self._get_archetype_index(
                        materialize[component_ids](), old_node_index
                    )

                    # We need to update the pointer to the old archetype, because the `self._archetypes` list may have been
                    # resized during the call to `_get_archetype_index`.
                    ref old_archetype = self._archetypes.unsafe_get(
                        index(old_archetype_idx)
                    )

                    ref new_archetype = self._archetypes.unsafe_get(
                        new_archetype_idx
                    )

                    # TODO: Optimization: If `new_archetype` is empty we can just shallow-copy the _ComponentTable of `old_archetype` to `new_archetype` and reinit `old_archetype`.

                    var migration = _ComponentMigration(
                        old_archetype.get_mask(), remove_mask, add_mask
                    )
                    var old_archetype_size = len(old_archetype)
                    if old_node_index == new_archetype.get_node_index():
                        changed_ranges.append(
                            EntityRange(
                                old_archetype_idx, 0, old_archetype_size
                            )
                        )
                        changed_archetype_idcs.append(old_archetype_idx)

                        # The archetype did not change, so these rows
                        # already hold valid values that must be destroyed
                        # before assigning the new ones.
                        comptime for i in range(add_size):
                            comptime T = Ts[i]
                            old_archetype.set_component_range[T](
                                0,
                                old_archetype_size,
                                add_components[i].copy(),
                            )
                        continue

                    var arch_start_idx = self._migrate_all_rows(
                        old_archetype_idx, new_archetype_idx, migration
                    )
                    # The moved rows hold uninitialized memory for the new
                    # components, so they must be initialized, not assigned.
                    ref destination = self._archetypes.unsafe_get(
                        new_archetype_idx
                    )
                    comptime for i in range(add_size):
                        comptime T = Ts[i]
                        destination.init_component_range[T](
                            arch_start_idx,
                            old_archetype_size,
                            add_components[i],
                        )
                    if new_archetype_idx not in changed_archetype_idcs:
                        changed_ranges.append(
                            EntityRange(
                                new_archetype_idx,
                                arch_start_idx,
                                old_archetype_size,
                            )
                        )
                        changed_archetype_idcs.append(new_archetype_idx)
                    else:
                        # Physical cluster stores can share one logical source
                        # node and append into the same destination store.
                        for range_index in range(len(changed_archetype_idcs)):
                            if (
                                changed_archetype_idcs[range_index]
                                == new_archetype_idx
                            ):
                                changed_ranges[
                                    range_index
                                ].row_count += old_archetype_size
                                break

            # Return iterator to iterate over the changed entities.
            try:
                iterator = {
                    Self.ArchetypeIterator(
                        Pointer(to=self._archetypes), changed_archetype_idcs^
                    ),
                    Pointer(to=self._locks),
                    changed_ranges^,
                }
            except _:
                raise LarecsError(WorldError.out_of_locks)

    @always_inline
    def _migrate_all_rows(
        mut self,
        old_archetype_idx: Int,
        new_archetype_idx: Int,
        migration: _ComponentMigration,
    ) -> Int:
        """Appends all rows of one store to another and repairs locations.

        The added and replaced columns of the appended rows stay uninitialized.
        The caller must initialize them before any other storage operation.

        Args:
            old_archetype_idx: Index of the source store, left empty.
            new_archetype_idx: Index of a different, existing destination.
            migration: Which source values to retain, destroy, or replace.

        Returns:
            The destination row of the first moved entity.
        """
        ref old_archetype = self._archetypes.unsafe_get(old_archetype_idx)
        ref new_archetype = self._archetypes.unsafe_get(new_archetype_idx)
        var count = len(old_archetype)
        var start = new_archetype.unsafe_move_all_from_archetype(
            Pointer(to=old_archetype).as_unsafe_any_origin(),
            excluded_components=migration.removed | migration.replaced,
        )

        for row in range(start, start + count):
            self._entity_locations[
                new_archetype.get_entity(row).get_id()
            ] = EntityLocation(row, new_archetype_idx)
        return start

    def _batch_set_or_add[
        *Ts: ComponentType,
        has_exclude_mask: Bool = False,
    ](
        mut self,
        filter: BitMaskFilter[is_excluding=has_exclude_mask],
        manager_address: Int,
        lock: Int,
        *components: *Ts,
        out changed_ranges: List[EntityRange],
    ) raises LarecsError:
        """Upserts components on every entity matched by a filter.

        Unlike the batch add, remove, and replace operations, several source
        archetypes can share one destination: `{A}` and `{A, B}` both become
        `{A, B}` when upserting `B`.

        Parameters:
            Ts: The types of the components. Constraints: Must be in the
                component manager and contain no duplicates.
            has_exclude_mask: Whether `filter` has an exclusion mask.

        Args:
            filter: The filter selecting the entities to modify.
            manager_address: Address of the owning batch's lock manager.
            lock: The owning batch's active lock bit.
            components: Component values copied into every matched row.

        Raises:
            LarecsError: If `lock` is not the storage's only structural lock.

        Returns:
            One range per destination store, covering exactly the matched
            entities, or no range when `Ts` is empty.
        """
        with Zone(
            function_name=(
                "HostStorage._batch_set_or_add[*Ts: ComponentType,"
                " has_exclude_mask: Bool](filter: BitMaskFilter, *components:"
                " *Ts)"
            )
        ):
            Self.component_manager.assert_valid_components[*Ts]()
            Self.component_manager.assert_unique_components[*Ts]()

            self._assert_selection_authorized(manager_address, lock)
            changed_ranges = List[EntityRange]()

            comptime if len(Ts):
                comptime ids = Self.component_manager.get_id_arr[*Ts]()
                var mask = BitMask(materialize[ids]())
                var staying = List[Int]()
                var moving = List[Int]()
                for rows in self._matching_ranges(filter):
                    var index = rows.archetype_index
                    if (
                        self._archetypes.unsafe_get(index)
                        .get_mask()
                        .contains(mask)
                    ):
                        staying.append(index)
                    else:
                        moving.append(index)

                # Moved rows need a full rebuild. Without any, marking the
                # overwritten rows is enough.
                if len(moving) > 0:
                    self.invalidate_row_layout()

                # Overwrite the stores that keep their rows before any rows
                # arrive in them, so that no entity is counted twice.
                for index in staying:
                    ref archetype = self._archetypes.unsafe_get(index)
                    comptime for i in range(len(Ts)):
                        comptime T = Ts[i]
                        archetype.set_component_range[T](
                            0, len(archetype), components[i]
                        )
                    changed_ranges.append(EntityRange(index, 0, len(archetype)))
                    if self._row_layout_enabled and not self._row_layout_full:
                        for row in range(len(archetype)):
                            self._mark_row_layout_write[*Ts](
                                self._archetypes[index].get_entity(row)
                            )

                # A destination has all of `Ts`, so it is never in `moving`.
                for old_archetype_idx in moving:
                    var new_archetype_idx = self._get_union_archetype_index(
                        materialize[ids](),
                        self._archetypes[old_archetype_idx].get_node_index(),
                    )
                    var migration = _ComponentMigration(
                        self._archetypes[old_archetype_idx].get_mask(),
                        mask,
                        mask,
                    )
                    var count = len(self._archetypes[old_archetype_idx])
                    var start = self._migrate_all_rows(
                        old_archetype_idx, new_archetype_idx, migration
                    )
                    ref destination = self._archetypes.unsafe_get(
                        new_archetype_idx
                    )
                    comptime for i in range(len(Ts)):
                        comptime T = Ts[i]
                        destination.init_component_range[T](
                            start, count, components[i]
                        )

                    # Rows arrive at the end of a destination, so they extend
                    # an existing range for it.
                    var merged = False
                    for ref changed in changed_ranges:
                        if changed.archetype_index == new_archetype_idx:
                            changed.row_count += count
                            merged = True
                            break
                    if not merged:
                        changed_ranges.append(
                            EntityRange(new_archetype_idx, start, count)
                        )

                _sort_entity_ranges(changed_ranges)

    def _reorder_archetype_rows(
        mut self, archetype_index: Int, source_rows: List[Int]
    ) raises LarecsError:
        """Reorders one archetype and repairs its entity-to-row mapping.

        Internal foundation for explicit row layout maintenance. Component masks,
        graph nodes, entity generations, and membership remain unchanged.

        Args:
            archetype_index: Index of the archetype to reorder.
            source_rows: Old row index for each destination row.

        Raises:
            LarecsError: If storage is locked, the archetype index is invalid,
                or the permutation is invalid. No rows move on these errors.
        """
        self._assert_unlocked()
        if archetype_index < 0 or archetype_index >= len(self._archetypes):
            raise Error("Row permutation archetype index is out of bounds")
        ref archetype = self._archetypes[archetype_index]
        archetype._reorder_rows(source_rows)
        for row in range(len(archetype)):
            self._entity_locations[
                archetype.get_entity(row).get_id()
            ].entity_index = row

    @always_inline
    def _assert_unlocked(self) raises LarecsError:
        """
        Checks if the world is locked, and raises if so.

        Raises:
            Error: If the world is locked.
        """
        with Zone(function_name="HostStorage._assert_unlocked()"):
            if self.is_locked():
                raise LarecsError(WorldError.world_is_locked)

    def _get_archetype_iterator[
        has_exclude_mask: Bool = False
    ](
        ref self,
        include_mask: BitMask,
        exclude_mask: StaticOptional[BitMask, has_exclude_mask] = None,
        out iterator: Self.ArchetypeIterator[
            origin_of(self._archetypes), has_exclude_mask
        ],
    ):
        """
        Creates an iterator over all archetypes that are matched by the filter.

        Returns:
            An iterator over all archetypes that are matched by the filter.
        """
        with Zone(
            function_name=(
                "HostStorage._get_archetype_iterator[has_exclude_mask_mask:"
                " Bool](include_mask: BitMask, exclude_mask:"
                " StaticOptional[BitMask, has_exclude_mask], out iterator:"
                " Self.ArchetypeIterator)"
            )
        ):
            iterator = Self.ArchetypeIterator(
                Pointer(to=self._archetypes),
                BitMaskFilter(
                    include_mask,
                    exclude_mask.copy(),
                ),
            )

    @always_inline
    def is_locked(self, out result: Bool):
        """
        Returns whether the world is locked by any [.HostStorage.query queries].

        Returns:
            True if the world is currently locked.
        """
        with Zone(function_name="HostStorage.is_locked(out result: Bool)"):
            return self._locks.is_locked()

    @always_inline
    def _lock(mut self, out lock: Int) raises LarecsError:
        """
        Locks the world and gets the lock bit for later unlocking.

        Returns:
            The lock bit for later unlocking.

        Raises:
            LarecsError: when the world is already locked by the maximum number of locks (256 in the current implementation).
        """
        with Zone(function_name="HostStorage._lock(out lock: Int)"):
            try:
                return self._locks.lock()
            except:
                raise LarecsError(WorldError.out_of_locks)

    @always_inline
    def _unlock(mut self, lock: Int):
        """
        Unlocks the given lock bit.

        Args:
            lock: The lock bit to unlock.
        """
        with Zone(function_name="HostStorage._unlock(lock: Int)"):
            try:
                self._locks.unlock(lock)
            except e:
                # This should crash the program because an unexpected internal error occurred
                assert False, "unlock failed: " + String(e)

    @always_inline
    def _locked(
        mut self,
    ) -> LockedContext[origin_of(self._locks)]:
        """
        Returns a context manager that unlocks the world when it goes out of scope.

        Returns:
            A context manager that unlocks the world when it goes out of scope.
        """
        with Zone(function_name="HostStorage._locked()"):
            return LockedContext(Pointer(to=self._locks))


@fieldwise_init
struct LockedContext[origin: MutOrigin](ImplicitlyCopyable):
    """
    A context manager for locking and unlocking the world.

    Parameters:
        origin: The origin of the LockManager to handle.
    """

    var _locks: Pointer[LockManager, Self.origin]
    """Pointer to the lock manager controlled by this context."""
    var _lock: Int
    """The lock bit acquired by this context."""

    @always_inline
    def __init__(out self, locks: Pointer[LockManager, Self.origin]):
        """
        Initializes the LockedContext.

        Args:
            locks: The LockManager to handle.
        """
        with Zone(
            function_name="LockedContext.__init__(locks: Pointer[LockManager])"
        ):
            self._locks = locks
            self._lock = 0

    @always_inline
    def __enter__(mut self) raises LarecsError -> Self:
        """
        Locks the world.

        Returns:
            The LockedContext.

        Raises:
            LarecsError: If the number of locks exceeds 256.
        """
        with Zone(function_name="LockedContext.__enter__()"):
            try:
                self._lock = self._locks[].lock()
            except:
                raise LarecsError(WorldError.out_of_locks)

            return self

    @always_inline
    def __exit__(mut self):
        """
        Unlocks the world.
        """
        with Zone(function_name="LockedContext.__exit__()"):
            try:
                self._locks[].unlock(self._lock)
            except e:
                assert (
                    False
                ), "An unexpected internal error occurred: " + String(e)


@fieldwise_init
struct Replacer[
    storage_origin: MutOrigin,
    size: Int,
    *ComponentTypes: ComponentType,
    remove_ids: Array[ComponentId, size],
]:
    """
    Replacer is a helper struct for removing and adding components to an [..entity.Entity].

    It stores the components to remove and allows adding new components
    in one go.

    Parameters:
        storage_origin: The mutable origin of the world.
        size: The number of components to remove.
        ComponentTypes: The types of the components.
        remove_ids: The IDs of the components to remove.
    """

    comptime HostStorage = HostStorage[*Self.ComponentTypes]
    """The HostStorage type modified by this replacer."""

    var _storage: Pointer[Self.HostStorage, Self.storage_origin]
    """Pointer to the storage modified by this replacer."""

    def by(self, entity: Entity) raises LarecsError:
        """
        Removes components from an [..entity.Entity].

        Args:
            entity: The entity to modify.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(function_name="Replacer.by(entity: Entity)"):
            self._storage[]._remove_and_add[
                rem_size=Self.size,
                remove_ids=Self.remove_ids,
            ](entity)

    def by[
        T: ComponentType
    ](self, var component: T, *, entity: Entity) raises LarecsError:
        """
        Removes components from and adds one component to an [..entity.Entity].

        Parameters:
            T: The type of the component to add.

        Args:
            component: The component to add.
            entity:    The entity to modify.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be added because they are already present.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "Replacer.by[T: ComponentType](var component: T, entity:"
                " Entity)"
            )
        ):
            self._storage[]._remove_and_add[
                T,
                rem_size=Self.size,
                remove_ids=Self.remove_ids,
            ](entity, component^)

    def by[
        *AddTs: ComponentType
    ](self, var *components: *AddTs, entity: Entity) raises LarecsError:
        """
        Removes and adds the components to an [..entity.Entity].

        Parameters:
            AddTs: The types of the components to add.

        Args:
            components: The components to add.
            entity:     The entity to modify.

        Raises:
            Error: when called for a removed (and potentially recycled) entity.
            Error: when called with components that can't be added because they are already present.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.
        """
        with Zone(
            function_name=(
                "Replacer.by[*AddTs: ComponentType](var *components: *AddTs,"
                " entity: Entity)"
            )
        ):
            self._storage[]._remove_and_add[
                *AddTs,
                rem_size=Self.size,
                remove_ids=Self.remove_ids,
            ](entity, *components^)

    def by[
        *AddTs: ComponentType,
    ](
        self,
        filter: BitMaskFilter[_],
        var *components: *AddTs,
        out iterator: Self.HostStorage.Iterator[
            origin_of(self._storage[]._archetypes),
            origin_of(self._storage[]._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """
        Removes and adds the components to multiple [..entity.Entity Entities] matched by the [..filter.BitMaskFilter].

        Parameters:
            AddTs: The types of the components to add.

        Args:
            filter:     The filter to determine which entities to modify.
            components: The components to add.

        Raises:
            Error: when called with components that can't be added because they are already present.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """
        with Zone(
            function_name=(
                "Replacer.by[*AddTs: ComponentType](filter: BitMaskFilter, var"
                " *components: *AddTs, out iterator: Self.HostStorage.Iterator)"
            )
        ):
            return self.by(
                *components^,
                filter=filter,
            )

    def by[
        *AddTs: ComponentType
    ](
        self,
        var *components: *AddTs,
        filter: BitMaskFilter[_],
        out iterator: Self.HostStorage.Iterator[
            origin_of(self._storage[]._archetypes),
            origin_of(self._storage[]._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """
        Removes and adds the components to multiple [..entity.Entity Entities] matched by the [..filter.BitMaskFilter].

        Parameters:
            AddTs: The types of the components to add.

        Args:
            components: The components to add.
            filter:     The filter to determine which entities to modify.

        Raises:
            Error: when called with components that can't be added because they are already present.
            Error: when called with components that can't be removed because they are not present.
            Error: when called on a locked world. Do not use during [.HostStorage.query] iteration.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """

        with Zone(
            function_name=(
                "Replacer.by[*AddTs: ComponentType, has_exclude_mask: Bool](var"
                " *components: *AddTs, query: QueryInfo, out iterator:"
                " Self.HostStorage.Iterator)"
            )
        ):
            return self._storage[]._batch_remove_and_add[
                rem_size=Self.size,
                remove_ids=Self.remove_ids,
            ](
                filter,
                *components^,
            )

    @always_inline
    def by[
        *AddTs: ComponentType,
        filter: Filter,
    ](
        self,
        var *components: *AddTs,
        out iterator: Self.HostStorage.Iterator[
            origin_of(self._storage[]._archetypes),
            origin_of(self._storage[]._locks),
            has_ranges=True,
        ],
    ) raises LarecsError:
        """Replaces components on entities matching a compile-time filter.

        Parameters:
            AddTs: The types of the components to add.
            filter: The compile-time filter specifying which entities to
                modify.

        Args:
            components: The component values to add.

        Raises:
            LarecsError: If the storage is locked or the filter does not
                satisfy the component replacement constraints.

        Returns:
            A `LockedEntityRange` over exactly the modified entity rows.
        """
        with Zone(
            function_name=(
                "Replacer.by[*AddTs: ComponentType, filter: Filter](var"
                " *components: *AddTs, out iterator:"
                " Self.HostStorage.Iterator)"
            )
        ):
            return self.by(
                *components^,
                filter=Self.HostStorage.filter[filter](),
            )
