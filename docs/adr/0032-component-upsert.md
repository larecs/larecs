---
id: "0032"
title: "Component upsert on World"
status: accepted
status_notes: Implemented.
---

# Decision 0032: Component upsert on World

## Context

`add` requires components to be absent, and `set` and `replace` require the
components they overwrite or remove to be present. Callers who do not know an
entity's composition have to check it first, and batch callers need one filtered
operation per composition.

## Decision

`World` and `WorldAccessor` offer `set_or_add` for one entity and for all
entities matching a compile-time filter. Present components are overwritten and
missing ones are added.

`set_or_add` is a structural operation even when no entity moves: it requires an
unlocked world and requests a full spatial rebuild. A row whose composition does
not change stays in its current physical store.

The filtered form returns a locked `EntityBatch` of exactly the matching
entities, including those that did not move. It locks the world before writing.
With no component values it changes nothing and returns an empty batch. `EntityBatch` and kernels have no upsert.

Unlike filtered `add`, `remove`, and `replace`, several source archetypes can
share one destination. The operation overwrites the stores that keep their rows
first, then appends whole source stores to their destinations.

## Rationale

Treating every call as structural gives lock errors and spatial invalidation
that do not depend on the composition of the matched entities, at the price of a
full rebuild for pure overwrites. Moving whole stores avoids per-row location
lookups. Overwriting before appending keeps each entity in the result once when
a destination also matches the filter.

## Consequences

Callers who know that the components are present can use `set` for a single
entity to invalidate only that entity's spatial key. Row order within an
archetype is not preserved.

## Evidence

[Issue #137](https://github.com/larecs/larecs/issues/137) states the contract.
The [upsert tests](../../test/world_set_or_add_test.mojo) cover merging,
locations, lifetimes, locks, and partitioned stores. The
[benchmark driver](../../benchmark/set_or_add_benchmark.mojo) compares the
filtered form with batch add and replace.
