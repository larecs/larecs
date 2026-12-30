+++
type = "docs"
title = "Share values with resources"
weight = 6
+++

A *resource* is a value that exists once per world, such as the step length.
Store shared values as resources so that kernels and systems can read or change
them. This page covers ordinary resources first. Then it explains how a
portable resource passes owning data, such as a list of samples, to threaded and
device kernels. Finally, it shows how to store results from many kernel
invocations in per-particle output that one caller combines.
[Share time and configuration](../../start/shared_configuration) runs the code
in [](#lst-time), [](#lst-configuration), and [](#lst-resources-world).

:::listing[The `Time` resource]{#lst-time}
{{< example file="particles/configuration.mojo" region="time" >}}
:::

:::listing[The `Configuration` resource and the `ConfigureTime` system]{#lst-configuration}
{{< example file="particles/configuration.mojo" region="configuration" >}}
:::

:::listing[Add both resources to the world]{#lst-resources-world}
{{< example file="particles/configuration.mojo" region="world" >}}
:::

`Time` and `Configuration` are resources. `world.resources.add` stores one
value of each, and `ConfigureTime` changes `Time` through
`context.resources()` before every movement step.

## Define a resource

A resource is a struct that conforms to {{< api ResourceType >}}, which requires
`Copyable` and `Deinitable`. Use `ResourceType` to name this constraint in your
type declaration. A world holds at most one value per resource type.

List every resource type that the world can store in {{< api ResourceTypes >}},
after the world's component types, as in [](#lst-resources-world). The list only
permits a type; `add` stores its value. Calls to `world.resources` with a type
that is not in the list do not compile.

## Add, read, replace, and remove resources

{{< api ResourceStorage >}} manages the world's resources;
[](#tbl-resource-methods) lists its methods.

:::table[`ResourceStorage` methods]{#tbl-resource-methods}
| Method | Effect | Raises when |
| --- | --- | --- |
| {{< api ResourceStorage.add >}} | Inserts values | A type is already present |
| {{< api ResourceStorage.get >}} | Returns a reference to the value | The type is missing |
| {{< api ResourceStorage.set >}} | Replaces existing values | Any type is missing; then no value changes. With `add_if_not_found=True`, it inserts missing types instead. |
| {{< api ResourceStorage.remove >}} | Removes values | A type is missing |
:::

The compiler checks the references that `get` returns:

- You can pass references to different resources mutably to one function, but
  not two references to the same resource.
- A reference ends at the next call that can change the resources or the world,
  such as `add`, `remove`, `world.run`, or `world.add_entity`. Using it
  afterwards does not compile, so call `get` again.
- Calls that change only `world.storage`, such as `world.storage.add_entity`,
  leave the reference valid.

The world stores resource values inline. Moving a world therefore copies their
bytes and invalidates raw pointers to them. Keep large data in a field that owns
heap memory, such as a `List`.

## Declare kernel access

[](#lst-resource-kernel) declares read access to `Time`.

:::listing[A kernel that declares read access to `Time`]{#lst-resource-kernel}
{{< example file="particles/configuration.mojo" region="kernel" >}}
:::

A kernel declares its resources with {{< api Resources >}}, separately from its
component filter. Chain the steps and call the result once, as in
`Resources.read[Configuration].read_write[Time]()`. [](#tbl-resource-access)
lists the declarations.

:::table[Resource declarations and the access they grant]{#tbl-resource-access}
| Declaration | Access through the kernel |
| --- | --- |
| `read[T]` | Read with `get` |
| `read_write[T]` | Read and write with `get` |
| `write[T]` | Write with `set` only, on the host; device kernels reject it |
:::

Every declared resource must exist in the world when you call
{{< api WorldAccessor.run >}}; otherwise `run` raises, even when no entities
match.

Every kernel call in one `run` sees the same resource value. Because one `run`
can call the kernel several times, do not change per-step values inside the
kernel. Change them in a system's `update`, as `ConfigureTime` does.

On the sequential host, a resource can own collections such as a `List`.
[Threaded and device kernels](../execution_backends#compare-target-requirements)
accept only pointer-free resources that own no memory. Threaded kernels must
also declare those resources with `read`.

## Read owning data on any target

Threaded and device kernels accept only pointer-free resources, so they cannot
take an owning collection such as a `List`. A *portable resource* is a
host-owned resource with an adapter. The *adapter* builds a *kernel view* for
each target. A kernel view is a plain value that points to the data on the
kernel's target, while the owner stays on the host.

This section and the next use `Float32` fields and components that conform to
`TrivialRegisterPassable`, so that the kernels also run on devices. The
[portable particle model](../execution_backends#the-portable-particle-model)
explains why.

### Separate the owner from the kernel view

[](#lst-owner-view) defines two sources and a kernel view.

:::listing[The `Samples` and `Grid` sources and the `GridView` kernel view]{#lst-owner-view}
{{< example file="particles/portable_resources.mojo" region="owner_view" >}}
:::

`Samples` is a {{< api BufferResource >}}, the built-in source for a contiguous
buffer of scalars. Its kernel view is {{< api ReadBuffer >}}, which has a length
and bounds-checked indexing. `Grid` is a custom
{{< api DevicePassableResource >}}. It owns a `List` and names the adapter that
creates `GridView`, its kernel view. `GridView` holds a pointer to the samples
and the grid's dimensions, and `last()` reads the final sample. The pointer is
target-local: it refers to host memory in a host run and to device memory in a
device run.

### Prepare the view for each target

A {{< api ResourceAdapter >}} checks the current owner and builds the view for
the target of each call. [](#lst-adapter) shows the adapter for `Grid`.

:::listing[The adapter that builds a `GridView` for each target]{#lst-adapter}
{{< example file="particles/portable_resources.mojo" region="adapter" >}}
:::

- `validate` runs before every call, including calls that match no entities. It
  rejects empty or inconsistent grids, so `last()` never reads out of bounds.
- `bind_host` points the view at the owner's own list; it copies nothing.
- `prepare_device` uploads the samples through {{< api ResourceDeviceCache >}}
  slot 0 and returns a view that points to device memory. The cache keeps the
  device allocation between calls; by default, the samples upload again on every
  call. Use a distinct nonnegative slot per array.

### Request the source type in the kernel

[](#lst-portable-kernel) reads both resources in the movement kernel.

:::listing[A kernel that reads both portable resources]{#lst-portable-kernel}
{{< example file="particles/portable_resources.mojo" region="kernel" >}}
:::

Inside `move`, `get[Samples]()` returns a `ReadBuffer` and `get[Grid]()` returns
a `GridView`, both immutable. Outside a kernel, `world.resources.get[Grid]()`
returns the owning `Grid`. Larecs registers the adapter when you add the source;
there is no separate registration call.

:::listing[Run two steps and edit the grid between them]{#lst-portable-check}
{{< example file="particles/portable_resources.mojo" region="check" >}}
:::

In [](#lst-portable-check), the first step scales movement by `1 + 2` and ends
at `x=0.75`. The edit changes the last grid sample, so the second step scales by
`1 + 3` and ends at `(1.75, 3.5)`.

### Keep sources and views valid during a call

During a call, Larecs holds a *lease* on every bound source to keep the source
alive and in place. Looking up, replacing, or removing a leased source from
inside the call raises. Two rules keep views valid:

- Keep views, their pointers, and references obtained from them inside the
  kernel invocation.
- Do not change, resize, or free the owner through a reference you kept from
  before the call while the call runs.

A lease protects the source's lifetime; it does not synchronize threads.

### Write through an adapter

`GridAdapter` supports reading only, so declare its source with `read`.
`Resources.read_write[Grid]()` fails to compile. An adapter that sets
`supports_mutation` can provide a writable view for sequential host calls. An
adapter that also sets `supports_concurrent_mutation` can provide a writable
view for threaded and device calls. Both are guarantees that the adapter author
makes. Mutable adapters are experimental. The
[scatter example](https://github.com/larecs/larecs/blob/main/examples/scatter_resource.mojo)
shows the hooks and an atomic slot reservation. For most shared output, prefer
per-particle results.

## Coordinate shared writes

Compute one shared result, the total displacement of all particles, without a
data race. Each particle writes its own output in the kernel, and one caller
sums the outputs after `run` returns. This pattern works on every target,
including threaded chunks and device threads, where many invocations run at
once. A resource or a mutable capture, by contrast, is one value that every
invocation would write. [](#lst-displacement-kernel) writes the outputs, and
[](#lst-reduction) sums them.

:::listing[A kernel that writes one output per particle]{#lst-displacement-kernel}
{{< example file="particles/shared_outputs.mojo" region="kernel" >}}
:::

`Displacement` belongs to each particle. `write[Displacement]()` grants set-only
access, so the kernel must `set` the output on every row it visits. No two rows
share an output, so the kernel needs no synchronization on any target.

:::listing[Sum the per-particle outputs after `run`]{#lst-reduction}
{{< example file="particles/shared_outputs.mojo" region="reduction" >}}
:::

`run` is synchronous, so the query sees every written `Displacement`. The
program creates 37 particles, and one caller sums all 37 outputs to
`(9.25, 18.5)`. Nothing writes `total` concurrently. For a parallel reduction,
write partial results to disjoint per-particle or per-group components, then
combine the partial results in a later `run`.

### Update data you own with atomic or guarded values

Use these primitives on storage you own outside the world. [](#lst-primitives)
uses one atomic counter for completed batches and a guarded snapshot for two
fields that readers need to see together.

:::listing[An atomic counter and a guarded snapshot]{#lst-primitives}
{{< example file="particles/shared_outputs.mojo" region="primitives" >}}
:::

{{< api AtomicValue >}} supports only `DType.uint32` and `DType.int32` because
Larecs limits the portable host and device API to 32-bit integer atomics.
`fetch_add` increments and returns the previous value in one operation, so
callers get distinct completion numbers. Relaxed ordering is enough for the
counter itself. To publish other memory through an atomic flag, use a release
store and a matching acquire load where the target supports them.

{{< api Synchronized >}} guards the snapshot. A reader sees both fields under
one guard. An update that meets a reader returns Busy immediately, so the
caller can defer the update. Check `is_acquired` before taking the guard. Scope
exit or `release` frees the guard and lets another caller proceed.

## Run the programs

Run both programs from the repository root with the commands in
[](#lst-run-resources).

:::listing[Run both programs from the repository root]{#lst-run-resources}
```sh
pixi run mojo run -I src examples/particles/portable_resources.mojo
pixi run mojo run -I src examples/particles/shared_outputs.mojo
```
:::

A PASS line for the device means the kernel read both views on the accelerator;
a SKIP line means only the host ran.

## Failures and limits

[](#tbl-resource-failures) lists the common failures and their fixes.

:::table[Shared resource failures]{#tbl-resource-failures}
| Failure | Cause and fix |
| --- | --- |
| `run` raises because `Time` is missing | Add `Time` with `world.resources.add` before you start the scheduler. |
| Compile error on resource access in a kernel | Check the kernel's `Resources` declaration; the component filter does not grant resource access. |
| Compile error: the world does not declare the resource type | Add the type to the `ResourceTypes[...]` list of the world and its scheduler. |
| Compile error when you use a resource reference after `world.run` or another change | The change ended the reference. Call `get` again. |
| `run` raises a grid validation error, even with no matching entities | The owner is invalid. Make the dimensions match the sample count before the call. |
| Compile error: mutable access requires `Adapter.supports_mutation` | The source is declared writable. Declare it with `read`, or implement a writer view. |
| Crash or wrong values from a view pointer | The view points to memory outside the owner or the device cache, or an earlier reference changed the owner during the call. Return owner-backed or cache-backed memory only. |
| Wrong totals from a shared resource or capture | Several invocations wrote one value. Write per-particle output and reduce after `run`. |
| `try_read` or `try_write` returns Busy | Do not spin; defer the work to a later pass. |
| Compile error for an ordering, compare-exchange, or guard on an Apple GPU | Apple devices support only relaxed or acquire loads, relaxed or release stores, and relaxed add and subtract. Use per-particle output instead. |
| Compile error when an `AtomicView` or `SyncView` is in a resource or capture | Views do not transfer to kernels. Use per-particle output, or a mutable adapter that manages its own atomic buffer. |
| Ordinary data written next to a relaxed counter is not visible | Relaxed operations order nothing else. Use release stores and acquire loads to publish data. |
:::

## Complete programs

[](#lst-portable-program) and [](#lst-shared-outputs-program) are the complete
programs.

:::listing[The complete portable resources program]{#lst-portable-program}
{{< example file="particles/portable_resources.mojo" full=true >}}
:::

:::listing[The complete shared outputs program]{#lst-shared-outputs-program}
{{< example file="particles/shared_outputs.mojo" full=true >}}
:::

## Next steps

[Run kernels on threads and devices](../execution_backends) runs these kernels
concurrently and skips uploads of unchanged sources.
