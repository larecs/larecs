"""Opt-in host row layout policies and explicit row maintenance."""

from std.hashlib import Hasher

from .component import ComponentType
from .entity import Entity, EntityAccessor, EntityLocation
from .error import LarecsError
from .filter import Filter, BitMaskFilter
from .host_storage import HostStorage
from .unsafe_box import UnsafeBox


@fieldwise_init
struct _PartitionId(Equatable, Hashable, ImplicitlyCopyable):
    """A cluster beneath one component-defined transition-graph node."""

    var node: Int
    var key: UInt64

    def __eq__(self, other: Self) -> Bool:
        """Compare both parts of a partition identity.

        Args:
            other: Identity to compare.

        Returns:
            Whether both the logical archetype and cluster key match.
        """
        return self.node == other.node and self.key == other.key

    def __hash__[H: Hasher](self, mut hasher: H):
        """Hash both parts without collapsing distinct logical archetypes.

        Parameters:
            H: Hash implementation.

        Args:
            hasher: Accumulator receiving the node and cluster key.
        """
        self.node.__hash__(hasher)
        self.key.__hash__(hasher)


struct RowLayoutMode(Equatable, TrivialRegisterPassable):
    """How a row layout policy arranges rows by key.

    Policies declare their mode as the compile-time member `mode`. `ORDERING`
    and `GROUPING` are the only modes.
    """

    var _grouping: Bool
    """Discriminator; compare modes with `==` rather than reading it."""

    comptime ORDERING = Self(_grouping=False)
    """Order rows by ascending key within the archetype's existing store."""
    comptime GROUPING = Self(_grouping=True)
    """Keep one growable store per cluster. Stores have no global key order
    or allocation-adjacency guarantee."""

    def __init__(out self, *, _grouping: Bool):
        """Create one of the named modes; use `ORDERING` or `GROUPING`.

        Args:
            _grouping: Whether this is the grouping mode.
        """
        self._grouping = _grouping

    def __eq__(self, other: Self) -> Bool:
        """Compare two modes.

        Args:
            other: Mode to compare.

        Returns:
            Whether both modes are the same.
        """
        return self._grouping == other._grouping


trait RowLayoutPolicy(Copyable, Deinitable):
    """Read-only row layout policy with owned, copyable configuration.

    The key can be derived from any declared components, for example a grid
    cell or a material ID. Implementations must be deterministic for unchanged
    declared components and configuration, must not mutate the world, and must
    not retain accessors or component references. Equal UInt64 keys identify
    one cluster. Reusable policies may expose `mode` as a struct parameter
    and default it to `RowLayoutMode.ORDERING`.
    """

    comptime mode: RowLayoutMode
    """Layout mode applied when the policy is registered."""

    comptime Accessor: Copyable
    """EntityAccessor specialized for the registration filter."""

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Computes the entity's cluster identity and ordering key.

        Args:
            entity: Borrowed component view, valid only during this call.

        Raises:
            Error: If the key cannot be computed; no rows move during key computation.

        Returns:
            The cluster key, ordered numerically rather than by a hash.
        """
        ...


def _sort_row_layout_rows(keys: List[UInt64], mut rows: List[Int]):
    """Sorts destination-to-source rows by key in O(n log n) time.

    Args:
        keys: Cluster keys indexed by original row.
        rows: Row indices to sort; ties currently retain their input order.
    """
    var scratch = rows.copy()
    var width = 1
    while width < len(rows):
        var start = 0
        while start < len(rows):
            var middle = min(start + width, len(rows))
            var end = min(middle + width, len(rows))
            var left = start
            var right = middle
            for destination in range(start, end):
                if right == end or (
                    left < middle and keys[rows[left]] <= keys[rows[right]]
                ):
                    scratch[destination] = rows[left]
                    left += 1
                else:
                    scratch[destination] = rows[right]
                    right += 1
            start = end
        for index in range(len(rows)):
            rows[index] = scratch[index]
        width *= 2


def _maintain_row_layout[
    filter: Filter, C: RowLayoutPolicy, *Ts: ComponentType
](mut storage: HostStorage[*Ts], policy_box: UnsafeBox) raises LarecsError:
    """Computes keys for deferred invalidations before applying typed permutations.

    Parameters:
        filter: Explicit read-only eligibility and access declaration.
        C: Registered policy type, checked by World.register_row_layout.
        Ts: World component types.

    Args:
        storage: Unlocked world storage to maintain.
        policy_box: Owned policy box paired with this function specialization.

    Raises:
        LarecsError: If storage is locked or key computation fails. Policy
            errors preserve all row orders and their original error message.
    """
    comptime assert (
        C.Accessor == EntityAccessor[filter]
    ), "Policy Accessor must match its registration filter"
    storage._assert_unlocked()
    if not storage._row_layout_full and len(storage._row_layout_dirty) == 0:
        return
    # When every allocated identity is marked, contiguous key computation avoids
    # per-dirty-location setup. Holes or excluded identities only delay this
    # conservative optimization; they cannot cause a missed invalidation.
    if len(storage._row_layout_dirty) == len(storage._entity_locations) - 1:
        storage._row_layout_full = True
    var indices = List[Int]()
    var permutations = List[List[Int]]()
    var pending = List[UInt64]()
    if not storage._row_layout_full:
        pending = storage._row_layout_keys.copy()
    pending.resize(len(storage._entity_locations), UInt64(0))
    var affected = Dict[Int, Bool]()
    comptime mask = filter.get_bitmask_filter[*Ts]()
    ref policy = policy_box.unsafe_get[C]()
    # Keep committed keys and invalidations intact until every callback succeeds.
    with storage._locked():
        for index in range(len(storage._archetypes)):
            ref archetype = storage._archetypes[index]
            if (
                len(archetype) == 0
                or not storage._row_layout_full
                or not mask.matches(archetype.get_mask())
            ):
                continue
            var columns = Array[
                Pointer[UInt8, MutUntrackedOrigin], len(filter)
            ](uninitialized=True)
            comptime for column in range(len(filter)):
                comptime T = filter._include.ComponentTypes[column]
                columns[column] = archetype._storage.get_component_ptr[
                    T
                ]().unsafe_bitcast[UInt8]()
            if storage._row_layout_full:
                if not storage._row_layout_grouping:
                    affected[index] = True
                for row in range(len(archetype)):
                    try:
                        pending[
                            Int(archetype.get_entity(row).get_id())
                        ] = policy.row_layout_key(
                            rebind[C.Accessor](
                                EntityAccessor[filter](row, columns.copy())
                            )
                        )
                    except err:
                        raise LarecsError(err^)
        if not storage._row_layout_full:
            for entity in storage._row_layout_dirty:
                if not storage.is_alive(entity):
                    continue
                var location = storage._entity_locations[entity.get_id()]
                ref archetype = storage._archetypes[location.archetype_index]
                if not mask.matches(archetype.get_mask()):
                    continue
                var columns = Array[
                    Pointer[UInt8, MutUntrackedOrigin], len(filter)
                ](uninitialized=True)
                comptime for column in range(len(filter)):
                    comptime T = filter._include.ComponentTypes[column]
                    columns[column] = archetype._storage.get_component_ptr[
                        T
                    ]().unsafe_bitcast[UInt8]()
                try:
                    pending[Int(entity.get_id())] = policy.row_layout_key(
                        rebind[C.Accessor](
                            EntityAccessor[filter](
                                location.entity_index, columns.copy()
                            )
                        )
                    )
                except err:
                    raise LarecsError(err^)
                if not storage._row_layout_grouping:
                    affected[location.archetype_index] = True
        if not storage._row_layout_grouping:
            _prepare_row_layout_permutations(
                storage, affected, pending, indices, permutations
            )
    storage._assert_unlocked()
    if storage._row_layout_grouping:
        _group_row_layout_rows(storage, pending, mask)
    for plan in range(len(indices)):
        storage._reorder_archetype_rows(indices[plan], permutations[plan])
    storage._row_layout_keys = pending^
    if storage._row_layout_full:
        storage._row_layout_marked = List[Bool]()
        storage._row_layout_marked.resize(len(storage._entity_locations), False)
    else:
        for entity in storage._row_layout_dirty:
            storage._row_layout_marked[Int(entity.get_id())] = False
    storage._row_layout_dirty.clear()
    storage._row_layout_full = False


def _prepare_row_layout_permutations[
    *Ts: ComponentType
](
    storage: HostStorage[*Ts],
    affected: Dict[Int, Bool],
    pending: List[UInt64],
    mut indices: List[Int],
    mut permutations: List[List[Int]],
) raises LarecsError:
    """Prepare row reordering without moving live component values.

    Parameters:
        Ts: World component types.

    Args:
        storage: Locked storage.
        affected: Physical stores with updated keys.
        pending: Computed keys by identity.
        indices: Output store indices.
        permutations: Output permutations.

    Raises:
        LarecsError: If component access fails.
    """
    for index in affected:
        ref archetype = storage._archetypes[index]
        var keys = List[UInt64](capacity=len(archetype))
        var ordered = True
        for row in range(len(archetype)):
            var entity = archetype.get_entity(row)
            var key = pending[Int(entity.get_id())]
            if row > 0 and key < keys[row - 1]:
                ordered = False
            keys.append(key)
        if ordered:
            continue
        var rows = List[Int](capacity=len(archetype))
        for row in range(len(archetype)):
            rows.append(row)
        _sort_row_layout_rows(keys, rows)
        indices.append(index)
        permutations.append(rows^)


def _transfer_partition_row[
    *Ts: ComponentType
](mut storage: HostStorage[*Ts], entity: Entity, destination: Int,):
    """Move one initialized row and repair both identities after compaction.

    Parameters:
        Ts: World component types.

    Args:
        storage: Unlocked storage; source and destination have identical masks.
        entity: Live identity to transfer.
        destination: Distinct physical cluster store, grown on demand.
    """
    var location = storage._entity_locations[entity.get_id()]
    ref target = storage._archetypes[destination]
    ref source = storage._archetypes[location.archetype_index]
    debug_assert(
        location.archetype_index != destination,
        "Partition transfer must have distinct stores",
    )
    debug_assert(
        source.get_mask() == target.get_mask(),
        "Partition transfer must preserve component composition",
    )
    # Grow both owners together from one row, preserving small-cluster storage.
    if len(target) == target._storage._capacity:
        target._storage.reserve(max(1, target._storage._capacity * 2))
    target._entities.reserve(target._storage._capacity)
    var row = target.add_entity(entity)
    target._storage.unsafe_move_shared_components_from(
        row,
        Pointer(to=source._storage).as_unsafe_any_origin(),
        1,
        location.entity_index,
    )
    var destination_mask = target.get_mask().copy()
    if source.unsafe_remove_after_moving_shared_components(
        location.entity_index, destination_mask
    ):
        var displaced = source.get_entity(location.entity_index)
        storage._entity_locations[
            displaced.get_id()
        ].entity_index = location.entity_index
    storage._entity_locations[entity.get_id()] = EntityLocation(
        row, destination
    )


def _group_row_layout_rows[
    *Ts: ComponentType
](mut storage: HostStorage[*Ts], keys: List[UInt64], mask: BitMaskFilter,):
    """Place changed identities in one growable store per cluster and reclaim empties.

    Partition directories are rebuilt at active boundaries. Graph values name
    staging stores; cluster stores share their node but never enter the graph.
    Allocation failure is fatal, as for ordinary storage. All policy key computations
    and recoverable validation finish before this non-raising movement phase.

    Parameters:
        Ts: World component types.

    Args:
        storage: Unlocked storage with successfully computed pending keys.
        keys: Final keys indexed by entity identity.
        mask: Policy eligibility filter.
    """
    var stores = Dict[_PartitionId, Int]()
    var candidates = List[Entity]()
    for index in range(len(storage._archetypes)):
        ref block = storage._archetypes[index]
        if block._partition_key:
            var cluster = _PartitionId(
                block.get_node_index(), block._partition_key.value()
            )
            stores[cluster] = index
        if storage._row_layout_full and mask.matches(block.get_mask()):
            for entity in block.get_entities():
                candidates.append(entity)
    if not storage._row_layout_full:
        for entity in storage._row_layout_dirty:
            if storage.is_alive(entity):
                var location = storage._entity_locations[entity.get_id()]
                if mask.matches(
                    storage._archetypes[location.archetype_index].get_mask()
                ):
                    candidates.append(entity)
    for entity in candidates:
        var location = storage._entity_locations[entity.get_id()]
        var source_index = location.archetype_index
        var key = keys[Int(entity.get_id())]
        if storage._archetypes[source_index]._partition_key:
            if storage._archetypes[source_index]._partition_key.value() == key:
                continue
        var node = storage._archetypes[source_index].get_node_index()
        var cluster = _PartitionId(node, key)
        var destination = stores.get(cluster, -1)
        if destination == -1:
            var component_mask = (
                storage._archetypes[source_index].get_mask().copy()
            )
            var fresh = storage.Archetype(node, component_mask, capacity=1)
            fresh._partition_key = key
            if len(storage._row_layout_free_blocks) > 0:
                destination = storage._row_layout_free_blocks.pop()
                storage._archetypes[destination] = fresh^
            else:
                destination = len(storage._archetypes)
                storage._archetypes.append(fresh^)
            storage._stamp_store(destination)
            stores[cluster] = destination
        _transfer_partition_row(storage, entity, destination)
    # Replacing empty storage destroys its allocations, never live values.
    for index in range(len(storage._archetypes)):
        if len(storage._archetypes[index]) != 0:
            continue
        if storage._archetypes[index]._partition_key:
            storage._archetypes[index] = storage.Archetype()
            storage._archetypes[index]._node_index = -1
            storage._stamp_store(index)
            storage._row_layout_free_blocks.append(index)
        elif (
            storage._archetypes[index].get_node_index() >= 0
            and storage._archetypes[index]._storage._capacity > 0
        ):
            var node = storage._archetypes[index].get_node_index()
            var component_mask = storage._archetypes[index].get_mask().copy()
            storage._archetypes[index] = storage.Archetype(
                node, component_mask, capacity=0
            )
            storage._stamp_store(index)
    # Drop trailing tombstones without changing any live or graph-owned index.
    while (
        storage._archetypes[len(storage._archetypes) - 1].get_node_index() == -1
    ):
        _ = storage._archetypes.pop()
    var reusable = List[Int]()
    for index in storage._row_layout_free_blocks:
        if index < len(storage._archetypes):
            reusable.append(index)
    storage._row_layout_free_blocks = reusable^
