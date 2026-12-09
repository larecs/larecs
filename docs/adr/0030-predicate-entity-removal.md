---
id: "0030"
title: "Entity removal by value predicate"
status: proposed
status_notes: Implemented; the predicate signature awaits maintainer sign-off.
---

# Decision 0030: Entity removal by value predicate

## Context

`remove_entities[filter]()` selects entities by component set only. Removing
by component value required collecting IDs and removing them one at a time, or
moving each entity to a tagged archetype first.
[Issue #142](https://github.com/larecs/larecs/issues/142) asks for one pass that
simulations can use after several systems have flagged entities.

## Decision

`World` and `WorldAccessor` provide
`remove_entities[filter, predicate]()`. The call requires an unlocked world and
is not available in kernels. `predicate` is a compile-time, non-capturing,
non-raising function from a read-only `EntityAccessor[filter]` to `Bool`.
All matching rows are evaluated before the first removal. Removed IDs are
recycled as with `remove_entities[filter]()`.

Evaluation runs sequentially on the host. This is not part of the contract:
predicates must not depend on evaluation order or on the thread or device that
runs them.

## Rationale

The signature has the shape that threaded and device kernels require, so
evaluation can move there without changing callers. A value-taking closure or
a raising predicate could not run on a device. Mojo 1.0 also rejects
value-taking closures typed on `EntityAccessor[filter]` as soon as one module
uses two different filters.

Collecting results first fixes each store's new length before any row moves.
Compaction then moves one surviving tail row into each removed row below that
length and drops the other removed rows without a move, which is the fewest
moves that leave the store dense.

## Consequences

Predicates read runtime parameters, such as a threshold, from components, so
callers write them or a derived flag before the call. The call allocates one
row index per removed entity. Components are moved row by row; processing one
column at a time remains unmeasured.

## Evidence

[ECS-07](../requirements.md), the
[removal tests](../../test/remove_by_predicate_test.mojo), the
[read-only compile fixtures](../../test/compile/iteration/removal_predicate_read_only),
and the [removal benchmark](../../benchmark/predicate_removal_benchmark.mojo).
