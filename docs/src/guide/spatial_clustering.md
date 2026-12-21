+++
type = "docs"
title = "Row layout policies"
weight = 85
+++

A row layout policy places equal-key entities together in memory **within each
component archetype**. The key is any `UInt64` computed from declared
components: a Morton-encoded grid cell for spatial clustering, a material ID for
rendering batches, and so on. It is an opt-in locality optimization. It does not
change entity IDs or query membership and does not provide exact neighbor
queries.

Implement `RowLayoutPolicy`, register one policy with an explicit read-only
filter, then call `world.maintain_row_layout()` when your application wants to
refresh row order. The policy declares its layout `mode` at compile time:
`RowLayoutMode.ORDERING` orders rows by key within the archetype's existing
store, and `RowLayoutMode.GROUPING` keeps one growable store per cluster (see
[Grouping into cluster-local stores](#grouping-into-cluster-local-stores)).
Reusable policies can take the mode as a parameter and default it to `ORDERING`.
Configuration belongs to the policy value; the world owns it and copies it when
the world is copied. Registration does not compute keys or move any rows.

### Morton-grid clustering

```mojo {doctest="spatial" global=true}
from larecs import (
    World,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    grid_cell,
    morton_key_3d,
    ComponentTypes,
)
from larecs.entity import EntityAccessor
from std.testing import assert_equal


@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64


comptime spatial_filter = Components.read[Position]()


@fieldwise_init
struct Grid(RowLayoutPolicy):
    comptime mode = RowLayoutMode.ORDERING
    comptime Accessor = EntityAccessor[spatial_filter]
    var cell_size: Float64

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Computes a planar grid key from declared read-only inputs.

        Args:
            entity: Position accessor valid only during key computation.

        Raises:
            Error: If the coordinates or configured cell size are invalid.

        Returns:
            The collision-free Morton key for the current cell.
        """
        ref position = entity.get[Position]()
        return morton_key_3d(
            grid_cell(position.x, self.cell_size),
            grid_cell(position.y, self.cell_size),
        )


def main() raises:
    """Demonstrates explicit maintenance and stable entity identities.

    Raises:
        Error: If world setup, maintenance, or validation fails.
    """
    var world = World[ComponentTypes[Position]]()
    var a = world.storage.add_entity(Position(12, 0))
    var b = world.storage.add_entity(Position(-1, 0))
    world.register_row_layout[spatial_filter](Grid(cell_size=4))
    world.maintain_row_layout()

    # Entity IDs still find the same component values after row movement.
    assert_equal(world.storage.get[Position](a).x, 12)
    assert_equal(world.storage.get[Position](b).x, -1)
```

### Grouping by material ID

Nothing in the API is spatial. This policy orders rows by a `Material` ID, so a
renderer can draw each material's entities from one contiguous run. The mode is
a struct parameter that defaults to `ORDERING`.

```mojo {doctest="materials" global=true}
from larecs import (
    World,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    ComponentTypes,
)
from larecs.entity import EntityAccessor
from std.testing import assert_equal


@fieldwise_init
struct Material(Copyable, Movable):
    var id: Int


@fieldwise_init
struct ByMaterial[layout_mode: RowLayoutMode = RowLayoutMode.ORDERING](
    RowLayoutPolicy
):
    comptime mode = Self.layout_mode
    comptime Accessor = EntityAccessor[Components.read[Material]()]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Uses the material ID as the cluster key.

        Args:
            entity: Borrowed read-only material accessor.

        Raises:
            Error: The policy interface permits errors; this policy does not
                raise.

        Returns:
            The material ID as an unsigned key.
        """
        return UInt64(entity.get[Material]().id)


def main() raises:
    """Order rows by material and read them back in key order.

    Raises:
        Error: If setup, registration, or maintenance fails.
    """
    var world = World[ComponentTypes[Material]]()
    for id in [2, 0, 1, 0, 2, 1]:
        _ = world.storage.add_entity(Material(id))
    world.register_row_layout[Components.read[Material]()](ByMaterial())
    world.maintain_row_layout()

    var previous = -1
    for entity in world.query[Components.read[Material]()]():
        var id = entity.get[Material]().id
        assert_equal(id >= previous, True)
        previous = id
```

Use `ByMaterial[RowLayoutMode.GROUPING]()` to keep one store per material
instead.

### Filters, determinism, and keys

`Filter.read` permits immutable access. Writable `read_write`/`write` declarations
are rejected at registration, as is an accessor type that does not match the
registration filter. Inclusion, exclusion, and exclusive matching use the same
rules as ordinary queries. Nonmatching archetypes never get keys computed or move.
The first implementation accepts one policy per world; a second registration
raises and leaves the existing policy in place.

The policy must be deterministic for unchanged component inputs and policy
configuration. It must not mutate the world or retain the accessor or component
references. Equal UInt64 keys identify a cluster. In `ORDERING` mode,
ascending numeric key order determines group order. Tie order is not guaranteed. Avoid arbitrary hashes when
you need locality between clusters.

`grid_cell` uses floor, so -0.1 with cell size 1 maps to cell -1. Inputs must be
finite and cell size must be positive. Each resulting cell must lie in
[-1048576, 1048575]. `morton_key_3d` interleaves three biased signed 21-bit cells
without collisions in that range; its default z=0 supports planar grids.
Out-of-range coordinates raise rather than wrapping or merging cells. Use a
custom UInt64 encoding if your application's bounds differ.

Each explicit maintenance pass computes keys for **distinct dirty eligible entities**
once using their final component values. Repeated writes deduplicate, and a clean
pass returns without scanning rows. Registration and structural mutations (creation,
deletion, add/remove/replace, and batch/selection changes) request a full rebuild.
When every allocated ID is dirty, maintenance uses contiguous full key computation.
Only affected eligible archetypes have their cached keys checked and reordered;
unchanged entities can still move to restore contiguous groups.

Mutable `storage.get[T](entity)` access marks policy inputs even when used
only to read. Prefer read-only queries for observation. Setters mark overlapping
inputs, as does `set_or_add` when it moves no entity; a `set_or_add` that adds a
component requests a full rebuild. Host kernels conservatively mark their matching declared writable ranges,
including exact selected ranges. Read-only declarations and unrelated component
writes do not invalidate policy inputs. Device writable copy-back marks the same
host identities; key computation remains on the host.

Raw pointers and low-level archetype access bypass tracking. After such writes,
call `world.storage.mark_row_layout_dirty(entity)` for each affected live identity,
or `world.invalidate_row_layout()` (also available on storage) for a full rebuild.
External changes to otherwise owned policy configuration require full invalidation.
These calls only invalidate; they do not require an unlocked world or move rows.
Do not retain component references across maintenance, including clean passes.

Maintenance prepares all keys (and reordering permutations in `ORDERING` mode) before moving rows,
so a policy error leaves row order and committed keys unchanged, retains
pending invalidations for retry, and preserves the original
error message. Movement uses typed component lifecycle operations, including for
heap-backed columns the policy does not read. Fatal allocation or lifecycle
failures do not provide rollback.

Maintenance requires an unlocked world. Release live queries and batches
first, and do not keep component references across the call. In a system, use
`context.maintain_row_layout()` after releasing its batches. Writes,
entity changes, kernel completion, and system completion never invoke maintenance
automatically. Device copy-back updates current host values; the next explicit pass
computes keys for invalidated identities from those values, and subsequent host/device kernels see the new row order.

Choose a cadence by measuring your workload. Wide archetypes move more bytes,
and mobile entities may require frequent refreshes. Nearby entities in different
archetypes remain in separate storage. Neighbor search still needs cell
enumeration or an index and distance checks. The dirty-maintenance benchmark compares
updates, tracking, key computation, sorting, movement, and location repair against
explicit full rebuilds; it does not establish a spatial workload speedup.


## Grouping into cluster-local stores

Choose grouping by declaring `comptime mode = RowLayoutMode.GROUPING` on the
policy when your workload benefits from moving rows between persistent clusters
rather than reordering entire archetypes:

```mojo {doctest="partitions" global=true}
from larecs import (
    World,
    Components,
    RowLayoutPolicy,
    RowLayoutMode,
    ComponentTypes,
)
from larecs.entity import EntityAccessor
from std.testing import assert_equal


@fieldwise_init
struct Cells(RowLayoutPolicy):
    comptime mode = RowLayoutMode.GROUPING
    comptime Accessor = EntityAccessor[Components.read[Int]()]

    def row_layout_key(self, entity: Self.Accessor) raises -> UInt64:
        """Use the nonnegative integer input as the exact cluster key.

        Args:
            entity: Borrowed read-only policy input.

        Raises:
            Error: The policy interface permits errors.

        Returns:
            The application cluster identity.
        """
        return UInt64(entity.get[Int]())


def main() raises:
    """Maintain clusters and acquire exact cluster membership.

    Raises:
        Error: If registration, maintenance, or selection fails.
    """
    var world = World[ComponentTypes[Int]]()
    _ = world.storage.add_entity(7)
    _ = world.storage.add_entity(9)
    world.register_row_layout[Components.read[Int]()](Cells())
    world.maintain_row_layout()
    var selected = world.select_cluster[Components.read[Int]()](UInt64(7))
    assert_equal(len(selected), 1)
    selected^.release()
```

Component composition still defines the logical archetype. Each cluster beneath
it owns exactly one dense SoA store. Capacity starts at one row and doubles
on demand without a fixed row limit. Policy configuration (for example,
cell width) controls cluster population; there is no separate chunk-size option.
Separate clusters need not occupy nearby allocations, and partition traversal is not sorted by key.

Creation and component transitions stage rows without computing keys.
The next explicit maintenance boundary computes keys for pending inputs and transfers
rows into their clusters. Same-composition replacement stays in its physical
store until placement is refreshed. Source swap-removal repairs locations.
Growing a destination moves its existing column values into larger contiguous allocations. The boundary releases empty
cluster/staging row allocations; nonempty stores retain their grown capacity.
Queries and ordinary host/device execution traverse every matching physical store,
including staged rows. Device calls pack those ranges and scatter writable spans
back under the existing transfer and synchronization rules.

`world.select_cluster[filter](key)` and the corresponding accessor method capture **exact maintained cluster
membership**, intersected with the component filter across logical archetypes
and their cluster stores. Pending maintenance is an error: finish maintenance
before capturing membership. The result has the same lock, in-place mutation, scoped lifetime,
and reusable kernel calls as other batches. It retains its membership after
component writes and holds its lock even when empty. Release it before
maintenance.

Grouping is opt-in and `ORDERING` remains the default for reusable policies. Measure the
[paired partition benchmark](benchmarks.md#partitioned-storage-comparison)
against your entity counts, cell occupancy, component widths, and maintenance
cadence. Many sparse cells can cost much more metadata and allocations, and
ordinary scans pay traversal/binding cost per cluster store. Active maintenance
still copies identity-capacity keys and rebuilds a temporary cluster directory; cluster
selection currently scans store metadata. Empty interior slots and directory
capacity retain high-water metadata. Structural-heavy frames still compute all keys. See [decision 0014](../../adr/0014-growable-cluster-stores.md)
for guarantees and limits, and
[decision 0028](../../adr/0028-row-layout-policies.md) for the policy API.
