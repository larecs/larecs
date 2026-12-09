---
id: "0027"
title: "World-owned execution and entity batches"
status: accepted
status_notes: Implemented.
---

# Decision 0027: World-owned execution and entity batches

## Context

Standalone callers currently construct a `SystemContext` to run a kernel.
Systems receive the same type from the scheduler for entity operations,
queries, resources, and spatial maintenance. The system API already returns
locked, exact-range `EntitySelection` values from batch operations.

## Decision

`World` owns the public standalone API for entity operations, queries, spatial
maintenance, and whole-world kernel execution. `World.run` accepts thin
kernels with explicit capture bindings and a compile-time backend, defaulting
to sequential `HOST`. Thin-kernel calls can pass `execution_config` per
invocation for `HOST_THREADED`. The value-taking closure overload runs on
`HOST`. Both overloads preserve the existing binding, lock, backend
eligibility, and device transfer behavior in
[decision 0023](0023-explicit-execution-backend.md).

Rename `SystemContext` to `WorldAccessor`. Construction is internal. The
scheduler gives systems an accessor for their world, including lifecycle
resource access and explicit spatial maintenance. Accessor operations
delegate to `World` and carry the scheduler's threaded configuration.
`World.run`, `WorldAccessor.run`, and `EntityBatch.run` share execution
dispatch on `World`. Batch dispatch narrows the rows to its exact membership.

Rename `EntitySelection` to `EntityBatch`. The same batch-returning
operations are available through both `World` and `WorldAccessor`:

| Operation | Exact result |
| --- | --- |
| `add_entities` | Newly created rows |
| Filtered `add`, `remove`, and `replace` | Modified rows |
| `select_cluster` | Rows in the maintained cluster matching the filter |

`add_entity` returns an `Entity` handle. Single and filtered entity deletion
return no batch. `HostStorage` keeps its low-level operations and iterator API.

An `EntityBatch` holds its structural lock until release, destruction, or
context-manager exit, including when empty. Its component mutations update
the same batch, and deleting its entities requires the sole structural lock
and leaves an empty batch holding that lock. A scoped batch derives its
ranges and lock from the batch it borrows. `EntityBatch.run` intersects
the batch's exact rows with the kernel filter. An explicit threaded
`execution_config` overrides the batch default for one invocation. Batches
obtained through `WorldAccessor` inherit scheduler settings, and batches
obtained directly from `World` use the library defaults.

## Rationale

Standalone simulations can run kernels and operate on batches directly
through their world. Systems use the same operations through an accessor
that carries scheduler settings. One whole-world dispatch implementation
keeps eligibility, resource bindings, captures, and copy-back consistent at
both entry points.

## Consequences

The former public names have no compatibility aliases. System signatures use
`WorldAccessor`, and code that constructed a context for standalone work
calls `World` methods directly. Explicit batch annotations use `EntityBatch`.
This decision supersedes the public API shape in
[decision 0026](0026-system-entity-deletion.md) and retains the structural-lock
and exact-membership guarantees from
[decision 0001](0001-locked-entity-selections.md).

## Evidence

[Issue #352](https://github.com/larecs/larecs/issues/352) tracks the API change.
The [capture tests](../../../test/capture_test.mojo) exercise
direct and scheduled host and device bindings. The
[threaded execution tests](../../../test/threaded_execution_test.mojo) cover
configuration inheritance and overrides. The
[batch tests](../../../test/entity_selection_test.mojo) and
[partition tests](../../../test/partitioned_spatial_test.mojo) cover exact
membership and structural lock release.
