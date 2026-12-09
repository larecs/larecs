---
id: "0033"
title: "Row accessors enforce declared filter access"
status: accepted
---

# Decision 0033: Row accessors enforce declared filter access

## Context

`EntityAccessor.get[T]()` in kernels requires the filter to declare read access
to `T` and returns a reference that is mutable only when the filter declares
write access. `ArchetypeRowAccessor.get[T]()`, used by host queries and
archetype rows, checked only that the filter includes `T` and always returned a
reference with the archetype's origin. A filter could therefore declare a
component write-only and still read it, or declare it read-only and still write
it through `get`, while `set` rejected the same write.

## Decision

Row accessors enforce the filter's declared access the same way kernels do.
`ArchetypeRowAccessor.get[T]()` fails to compile when the filter includes `T`
write-only, and returns an immutable reference unless the filter declares `T`
writable. `ArchetypeRowAccessor.set` fails to compile for a component the
filter includes read-only. Components outside the filter stay unchecked, so
accessors created without a filter keep working, and `unsafe_get` still bypasses
the filter.

## Rationale

One access contract for kernels and host rows means a filter states what code
may do with each component, whichever path reads it. Folding write access into
the reference's mutability closes the bypass through `get` without a separate
runtime check.

## Consequences

Code that read a write-only component or wrote a read-only one through a row
accessor stops compiling; the migration is to declare `read`, `write`, or
`read_write` for the direction actually used. As in kernels, `get` cannot prove
write access for a component type computed from a `comptime for` index, so such
components are written with `set`.

## Evidence

See [ECS-04](../requirements.md), the compile fixtures in
`test/compile/iteration/row_accessor_access/`, and
[PR #371](https://github.com/larecs/larecs/pull/371).
