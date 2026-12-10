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

`set_or_add` requires an unlocked world, even when no entity moves. Its row layout
effect depends on what it does. A call that moves a row requests a full rebuild,
like other structural changes. A call that only overwrites present components
marks the written rows' row layout inputs, like `set`, and leaves other row
layout state clean. A row whose composition does not change stays in its current
physical store.

The filtered form returns a locked `EntityBatch` of exactly the matching
entities, including those that did not move. It locks the world before writing.
With no component values it changes no entity or row layout state and returns an
empty batch. `EntityBatch` and kernels have no upsert.

Unlike filtered `add`, `remove`, and `replace`, several source archetypes can
share one destination. The operation overwrites the stores that keep their rows
first, then appends whole source stores to their destinations.

## Rationale

Requiring an unlocked world gives lock errors that do not depend on the
composition of the matched entities. Overwrites move nothing, so rebuilding all
row layout keys for them would cost more than the equivalent setters. Moving whole
stores avoids per-row location lookups. Overwriting before appending keeps each
entity in the result once when a destination also matches the filter.

## Consequences

Whether a call requests a full rebuild depends on the compositions it meets.
[Decision 0012](0012-deferred-spatial-maintenance.md) still applies: moves are
structural changes, and overwrites invalidate like setters. Row order within an
archetype is not preserved.

## Evidence

[Issue #137](https://github.com/larecs/larecs/issues/137) states the contract.
The [upsert tests](../../test/world_set_or_add_test.mojo) cover merging,
locations, lifetimes, locks, and grouped stores. The
[benchmark driver](../../benchmark/set_or_add_benchmark.mojo) compares the
filtered form with batch add and replace.
