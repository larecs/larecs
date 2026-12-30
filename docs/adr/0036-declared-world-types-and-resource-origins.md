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

Decision 0035 derives component origins from the elements of a tuple, but a
tuple needs its element types at compile time. Resources were added at runtime
into a type-erased table that was keyed by type name and boxed every value, so
no type list existed to build a tuple from.

## Decision

A world declares both type lists as type parameters:
`World[ComponentTypes[...], ResourceTypes[...]]`. `ResourceTypes` defaults to
none, and `Scheduler` takes the same two parameters. Both lists implement a
trait (`ComponentTypeList`, `ResourceTypeList`) that exposes `count` and
`Type[Idx]`; the world rebuilds its variadic component list from them as
`World.component_types` for its storage. Internal types that carried
`*WorldTs` carry the two lists instead. A Mojo 1.3 trait cannot carry a
variadic type pack, so the rebuild is required.

`ResourceStorage[Resources]` stores a
`Tuple[_ResourceSlot[A], _ResourceSlot[B], ...]` with one typed slot per
declared resource, in declaration order. A slot holds the resource as an
`Optional` value next to its bookkeeping: revision, lease, device cache, and the
revision of the device copy. `add`, `set`, `remove`, `get`, `read`, `has`, and
`invalidate_device` reject undeclared types at compile time, naming the type,
and so does running a kernel that requires an undeclared resource.

`get` and `read` return a reference to the value inside the slot. Its origin is
the one Mojo derives for that access, the interior of the slot's `Optional`, and
no cast is involved.

Slots implement the `_ResourceSlotLifecycle` trait, because code that visits
all slots does not know their concrete types.

## Rationale

Declaring resources lets them be tuple elements, so the origin of a reference
names the memory that holds the value. The compile-time check catches misspelled
or forgotten resources. Listing components the same way gives `World` one
consistent shape and frees the variadic position, which a type can only have
once.

Projecting origins from a zero-sized tuple beside the type-erased table would
accept and reject the same calls, but it needs an origin cast in every accessor
and its origins would have no relation to the values.

Typed slots also replace the per-resource heap allocation and the lookup by type
name with a position known at compile time.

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
- Values live inside the storage. Moving a world or its resource storage moves
  every resource to a new address and costs time proportional to their size, so
  large data belongs in a heap-owning field such as a `List`. Borrowed
  references cannot outlive a move, but the compiler does not check raw
  pointers.
- Kernels receive untracked pointers into the storage. They stay valid because
  an invocation borrows the storage and leases its resources, and moving,
  copying, or destroying storage with a leased resource aborts.
- An adapted resource needs no registration record. Storing it checks the
  association that [decision 0018](0018-portable-resource-adapters.md)
  describes at compile time.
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
  `world.storage` mutation, duplicate resource types, and undeclared resource
  types in `add`, `get`, and a kernel's requirements.
- `test/resource_test.mojo`: references point into the storage, in declaration
  order; owned values survive moves and copies.
- `test/compile/lifetimes/resource/`: copying, moving, and destroying leased
  storage aborts.
