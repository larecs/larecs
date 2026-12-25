+++
type = "docs"
title = "Maintain particle locality"
weight = 8
+++

Keep particles of the same grid cell next to each other in memory. You can also
select exactly the particles of one cell. If a measurement shows that a pass
reads nearby particles together and suffers from scattered rows, use this
approach. Grouping changes only where rows live, so entity handles and component
values stay the same. It does not find exact neighbors.

Start with [Update entities with systems and kernels](../systems_kernels) and
[Change entity structure](../structural_changes).

## Classify particles by grid cell

A row layout policy maps each matching entity to a `UInt64` key. Entities with
equal keys form a *cluster*. The policy on this page uses each particle's grid
cell as the key. A non-spatial key, such as a material ID, works the same way.

The example program uses the [portable particle
model](../execution_backends#the-portable-particle-model) and an `Int32` marker
for particles that should not be grouped, as in [](#lst-spatial-model).

:::listing[The portable particle model with a marker component]{#lst-spatial-model}
{{< example file="particles/spatial.mojo" region="model" >}}
:::

[](#lst-grid-policy) defines the grid cell policy.

:::listing[A row layout policy keyed by grid cell]{#lst-grid-policy}
{{< example file="particles/spatial.mojo" region="classifier" >}}
:::

`spatial_filter` decides which entities Larecs classifies: those with a
`Position` and no `Int32` marker. `Grid` implements
{{< api RowLayoutPolicy >}}. Its `Accessor` must use exactly that filter, with
read-only access.

{{< api grid_cell >}} rounds a coordinate down to its cell, so `-0.1` with cell
width 1 lies in cell -1. {{< api morton_key_3d >}} combines
the cell coordinates into one key, and the planar simulation leaves z at 0. Both
functions raise for coordinates outside their documented bounds instead of
clamping.

Use a deterministic `row_layout_key` so cached keys stay valid until an input
changes. The accessor borrows the row for that call. A world holds one policy.

## Maintain placement after movement

Movement and maintenance stay separate steps: [](#lst-spatial-move) moves the
particles, and the system in [](#lst-spatial-system) maintains placement
afterwards.

:::listing[The movement kernel]{#lst-spatial-move}
{{< example file="particles/spatial.mojo" region="kernel" >}}
:::

:::listing[A system that moves particles and then maintains placement]{#lst-spatial-system}
{{< example file="particles/spatial.mojo" region="system" >}}
:::

`move` declares `Position` writable, so Larecs marks every classified particle
that it visits as *dirty*: its key may be out of date. Positions change
immediately, but rows move only when you call
{{< api World.maintain_row_layout >}}. Then Larecs classifies each dirty
particle once, using its final position, and moves rows to match the new keys.
Kernels and systems never run maintenance by themselves.

Maintenance moves rows, so the world must be unlocked. End every query and
batch first, because even empty or exhausted ones hold a structural lock.
Discard component references before maintenance, and look components up again by
entity handle afterwards.

## Choose a placement policy

Set `mode` on the policy to fix its layout when you register it with
{{< api World.register_row_layout >}}. Registration prepares the policy, and
maintenance applies it. [](#lst-registration) uses the same key in both modes.

:::listing[Register the policy in ordering and grouping mode]{#lst-registration}
{{< example file="particles/spatial.mojo" region="registration" >}}
:::

[](#tbl-layout-modes) shows where maintenance places rows in each mode.

:::table[Row placement in each layout mode]{#tbl-layout-modes}
| Policy | Placement after maintenance |
| --- | --- |
| `RowLayoutMode.ORDERING` | Larecs sorts the classified rows of each physical store by key, so equal keys become contiguous. The order of equal keys is unspecified. |
| `RowLayoutMode.GROUPING` | Each cluster of each logical archetype gets its own physical store, a *partition*, which starts with room for one row and doubles as it fills. |
:::

![Row ordering groups entities with equal keys in one store; partitions move a staged entity into its growable cluster store while keeping the other cluster separate.](/images/spatial-placement.svg)

*The same logical archetype can use either layout mode.*

Letters label entities, and colors and key labels mark clusters. All components
and the entity ID of a row move together. In grouping mode, a new particle, or
one whose components changed, waits in a *staging store*. That physical store
holds rows that the next maintenance pass will place. Queries and kernels still
visit staged rows.

## Select one cluster

Grouping mode can select exactly the particles with one key, as in
[](#lst-cluster).

:::listing[Select the particles of one cluster]{#lst-cluster}
{{< example file="particles/spatial.mojo" region="cluster" >}}
:::

{{< api World.select_cluster >}} returns an `EntityBatch` and requires grouping
mode and clean maintenance. The first call raises because the newly added
`staged` particle has not moved into its cluster store yet.

The batch contains `walker` and `staged`, which share key `(0, 0)` but belong
to different logical archetypes. Only `walker` has a `Velocity`, so only
`walker` matches `move`.

The batch's membership stays fixed until you release the batch, even after
`walker` moves to another cell.

The batch matches the key exactly, not a radius, and adjacent keys need not be
adjacent cells. For exact neighbors, check the actual distances in the cells
that you need, or build a separate spatial index.

The driver in [](#lst-spatial-check) checks the grid bounds and both policies.

:::listing[Check the grid bounds and both policies]{#lst-spatial-check}
{{< example file="particles/spatial.mojo" region="check" >}}
:::

Run the program from the repository root with the command in
[](#lst-run-spatial).

:::listing[Run the program from the repository root]{#lst-run-spatial}
```sh
pixi run mojo run -I src examples/particles/spatial.mojo
```
:::

The PASS line means that both policies placed and selected the particles as
expected on the host.

## Variations

### Choose a maintenance cadence

A pass with no dirty particles returns without touching rows. Otherwise, the
pass classifies only the dirty particles, but it still copies one key per entity
slot and scans store metadata. It also moves every row whose placement changes,
with all of its components. Structural changes make the next pass reclassify
every particle. Maintaining every few steps instead of every step trades
placement accuracy for fewer row moves. Measure complete steps to choose, and
compare the locality-sensitive pass on its own as well.

### Report writes that Larecs cannot see

Larecs marks particles dirty when you write positions through `set`, a mutable
`get`, or a kernel that declares the write. To look at positions without marking
them, use `read` or read-only queries. After a write through a raw pointer,
call `world.storage.mark_row_layout_dirty(entity)` for each changed particle, or
{{< api World.invalidate_row_layout >}} to reclassify everything.

### Move particles on a device

Device movement marks the same particles dirty when it copies `Position` back.
Maintenance and classification still run on the host afterwards.

## Failures and limits

[](#tbl-locality-failures) lists the common failures and their fixes.

:::table[Spatial locality failures]{#tbl-locality-failures}
| Failure | Cause and fix |
| --- | --- |
| `maintain_row_layout` or `select_cluster` raises a locked-world error | A query, batch, or storage range is still alive, possibly an empty one. End it first. |
| `Cluster selection requires clean row layout maintenance` | Particles are dirty or staged. Release old batches, call `maintain_row_layout`, then select again. |
| `Cluster selection requires a GROUPING row layout policy` | Use a policy with `mode = RowLayoutMode.GROUPING`. |
| `grid_cell` or `morton_key_3d` raises | A coordinate is not finite, the cell width is not positive, or a cell lies outside the supported range. Change the cell width or the key encoding. |
| `maintain_row_layout` raises a policy error | Larecs keeps the previous rows, keys, and dirty marks. Fix the input and call `maintain_row_layout` again. |
| Particles stay in old clusters after raw writes | Larecs could not see the write. Mark the particles dirty or invalidate, then maintain. |
:::

## Complete program

[](#lst-spatial-program) is the complete program.

:::listing[The complete spatial locality program]{#lst-spatial-program}
{{< example file="particles/spatial.mojo" full=true >}}
:::

## Next steps

- [Run kernels on threads and devices](../execution_backends) moves particles
  on a device before maintenance.
