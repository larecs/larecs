---
id: "0029"
title: "Unsettled APIs live in larecs.experimental"
status: accepted
status_notes: Implemented for kernel captures.
---

# Decision 0029: Unsettled APIs live in larecs.experimental

## Context

An API exported from the root `larecs` package reads as stable. Kernel captures
are not: mutable captures can alias
([#333](https://github.com/larecs/larecs/issues/333)), and named access will
change their shape ([#358](https://github.com/larecs/larecs/issues/358)).

## Decision

APIs whose safety or shape is not yet settled live in `larecs.experimental` and
are not exported from the root package until they are stable. The stable API
guarantee does not cover them. The module docstring states why each one is
experimental.

Captures are the first. Named access
([decision 0031](0031-named-kernel-captures.md)) and disjoint origins
([decision 0037](0037-disjoint-capture-origins.md)) have since addressed both
concerns. Captures stay experimental until a decision moves them to the root
package.
Stable entry points such as `World.run` and `KernelContext` still accept capture
declarations and bindings.

## Rationale

The explicit import tells callers at the point of use that the API may change.
A note in a docstring or guide alone leaves the import identical to a stable
one.

## Consequences

Callers import captures with `from larecs.experimental import ...`; the root
package has no compatibility aliases. Moving an API to the root package once it
is stable changes its import path again.

This rule covers experimental types and functions that callers import. It does
not move experimental behavior reached through stable names, such as threaded
and device execution.

## Evidence

[Requirement ECS-23](../requirements.md),
[module](../../src/larecs/experimental/__init__.mojo), and the
[import fixtures](../../test/compile/experimental).
[Issue #359](https://github.com/larecs/larecs/issues/359) tracks the change.
