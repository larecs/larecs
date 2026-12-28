---
id: "0037"
title: "Disjoint per-capture origins"
status: accepted
---

# Decision 0037: Disjoint per-capture origins

Extends [decision 0035](0035-disjoint-component-origins.md).

## Context

`context.capture.get[name]()` returned references with an untracked origin, so
the borrow checker ignored them. A kernel could pass one mutable capture twice
into a call, which component references already reject
([#333](https://github.com/larecs/larecs/issues/333)).

## Decision

`CaptureAccessor.get[name]()` returns `DisjointOrigins.SlotOrigin` of the
accessor's origin at the slot of `name`. The reference is mutable only when the
capture is declared mutable.

## Rationale

The slot of a name is already known while a kernel body is parsed
([decision 0031](0031-named-kernel-captures.md)), so it can select an origin
without new raw MLIR. One origin shared by all captures would also reject
passing two different captures mutably into one call.

The accessor's own origin serves as the parent because the accessor type
carries none. A parent parameter on `CaptureAccessor` would have to appear in
every type that holds one.

## Consequences

- Passing one capture mutably twice into a call is a compile error. Passing
  different captures mutably together still compiles.
- A copy of the accessor or of its context has its own origin, so aliases
  obtained through two copies are not detected.
- Mojo 1.3 does not check a mutable reference against an immutable one of the
  same capture.
- The values themselves, their layout, and device copy-back are unchanged.
- Captures stay in `larecs.experimental`
  ([decision 0029](0029-experimental-api-module.md)).

## Evidence

`test/compile/capture_aliasing/`: one capture passed twice directly and through
references, one read-only capture passed twice, and two different captures.
