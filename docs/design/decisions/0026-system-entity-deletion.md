---
id: "0026"
title: "Entity deletion and spatial maintenance through system APIs"
status: superseded by 0027
---

# Decision 0026: Entity deletion and spatial maintenance through system APIs

## Context

[Decision 0001](0001-locked-entity-selections.md) introduced exact-range
selections for running kernels on newly created or modified rows and excluded
entity deletion from selections. Systems also need to delete entities and
invoke explicit spatial maintenance.

## Decision

Supersede the deletion exclusion in decision 0001 and retain its other
requirements. `SystemContext.add_entity(...)` and
`SystemContext.remove_entity(entity)` forward single-entity operations to
storage. `SystemContext.remove_entities[filter]()` deletes all matching
entities through the existing storage API. These context operations require
an unlocked world.
`EntitySelection.remove_entities()` deletes exactly the currently selected
entities and requires its guard to be the world's sole structural lock.
Successful deletion empties the selection and retains the guard. Validation
errors preserve membership and the guard.

`SystemContext.maintain_spatial()` delegates to `World.maintain_spatial()`
with the same explicit boundary, lock checks, and error behavior.
The world pointer is internal to `SystemContext`. Systems use
`context.query[filter]()` for locked read-only queries and
`context.resources()` for lifecycle resource access.

## Rationale

The selection's exact ranges already describe the rows to delete. Validating
them before mutation and deleting in descending row order within each store
keeps pending rows valid during swap-removal. Using the existing deletion and
maintenance primitives preserves entity recycling and spatial invalidation.

## Consequences and evidence

Deletion destroys the selected entities' components and repairs the locations
of survivors moved by compaction. Before maintenance or unrelated structural
changes, release the empty selection or exit its scope.

See [ECS-07 and ECS-14](../requirements.md),
[selection tests](../../../test/entity_selection_test.mojo),
[spatial tests](../../../test/spatial_test.mojo),
[partitioned-world tests](../../../test/partitioned_spatial_test.mojo), and the
[selection benchmark](../../../benchmark/entity_selection_benchmark.mojo).
