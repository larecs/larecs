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

`CaptureAccessor` stores a tuple with one typed pointer per declared capture,
in declaration order. `get[name]()` returns the origin of the tuple element it
reads through. The reference is mutable only when the capture is declared
mutable.

The elements are pointers, not values. The values stay in the caller's locals,
or in device buffers during device execution, so mutable captures write back to
where they were bound.

`CaptureAccessor` and `PredicateContext` are movable but not copyable, like
`KernelContext` ([decision 0035](0035-disjoint-component-origins.md)). A copy
would hold pointers to the same values under a new origin, so references from
both could alias unnoticed.

## Rationale

The origins name storage that exists: the accessor that the kernel reads
through. The slot of a name is already known while a kernel body is parsed
([decision 0031](0031-named-kernel-captures.md)), so it can select a tuple
element without new raw MLIR. One origin shared by all captures would also
reject passing two different captures mutably into one call.

The origins of the bound locals cannot be used instead, because they are not
part of the kernel's signature and do not exist on the device.

## Consequences

- Passing one capture mutably twice into a call is a compile error. Passing
  different captures mutably together still compiles.
- A kernel that copied its context or the accessor no longer compiles. Pass
  the context by reference instead.
- Capture pointers are read through an origin cast in `CaptureAccessor.get`,
  because the values live outside the tuple.
- Generic code cannot name the type of a tuple element that depends on the
  declarations. Binding, upload, and copy-back reach the elements through the
  `_CaptureSlot` trait.
- Binding one host value to two mutable captures is rejected at the `run` call,
  not inside the kernel, because the elements do not carry the local's origin.
- Mojo 1.3 does not check a mutable reference against an immutable one of the
  same capture.
- The values themselves, their layout, and device copy-back are unchanged.
- Captures stay in `larecs.experimental`
  ([decision 0029](0029-experimental-api-module.md)).

## Evidence

`test/compile/capture_aliasing/`: one capture passed twice directly and through
references, one read-only capture passed twice, two different captures, and
copies of the accessor and both contexts. `test/capture_test.mojo` covers
values, declaration order, and write-back on host and device.
