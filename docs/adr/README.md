# Larecs decision records

This directory holds the numbered **design decision records** (ADRs). Together
with the [requirements](../requirements.md) and
[architecture](../architecture.md), they are the source of truth for accepted
ECS behavior and explain why an API or invariant exists. The public
[`docs/src/guide/`](../src/guide/) teaches users how to use the library;
the [Larecs Releases project](https://github.com/orgs/larecs/projects/1) tracks planned work, and the
[changelog](../../changelog.md) records completed release history.

Start with [requirements](../requirements.md) for the current contract and
[architecture](../architecture.md) for the component map. Read the relevant
decision record before changing an established behavior:

| Decision                                                        | Status                          | Subject                                                                  |
| --------------------------------------------------------------- | ------------------------------- | ------------------------------------------------------------------------ |
| [0001](0001-locked-entity-selections.md)              | Superseded by 0026              | Locked entity selections and exact-range execution                       |
| [0002](0002-gpu-system-execution.md)                  | Accepted                        | Device system execution and transfer boundaries                             |
| [0003](0003-grid-stride-entity-iteration.md)          | Accepted                        | Host/device grid-stride entity iteration                                     |
| [0004](0004-scoped-selection-errors.md)               | Accepted                        | Error propagation across scoped selection mutation and execution         |
| [0005](0005-filtered-spatial-row-reordering.md)       | Superseded by 0012              | Filtered spatial clustering by periodic row reordering (classifier and maintenance implemented) |
| [0006](0006-partitioned-spatial-archetype-storage.md) | Accepted                       | Cluster-local partitions beneath logical archetypes                      |
| [0007](0007-special-cluster-component.md)             | Rejected                        | Proposed special built-in `Cluster` component for placement              |
| [0008](0008-dirty-entity-spatial-classification.md)   | Accepted                       | Deferred classification of dirty entities at explicit boundaries |
| [0009](0009-typed-row-permutation-foundation.md) | Accepted | Internal typed row permutation and movement error guarantees |
| [0010](0010-spatial-classifier-maintenance.md) | Superseded by 0012 | Owned spatial classifiers, checked keys, and explicit full-scan maintenance |
| [0011](0011-pr-performance-regression-checks.md) | Accepted | Same-runner PR regression checks, bounded CPU suites, and retained evidence |
| [0012](0012-deferred-spatial-maintenance.md) | Accepted; API names superseded by 0028 | Deferred dirty classification, conservative invalidation, and full-rebuild fallback |
| [0013](0013-cluster-local-partition-blocks.md) | Superseded by 0014 | Opt-in bounded partition blocks, staging, reclamation, and exact cluster selections |
| [0014](0014-growable-cluster-stores.md) | Accepted; API names superseded by 0028 | One growable store per logical cluster without a chunk-size limit |
| [0015](0015-host-device-execution-terminology.md) | Superseded by 0023 | Host/device execution terminology and beta API renames |
| [0016](0016-kernel-memory-synchronization.md) | Accepted; partially implemented | Common CPU/GPU API using 32-bit atomics and nonblocking reader/writer guards |
| [0017](0017-deferred-kernel-access.md) | Proposed | Common host/device scoped operations with executor-managed access retries |
| [0018](0018-portable-resource-adapters.md) | Superseded by 0020; extended by 0022 | Source-declared automatic registration, stateless read-only adapters, and invocation-owned transfer lifetimes |
| [0019](0019-threaded-host-execution.md) | Superseded by 0020 | Opt-in host chunks, unchanged sequential fallback, and shared read-only kernel views |
| [0020](0020-declared-plain-values.md) | Accepted; threaded execution remains experimental | Author-declared opaque plain values for threaded components and ordinary resources |
| [0021](0021-skip-unchanged-device-uploads.md) | Accepted; experimental | Opt-in revision-tracked device copies that skip unchanged uploads |
| [0022](0022-mutable-adapted-resources.md) | Accepted; experimental | Access-selected adapter views, opt-in mutation capabilities, and once-per-invocation preparation and finalization |
| [0023](0023-explicit-execution-backend.md) | Accepted | Compile-time explicit host/device targets without automatic fallback |
| [0024](0024-locked-storage-ranges.md) | Accepted | Locked storage ranges, bounded batch membership, and independent shared-metadata cursors |
| [0025](0025-strict-kernel-component-borrows.md) | Superseded by 0035 | One shared, tracked origin for all component references from a kernel context |
| [0026](0026-system-entity-deletion.md) | Superseded by 0027 | Entity deletion and spatial maintenance through system APIs |
| [0027](0027-world-owned-execution-and-batches.md) | Accepted, implemented | World-owned execution and entity batches |
| [0028](0028-row-layout-policies.md) | Accepted, implemented | Row layout policies with compile-time `ORDERING` and `GROUPING` modes replace spatial classifiers |
| [0029](0029-experimental-api-module.md) | Accepted, implemented | Unsettled APIs live in `larecs.experimental`, outside the root exports |
| [0030](0030-predicate-entity-removal.md) | Proposed; implemented | Entity removal by value predicate |
| [0031](0031-named-kernel-captures.md) | Accepted, implemented; experimental | Compile-time capture names replace slot indices |
| [0032](0032-component-upsert.md) | Accepted, implemented | Component upsert on World |
| [0033](0033-row-accessor-filter-access.md) | Accepted | Row accessors enforce the filter's declared read and write access |
| [0035](0035-disjoint-component-origins.md) | Accepted, implemented | Component columns as tuple elements, which give kernel and row accessor references disjoint origins |
| [0036](0036-declared-world-types-and-resource-origins.md) | Accepted, implemented | `World[ComponentTypes[...], ResourceTypes[...]]` with resources stored as tuple elements, which give their references disjoint origins |
| [0037](0037-disjoint-capture-origins.md) | Accepted, implemented | Capture pointers as tuple elements, which give kernel capture references disjoint origins |

## Research evidence

- [Host thread execution investigation](../research/host-thread-execution.md)
  evaluates fixed worker counts, dynamic archetype jobs, runtime limits, and
  ownership/binding safety, with a manual CPU dispatch probe and paired
  sequential/whole-store/contiguous-chunk timing evidence.
- [GPU synchronization research](../research/gpu-synchronization.md) surveys Mojo,
  MAX, and NVIDIA primitives and their implications for decision 0016.
- [Apple GPU publication ordering](../research/apple-gpu-publication-ordering.md)
  explains the Apple restrictions and records M4 correctness and performance
  measurements for acquire loads and release stores.
- [Reference invalidation probe](../research/reference-invalidation-probe.mojo)
  shows that Mojo 1.0.0 accepts writes through a reference after a later
  `mut self` call on its origin, motivating decision 0021's explicit
  invalidation rule.
  Research notes do not establish accepted requirements.

- [Struct constraint audit](../research/struct-constraints.md) records Mojo 1.0
  declaration invariants, compiler proof limitations, and intentional exclusions.

## Recording a change

1. Search this index and the requirements for an existing decision. Check the
   implementation and tests before stating a behavior as implemented.
2. Add a numbered Markdown file in this directory for a consequential choice:
   public API or compatibility, ownership/lifetime, data layout, safety,
   execution semantics, or a measured performance tradeoff. Use the next
   available four-digit number and a descriptive slug. For a minor clarification,
   update the existing record and explain the change in the commit.
3. Put decision metadata in YAML front matter using the schema below. Record
   **Context**, **Decision**, **Rationale**, **Consequences**, and links to requirements,
   tests, and implementation evidence. A short record is preferable to an
   untested claim. Proposed behavior must be clearly marked as proposed.
   Rejected records describe the proposal and why it was not adopted; they do
   not establish accepted behavior.
4. Once a decision is accepted, update this index, the affected requirements,
   implementation/tests, and public guides as appropriate. If an accepted
   decision changes, add a new record and set the old record's `status` to
   `superseded by NNNN`, replacing `NNNN` with the new decision's four-digit ID;
   retain its history and link to the replacement in the body or index.
5. Put unfinished tasks in [GitHub issues](https://github.com/larecs/larecs/issues). Keep detailed
   implementation evidence in tests, benchmarks, or change history and link it
   from a decision when useful; it is not the sole statement of the contract.

## Metadata schema

Each decision starts with YAML front matter delimited by `---`. Keep lifecycle
and planning metadata here rather than in a prose `Status:` paragraph. The index
is a human-readable summary and must agree with the front matter.

| Attribute       | Required        | Meaning                                                                                                                           |
| --------------- | --------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `id`            | Yes             | Quoted four-digit string matching the filename, such as `"0005"`. Quoting preserves leading zeros.                                |
| `title`         | Yes             | Decision title without the number; matches the document heading.                                                                  |
| `status`        | Yes             | `proposed`, `accepted`, `rejected`, `deprecated`, or `superseded by NNNN`. See the lifecycle meanings below. |
| `status_notes`  | No              | Qualifications such as experimental scope, implementation gaps, or validation evidence. Use a YAML block scalar for longer notes. |
| `planning`      | No              | `unplanned` when explicitly recorded as such. Omission makes no planning claim; use GitHub issues and project metadata for priorities and tasks.  |

- `proposed`: an alternative under consideration that has not been accepted or
  rejected. This includes undecided and unplanned alternatives.
- `accepted`: an adopted design, whether or not implementation is complete.
- `rejected`: a proposal explicitly declined.
- `deprecated`: a formerly accepted design that should no longer be used, with
  no accepted replacement recorded.
- `superseded by NNNN`: a formerly accepted design replaced by the referenced
  decision. Retain the old record as history.

Acceptance does not imply implementation. Preserve any existing implementation
or validation qualifications in `status_notes`; keep supporting evidence and
links in the body. Do not invent dates or planning commitments when migrating
an existing record.

New records can start with this outline:

```markdown
---
id: "NNNN"
title: "Short title"
status: proposed | accepted | rejected | deprecated | superseded by NNNN
---

# Decision NNNN: Short title

## Context

What problem or constraint requires a choice?

## Decision

What behavior or design is chosen?

## Rationale

Why this choice? Which relevant alternatives were considered?

## Consequences

What changes for users, implementers, performance, or compatibility?

## Evidence

Link to requirements, tests, measurements, and implementation plans.
```

For agent-specific workflow requirements, see [AGENTS.md](../../AGENTS.md).
