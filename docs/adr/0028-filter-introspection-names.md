---
id: "0028"
title: "Filter introspection names"
status: accepted
---

# Decision 0028: Filter introspection names

## Context

`Filter.includes[T]()` and `Filter.excludes[T]()` read as predicates but
returned a position, or `-1`. `if filter.includes[T]()` was therefore false for
the component at position 0 and true for an absent one. `reads[T]` and
`writes[T]` returned `Bool`, and `ResourceSpec` already named its position lookup
`index_of`.

## Decision

`includes[T]()` and `excludes[T]()` return `Bool`. `index_of[T]()` and
`excluded_index_of[T]()` return the position among the included or excluded
components, or `-1`. `len(filter)` keeps counting included components.

## Rationale

A name shaped like a predicate should answer one. Keeping the old names for the
position lookups under a deprecation period would not work, because the same
name cannot return both types.

## Consequences

Callers that used the returned position must call `index_of` or
`excluded_index_of`. A caller that compared the result with `-1` stops
compiling and can use the predicate instead.

## Evidence

- [Filter tests](../../test/filter_test.mojo).
- [Filter implementation](../../src/larecs/filter.mojo).
