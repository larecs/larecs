---
id: "0028"
title: "Row layout policies with compile-time layout modes"
status: accepted
status_notes: Implemented as a breaking rename; maintenance semantics are unchanged.
---

# Decision 0028: Row layout policies with compile-time layout modes

## Context

Decisions 0010, 0012, and 0014 introduced `SpatialClassifier`, a runtime
`partitioned` flag on `World.register_spatial_classifier`, and
`maintain_spatial`, `invalidate_spatial`, and `mark_spatial_dirty`. The key is
any `UInt64` computed from declared components, so grouping rows by a material
ID works exactly like grouping them by grid cell. The spatial names suggested
that the feature required spatial data, and the layout mode was a runtime
argument although a policy's intent never changes after construction.

## Decision

Replace `SpatialClassifier` with `RowLayoutPolicy`. A policy computes its key
with `row_layout_key(entity)` and declares a compile-time member
`mode: RowLayoutMode`.

- `RowLayoutMode.ORDERING` orders rows by ascending key within the archetype's
  existing store.
- `RowLayoutMode.GROUPING` keeps one growable store per cluster, as in
  decision 0014.

These two named values are the only modes.

Reusable policies expose the mode as a struct parameter and default it to
`ORDERING`. `World.register_row_layout[filter](policy)` reads the mode from the
policy; the `partitioned` argument is removed. The `spatial` maintenance names
are replaced and removed without deprecated aliases:

| Method                  | Available on                |
| ----------------------- | --------------------------- |
| `maintain_row_layout`   | `World`, `WorldAccessor`    |
| `invalidate_row_layout` | `World`, `HostStorage`      |
| `mark_row_layout_dirty` | `HostStorage`               |

`select_cluster`, `grid_cell`, and `morton_key_3d` keep their names and
behavior; the grid helpers remain in the `spatial` module and the policy lives
in `row_layout`.

Explicit maintenance, dirty tracking, conservative invalidation, locking,
failure and retry behavior, and cluster selection requirements stay as
recorded in decisions 0009, 0012, and 0014. Cluster selection on a world
registered with an `ORDERING` policy still raises.

## Rationale

A compile-time mode lets one policy type document and fix how its rows are laid
out, removes a boolean that every call site had to pair with the right policy,
and lets reusable policies be written once for both modes. The generic names
describe what the feature does for non-spatial keys without changing any
behavior. The library is pre-1.0, so a clean rename costs less than carrying
aliases.

## Consequences

Callers must rename the trait, the registration, and the maintenance calls, add
a `mode` member to each policy, and replace `partitioned=True` with a policy
whose `mode` is `GROUPING`. A world's mode is fixed by its policy type;
switching modes means registering a different policy type in a new world.
Decisions 0010, 0012, 0013, 0014, and 0026 keep their historical API names.

## Evidence

- [Policy, mode, and maintenance](../../src/larecs/row_layout.mojo) and
  [registration](../../src/larecs/world.mojo).
- [Material-ID grouping in both modes](../../test/row_layout_test.mojo) and the
  existing [ordering](../../test/spatial_test.mojo) and
  [grouping](../../test/partitioned_spatial_test.mojo) suites under the new names.
- [Compile-time registration checks](../../test/compile/spatial_filters/read_only_pass.mojo).
- [Guide with Morton-grid and material-ID examples](../src/guide/spatial_clustering.md).
