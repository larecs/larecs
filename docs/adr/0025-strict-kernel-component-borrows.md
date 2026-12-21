---
id: "0025"
title: "Strict kernel component borrows"
status: superseded by 0035
---

# Decision 0025: Strict kernel component borrows

Superseded by [decision 0035](0035-disjoint-component-origins.md).

## Context

`EntityAccessor.get[T]()` returned references with an untracked origin. The
borrow checker ignored them, so a kernel could pass the same component mutably
twice into one call ([#333](https://github.com/larecs/larecs/issues/333)).

Exact checking needs one origin per component column, contained in the
storage origin. Mojo 1.0 cannot express this reliably. Origins built from
struct-field projections give disjoint columns, but alias checks run while
parsing. Mojo 1.0 cannot fold the type-to-column lookups at that point. It
then crashes on duplicate borrows of a later column and does not check
mutable against immutable aliases. The background is in
[Heap memory origins](https://tempered-notes.schmiednet.de/posts/heap-memory-origins).

## Decision

For Mojo 1.0, kernel component references use the strict model of
`ArchetypeRowAccessor`: every reference from an accessor shares one origin.

`EntityAccessor[filter, origin]` takes the origin of the `KernelContext` that
yields it. `KernelContext.__iter__` casts the context origin to mutable,
because the context only holds column pointers. Kernels keep an immutable
`context` argument and `for entity in context`.

`get[T]()` returns that origin, immutable unless the filter declares `T`
writable. The writability check reduces the filter's written type list with
builtin operations only, so it folds while the call is parsed.
`Filter.writes[T]` calls a function and does not fold. A reference whose
mutability depends on it is treated as immutable.

A reference is mutable only when the accessor's origin is mutable and the
filter declares the component writable; `set` requires a mutable origin.
`EntityAccessor[filter]` defaults to `ImmUntrackedOrigin`, which spatial
classifier callbacks receive. Their components stay read-only even if the
accessor type is used with a writable filter.

## Rationale

A shared origin rejects every mutable alias from an accessor, including the
unsound ones, on Mojo 1.0 without compiler crashes. It keeps the existing
`get` and `set` API, and read-only components stay immutable. Disjoint column
origins remain the goal once the compiler supports them.

## Consequences

- Passing two mutable references from the same kernel context into one call
  is a compile error, also for different components and for accessors from
  nested loops over the same context. Copy one value first, or update the
  components in separate statements.
- Mojo 1.0 does not check a mutable reference against an immutable one, so
  passing a writable component mutably together with a read of another
  component still compiles.
- `EntityAccessorIterator` gains an `origin` parameter.

## Evidence

- `test/compile/iteration/`: `kernel_component_aliasing`,
  `kernel_distinct_component_aliasing`, and `kernel_read_only`.
