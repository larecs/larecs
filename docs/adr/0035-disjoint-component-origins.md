---
id: "0035"
title: "Disjoint per-component origins"
status: accepted
---

# Decision 0035: Disjoint per-component origins

Supersedes [decision 0025](0025-strict-kernel-component-borrows.md).

## Context

Decision 0025 gave every component reference from a kernel context one shared
origin, because Mojo 1.0 could not give type-erased columns disjoint origins.
That rejected all mutable aliasing, but also rejected passing two different
components of one entity mutably into a call
([#333](https://github.com/larecs/larecs/issues/333)).

Mojo 1.3 gives each tuple element its own origin, so distinct elements can be
borrowed mutably together. It also resolves a slot index computed from a type
while it checks a call, which Mojo 1.0 could not. A tuple projected from a
parametric origin with `origin_of(Pointer[Tuple, parent](...)[][id])` gives
each value of that origin the same per-element origins, without storing the
tuple.

Mojo 1.3 also adds interior origins, which a `mut self` call on their owner
invalidates. A value whose type carries a mutable origin of the owner, such as
an accessor, counts as a possible mutation of the owner whenever it is passed
to a call, so every call invalidates interior references obtained earlier.

## Decision

The internal `DisjointOrigins[count]` holds one zero-sized tuple slot per
type. Its owner maps each type to a slot and brands references into its
type-erased storage with either of two origins:

- `SlotOrigin[parent, id]`: the slot's origin projected from `parent`. Distinct
  slots do not alias.
- `ValueOrigin[parent, id]`: the slot's interior origin, which a `mut self`
  call on the owner of `parent` invalidates. Owners use it for references their
  own `ref self` methods return.

`EntityAccessor.get[T]()` returns `SlotOrigin` of the context origin at `T`'s
position in the filter. `ArchetypeRowAccessor.get[T]()` and `unsafe_get[T]()`
return `SlotOrigin` of the archetype origin at `T`'s component ID. Both keep
decision 0025's mutability rule: a reference is mutable only when the origin
is mutable and the filter declares `T` writable. Accessors use `SlotOrigin`
because they carry a mutable parent origin.

## Rationale

Disjoint slots keep decision 0025's rejection of mutable aliases of one
component and accept the sound case of distinct components. Accessors from
nested loops over one context share the context origin, so they share slot
origins and still alias. The slots are zero-sized and exist only in origin
expressions, so storage layout and kernels are unchanged.

The tuple and interior origins are Mojo features, not project-owned MLIR.
`ValueOrigin` uses the standard library's private `_get_owned_interior`,
which list and optional elements also use.

## Consequences

- Passing two different components of one entity mutably into one call
  compiles; passing one component mutably twice, including from nested loops
  over one context, is a compile error.
- Mojo 1.3 still does not check a mutable reference against an immutable one
  of the same component.
- A mutable borrow of one slot does not invalidate references through a
  projected origin; only a `mut self` call on the owner does.
- `HostStorage.get[T]()` keeps its storage origin. It takes `mut self` to
  record possible writes, so per-type origins would not let two of its
  references coexist.

## Evidence

- `test/compile/iteration/`: `kernel_component_aliasing` (`fail.mojo`,
  `nested_fail.mojo`) and `kernel_distinct_component_aliasing`
  (`mutable_pass.mojo`).
