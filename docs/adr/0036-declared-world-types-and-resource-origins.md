---
id: "0036"
title: "Declared world type lists and per-resource origins"
status: accepted
---

# Decision 0036: Declared world type lists and per-resource origins

Extends [decision 0035](0035-disjoint-component-origins.md).

## Context

`ResourceStorage.get` returned references with `UnsafeAnyOrigin`, so the
borrow checker ignored them: a resource could be passed mutably twice into a
call, and a reference stayed usable after the resource was replaced, removed,
or written by a kernel run
([#386](https://github.com/larecs/larecs/issues/386)).

Decision 0035's `DisjointOrigins` gives each type a slot origin, but it needs
the types at compile time. Resources were added at runtime into a type-erased
table keyed by type name, so no type list existed to assign slots. Named
sub-origins that need no list exist only through raw MLIR or private
standard-library APIs that take string literals.

## Decision

A world declares both type lists as type parameters:
`World[ComponentTypes[...], ResourceTypes[...]]`. `ResourceTypes` defaults to
none, and `Scheduler` takes the same two parameters. Both lists implement a
trait (`ComponentTypeList`, `ResourceTypeList`) that exposes `count` and
`Type[Idx]`; the world rebuilds its variadic component list from them as
`World.component_types` for its storage. Internal types that carried
`*WorldTs` carry the two lists instead. A Mojo 1.3 trait cannot carry a
variadic type pack, so the rebuild is required.

`ResourceStorage[Resources]` wraps the type-erased table and holds a
`DisjointOrigins[Resources.count]` field. `add`, `set`, `remove`, `get`,
`read`, `has`, and `invalidate_device` reject undeclared types at compile
time, naming the type. `get` and `read` return the declared type's
`ValueOrigin`, the interior origin of its slot.

## Rationale

Declaring resources gives each one a slot without project-owned MLIR, and the
compile-time check catches misspelled or forgotten resources. Listing
components the same way gives `World` one consistent shape and frees the
variadic position, which a type can only have once.

Interior origins make the borrow checker end a resource reference at the next
`mut self` call on the storage or the world that owns it. Every operation that
can replace, remove, or write a resource is such a call, including
`World.run`.

## Consequences

- Breaking: `World[A, B]` becomes `World[ComponentTypes[A, B]]`, and
  `Scheduler[A, B]` becomes `Scheduler[ComponentTypes[A, B]]`. A world that
  stores resources lists them in `ResourceTypes[...]`.
- References to different resources can be borrowed mutably together; one
  resource borrowed mutably twice is rejected.
- The rebuilt component list does not unify with a literal list when the
  parser compares types: `world.storage` is a
  `HostStorage[*World[...].component_types]`, not a
  `HostStorage[A, B]`. Code naming the storage type spells it from the world.
- A resource reference held across `World.run`, a `World` entity operation,
  or a resource `add`, `set`, or `remove` is a compile error. Mutating
  `world.storage` alone leaves it valid. Mojo 1.3 cannot let
  a run end only the references to the resources it writes; that needs an
  `accesses` clause ([#387](https://github.com/larecs/larecs/issues/387)).
- Mojo 1.3 does not check a mutable resource reference against an immutable
  one of the same type.
- Kernel-side `ResourceAccessor` references are unchanged.

## Evidence

- `test/compile/resource_origins/`: distinct resources, one resource twice,
  invalidation by `remove`, `World.run`, and `World.add_entity`, references
  kept across a
  `world.storage` mutation, and undeclared and duplicate resource types.
