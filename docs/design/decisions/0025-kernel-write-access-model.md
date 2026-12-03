---
id: "0025"
title: "Kernel write-access model"
status: proposed
status_notes: |
  Proposed; not implemented. Narrows how decisions 0016 and 0017 apply to
  captures and restricts `MutCapture` from decision 0002. API expressions are
  illustrative, not compiled Mojo.
---

# Decision 0025: Kernel write-access model

## Context

Concurrent backends (`HOST_THREADED` and `DEVICE`) run one kernel on many
workers. Entity rows are already assigned to exactly one worker, but captures
and resources are shared. `MutCapture[T]` hands every worker a mutable reference
to the same value: threaded execution rejects all captures for this reason, and
device execution accepts them with race safety left to the kernel author.
Decision 0016 notes that declaring `MutCapture[T]` does not make concurrent
writes safe, and its dedicated synchronization bindings remain unimplemented.

Larecs cannot prove that arbitrary kernel code writes disjointly: indices are
computed freely, Mojo has no enforced field privacy, and accessors return
references with untracked origins. Safety must therefore come from the views
the executor hands out, not from analysis of kernel code.

## Decision

### Write-access defaults

On concurrent backends, every shared write uses a declared protocol. In order
of preference:

| Protocol | Applies to | Guaranteed by |
| --- | --- | --- |
| Disjoint ownership | Entity rows; worker-private reduction partials; executor-assigned resource partitions (experimental) | Executor |
| Atomics | Independent scalar updates such as counters and slot reservation | Decision 0016 primitives |
| Deferred application | Compound or structural updates collected per worker and applied after the join | Executor (decision 0017, to be revised) |
| Guarded access | Compound values that must be updated in place during execution | Decision 0016 guards |

Adapter-declared concurrent mutation (decision 0022) remains an escape hatch
whose correctness the adapter author guarantees. Plain mutable references to
shared state (`MutCapture`, ordinary mutable resources) are admitted only on
sequential `HOST` execution.

### Capture specifications

A capture spec selects the view a kernel receives and the backends that admit
it. `CaptureSpec` gains an associated kernel view and a concurrency capability:

```mojo
trait CaptureSpec:
    comptime Value: Copyable
    comptime View: AnyType          # returned by context.capture.get[i]()
    comptime concurrent_safe: Bool  # admitted on HOST_THREADED and DEVICE
```

`run[backend=...]` checks every slot at compile time. Kernel source is the same
on every backend; sequential `HOST` uses one reduction partial and real atomics.

| Spec | Kernel view | Binding | `HOST` | `HOST_THREADED` | `DEVICE` |
| --- | --- | --- | --- | --- | --- |
| `ReadCapture[T]` | Immutable reference | `read_capture(x)` | Yes | Yes, plain `T` | Yes |
| `MutCapture[T]` | Mutable reference | `mut_capture(x)` | Yes | No | Deprecated, then no |
| `ReduceCapture[Op]` | Mutable reference to a private partial | `reduce_capture(x)` | Yes | Yes | Yes |
| `AtomicCapture[T]` | `AtomicView[True, T]` | `atomic_capture(x)` | Yes | Yes | Yes, within decision 0016's target limits |

Guarded (`SyncCapture`) and deferred (`DeferredCapture`) slots follow the same
pattern and are specified by later decisions.

### Reductions

```mojo
trait ReduceOp:
    comptime Value: Copyable
    @staticmethod
    def identity() -> Self.Value: ...
    @staticmethod
    def combine(a: Self.Value, b: Self.Value) -> Self.Value: ...
```

`combine` must be associative; commutativity is not required. Larecs provides
`Sum[T]`, `Min[T]`, and `Max[T]`.

- Host threaded: each chunk job owns one partial initialized to `identity()`.
  After all workers join, partials are combined in chunk-index order and the
  result is combined into the bound host value. Whole-range sequential fallback
  uses one partial.
- Device: the executor wraps the user kernel. Each thread owns a partial; after
  the kernel returns, the wrapper reduces partials within each block and writes
  one partial per block. Block partials are combined in block order after
  completion and then into the host value.
- With no matching rows, the host value is unchanged.

Fixed combination order makes results, including floating-point sums,
reproducible for a fixed configuration and launch shape. Changing worker,
chunk, or launch settings may change floating-point results. `Value` must be a
plain value; large values such as grids belong in partitioned or atomic
resources, because each partial is a full copy.

### Atomic captures

`atomic_capture(x)` binds a plain `Int32` or `UInt32` local. The kernel receives
only an `AtomicView`; no ordinary reference exists during execution, and the
borrow ends before `run` returns. Threaded host workers share the host address;
device execution uploads the value and copies it back after completion.

### Resources

Resources keep their declarations and adopt the same access vocabulary.
`Resources().read[T]()` and mutable adapters are unchanged. World-owned
reductions and executor-assigned partitions, where the kernel reaches its slice
only through a row-keyed accessor, are deferred to later decisions. Unifying
capture and resource slots is deferred.

### Unsafe surface

Executor guarantees hold only for code that writes through the provided views.
Direct use of `KernelContext` internals or references escaping their row or
invocation are outside them. Tying row and capture view origins to their row or
invocation is part of this model.

## Rationale

Spec-selected views make safety structural: a slot's type determines which
operations are possible, and backend eligibility is checked at compile time,
matching adapter capabilities in decision 0022. Reductions cover the most common
`MutCapture` uses, counts and sums, without synchronization and with
reproducible results. Per-chunk partials are simpler than per-worker partials
and keep combination order independent of scheduling. Binding plain locals for
atomics keeps call sites simple while denying ordinary access during execution.

A marker trait declaring a value safe for concurrent writes through
`MutCapture` was rejected: a mutable reference permits whole-value assignment
and arbitrary `mut` methods, which no type author can make atomic.

## Consequences

- Breaking: `MutCapture` on `DEVICE` is deprecated and later rejected. Single-
  writer patterns migrate to `ReduceCapture` or `AtomicCapture`.
- Threaded execution gains read, reduction, and atomic captures.
- Device reductions add a wrapper, per-block partial storage, and a final
  combination step.
- Decision 0016's capture bindings are realized through capture specs, starting
  with atomics; guarded captures follow. Decision 0017 should be revised as the
  deferred-application protocol.
- Requirements ECS-05, ECS-17, and ECS-18 change when this decision is accepted.

## Evidence

- Current capture implementation: `src/larecs/capture.mojo`; threaded rejection
  in `_validate_threaded_spec` in `src/larecs/system.mojo`.
- Atomic and guard primitives: `src/larecs/sync.mojo`.
- Related decisions: [0016](0016-kernel-memory-synchronization.md),
  [0017](0017-deferred-kernel-access.md),
  [0019](0019-threaded-host-execution.md),
  [0022](0022-mutable-adapted-resources.md).
