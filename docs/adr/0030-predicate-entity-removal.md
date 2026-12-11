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
simulations can use after several systems have flagged entities. Predicates also
compare entities with values that all of them share, such as a nutrition
threshold computed once per year.

## Decision

`World` and `WorldAccessor` provide
`remove_entities[filter, predicate]()`. The call requires an unlocked world and
is not available in kernels. `predicate` is a compile-time, non-capturing,
non-raising function from a read-only `EntityAccessor[filter]` to `Bool`.

The predicate may take a second argument,
`PredicateContext[required_resources, captures]`, holding the shared values.
It declares resources with `Resources.read` and captures with `ReadCapture`,
reads them through the same accessors as `KernelContext`, and receives capture
bindings from the call as `World.run` does. Declarations with write access do
not compile. A missing resource raises before any removal. Captures stay
experimental ([decision 0029](0029-experimental-api-module.md)).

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

Shared values use the kernel model, so callers learn one way to declare them,
and the context holds only pointers bound before the first call, which is how
kernel contexts reach threads and devices. A shared value is computed once
instead of being copied into a component of every entity. Read-only access
keeps evaluation order unobservable. A separate argument leaves
`EntityAccessor` and the form without shared values unchanged.

Collecting results first fixes each store's new length before any row moves.
Compaction then moves one surviving tail row into each removed row below that
length and drops the other removed rows without a move, which is the fewest
moves that leave the store dense.

## Consequences

Predicates cannot write resources or captures, so they cannot count or report
what they remove. With a context, the call raises `Error` rather than
`LarecsError`, because it binds resources and checks that the world is not
executing or unusable the way `World.run` does, and both report untyped
errors. Predicates share the kernels' capture
accessor, so a change to capture access applies to both. The call allocates one
row index per removed entity. Components are moved row by row; processing one
column at a time remains unmeasured.

## Evidence

[ECS-07](../requirements.md), the
[removal tests](../../test/remove_by_predicate_test.mojo), the
[read-only compile fixtures](../../test/compile/iteration/removal_predicate_read_only),
the [shared value fixtures](../../test/compile/iteration/removal_predicate_shared_values),
and the [removal benchmark](../../benchmark/predicate_removal_benchmark.mojo).
