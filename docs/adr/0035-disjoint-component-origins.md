---
id: "0035"
title: "Disjoint per-component origins"
status: accepted
---

# Decision 0035: Disjoint per-component origins

Supersedes [decision 0025](0025-strict-kernel-component-borrows.md).

## Context

Decision 0025 gave every component reference from a kernel context one shared
origin, because Mojo 1.0 could not give the type-erased columns of an archetype
disjoint origins. That rejected all mutable aliasing, but also rejected passing
two different components of one entity mutably into a call
([#333](https://github.com/larecs/larecs/issues/333)).

Mojo 1.3 gives each tuple element its own origin, so distinct elements can be
borrowed mutably together. It also resolves an element index computed from a
type while it checks a call, which Mojo 1.0 could not.

Kernels and row accessors reach components differently. A row accessor points to
the archetype that owns the columns. A kernel context spans the components of
its filter only, also runs on devices, and holds pointers to the columns without
naming the archetype.

## Decision

Component columns are elements of a tuple, and the origin of a component
reference is the origin of the element it is read through:

- An archetype stores `Tuple[_ComponentColumn[A], _ComponentColumn[B], ...]`,
  with one typed column per component of the world, indexed by component ID.
  `Archetype.get_component[T]()` and the row accessor's `get[T]()` and
  `unsafe_get[T]()` return the origin of `T`'s column in that archetype.
- A kernel context stores `_FilteredRows[filter]`, which holds a tuple with one
  typed column pointer per included component, in filter order.
  `EntityAccessor.get[T]()` returns the origin of `T`'s pointer in that context.
  Filtered rows are always built complete, from an archetype or from uploaded
  device columns. Building them does not advance revisions, because removal
  predicates and row layout policies only read through them.

A kernel context is movable but not copyable. A copy would hold pointers to the
same columns under a new origin, so references from both could alias unnoticed.

Both accessors keep decision 0025's mutability rule: a reference is mutable only
when its parent origin is mutable and the filter declares `T` writable.

A generic table does not know a column's concrete type, so columns implement the
`_ColumnLifecycle` trait, which declares the row operations every column
supports.

## Rationale

The origins name storage that exists, so the borrow checker's model matches the
memory dependencies, and diagnostics name the column that two references share.
Projecting origins from a zero-sized tuple that is never stored would accept and
reject the same calls, but its origins would have no relation to the columns.

Typed columns also replace the six function pointers that each type-erased
column carried for destruction, copying, growth, and row movement with
statically dispatched methods.

Kernel origins cannot come from the archetype: its component list is not part of
the kernel's signature, and device kernels never access it. Accessors from
nested loops over one context borrow from the same context, so they still alias.
Putting the archetype's origin into the context's type would reject the same
calls, but every kernel would have to declare an origin parameter.

## Consequences

- Passing two different components of one entity mutably into one call
  compiles; passing one component mutably twice, including from nested loops
  over one context, is a compile error.
- A column can only be selected by a compile-time component ID. Code that
  visits all columns uses `comptime for`.
- Mojo 1.3 still does not check a mutable reference against an immutable one
  of the same component.
- References from row accessors and `Archetype.get_component` do not become
  invalid when the archetype changes structurally. Reallocation replaces the
  allocation inside a column, while the column that the reference borrows from
  stays alive. The structural lock protects query rows while their query is
  alive; using a row after that is undefined behavior. References from
  `HostStorage.get[T]()` are invalidated by any later `mut self` call on the
  storage.
- Column pointers are read through an origin cast, because the values live in
  an allocation that the column owns, not in the tuple itself.
- Filtered rows do not track the archetype or device columns they were built
  from. Sources lend each column pointer immutably under their own origin, and
  only the `_FilteredRows` constructor erases that origin.
- `HostStorage.get[T]()` keeps its storage origin. It takes `mut self` to
  record possible writes, so per-type origins would not let two of its
  references coexist.

## Evidence

- `test/compile/iteration/`: `kernel_component_aliasing` (`fail.mojo`,
  `nested_fail.mojo`), `kernel_distinct_component_aliasing`
  (`mutable_pass.mojo`), `row_accessor_component_aliasing`,
  `archetype_component_aliasing`, and `kernel_context_copy`.
- `test/archetype_test.mojo` covers the column lifecycle.
