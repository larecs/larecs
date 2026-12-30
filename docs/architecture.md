# ECS architecture

This is a map of the current implementation and its ownership boundaries.
The [requirements](requirements.md) state the contract; [decision records](adr/README.md)
capture choices and reasons. The [user guide](src/guide/_index.md) explains
the API in application code.

| Layer                                           | Responsibility                                                                                     | Implementation                                                                        |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| `World`                                         | Owns ECS state, entity operations, and whole-world execution.                                      | `src/larecs/world.mojo`                                                               |
| `HostStorage`, archetypes, and entity locations | Store component columns by archetype and maintain entity-to-row lookup through structural changes. | `src/larecs/host_storage.mojo`, `src/larecs/archetype.mojo`, `src/larecs/entity.mojo` |
| Queries and filters                             | Select matching archetypes/rows for read-only iteration and kernel access declarations.            | `src/larecs/iteration.mojo`, `src/larecs/filter.mojo`                                 |
| Filtered rows and `EntityAccessor`              | Give kernels, row layout policies, and removal predicates access to the components of a filter.    | `src/larecs/filtered_rows.mojo`                                                       |
| `WorldAccessor`, `KernelContext`, scheduler     | Run ordered application logic and filtered host/device kernels.                                        | `src/larecs/system.mojo`, `src/larecs/scheduler.mojo`                                 |
| Resources and device storage                    | Bind declared resource data and transfer supported component/resource values for device execution.    | `src/larecs/resource.mojo`, `src/larecs/device_storage.mojo`                          |

Queries borrow matching rows under a structural lock. `World` and the
scheduler-provided `WorldAccessor` return an exact-row
[`EntityBatch`](adr/0027-world-owned-execution-and-batches.md) after batch
creation, filtered component mutations, or cluster lookup. Each batch owns one
lock and can perform in-place changes or execute kernels on its current rows. The lock protects
structural validity, while component read/write access is declared by the
filter. Host and device execution share this public model. The device path
[packs selected spans](adr/0002-gpu-system-execution.md) into device
columns and copies written spans back. Kernel row iteration follows the
[grid-stride decision](adr/0003-grid-stride-entity-iteration.md).

## Spatial-locality extension

[Decision 0005](adr/0005-filtered-spatial-row-reordering.md) adds opt-in
clustering functions registered with explicit read-only component filters.
Filters select eligible archetypes by component mask. Explicit user-triggered
maintenance classifies dirty eligible identities using current component values
and cached keys, then permutes entity IDs and all active component columns
together inside each matching archetype and updates entity locations. Archetype identity remains component-based. Maintenance
requires an unlocked world, and applications choose its cadence.
Component writes and kernel/system completion do not implicitly run maintenance.
[Decision 0008](adr/0008-dirty-entity-spatial-classification.md) adopts dirty
classification; [decision 0012](adr/0012-deferred-spatial-maintenance.md)
defines storage-owned full-identity queues, sparse membership and cached keys.
Mutable input exposure and declared host/device writes invalidate conservatively;
structural changes request full rebuilds. Clean calls return without row work.

The registration model prepares for different policies targeting different
archetypes; multiple registrations and overlap resolution remain future work.
The implementation retains one owned row layout policy per world with explicit deferred maintenance. Registration and
maintenance live on `World`; `row_layout.mojo` builds keys and permutations before
`HostStorage` applies typed movement and location repair.
[Decision 0028](adr/0028-row-layout-policies.md) renames the spatial classifier to a
row layout policy whose compile-time mode selects reordering or partitioning.
[Decision 0006](adr/0006-partitioned-spatial-archetype-storage.md) records
cluster-local partitions as an undecided alternative, and
[decision 0007](adr/0007-special-cluster-component.md) records the rejected
special built-in placement component proposal. Track implementation in the
[spatial layout issue](https://github.com/larecs/larecs/issues/355).

## Opt-in partition placement

A component-defined logical archetype remains one transition-graph node. Its
canonical dense store stages creation and structural transitions. With partition
mode registered, explicit maintenance places eligible rows in cluster-local
stores sharing that node and mask, one per cluster key.
`HostStorage._archetypes` is the internal physical-store directory; entity locations and exact selection triples name its
slots and rows. Queries and host/device execution traverse those dense stores through
the existing mask/range machinery. See [decision 0014](adr/0014-growable-cluster-stores.md)
for growth, ownership, swap-removal, reclamation, and maintained membership.

## Execution terminology

Use **host** and **device** for execution roles, memory ownership, capture
bindings, packing, transfers, and copy-back. In the current Larecs backend,
the host is the CPU and the device is a supported GPU accelerator. This follows
the [Mojo GPU package terminology](https://docs.modular.com/mojo/std/gpu/).

Keep **CPU** and **GPU** when identifying hardware, GPU thread/grid facilities,
toolchain requirements, hardware validation, or processor-specific performance
evidence. Larecs APIs use `backend=ExecutionBackend.HOST/HOST_THREADED/DEVICE`,
`DeviceResourceType`, `constrain_device_safe_components`, and
`constrain_device_safe_resources`; see [decision 0023](adr/0023-explicit-execution-backend.md)
for target selection and [decision 0015](adr/0015-host-device-execution-terminology.md)
for the retained beta terminology migration. Preserve exact diagnostics, upstream names (`is_gpu()`,
`std.gpu`, and `max.gpu.host`), hardware test filenames, and benchmark result
identifiers. Terminology clarifications do not change execution behavior or
imply support for additional accelerator backends.
