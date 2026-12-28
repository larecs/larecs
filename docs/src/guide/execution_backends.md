+++
type = "docs"
title = "Run kernels on threads and devices"
weight = 7
+++

By default, {{< api WorldAccessor.run >}} calls a kernel sequentially on the
host. This page shows how to:

- Split one call across host worker threads.
- Run a kernel on an accelerator such as a GPU.
- Pass step-local values to a kernel.
- Skip device uploads of unchanged data.

Threaded execution, device execution, device-copy reuse, and named captures are
experimental.

Start with [Update entities with systems and kernels](../systems_kernels) and
[Share time and configuration](../../start/shared_configuration).

## Choose a target

[](#tbl-choose-target) summarizes when to use each execution target.

:::table[When to use each execution target]{#tbl-choose-target}
| Target | Use it when | Call form |
| --- | --- | --- |
| Sequential host (default) | Neither of the other cases applies, or the kernel needs components or resources that the other targets reject | `context.run[move]()` |
| Threaded host | One kernel call covers many independent rows and dominates a step | `context.run[move, backend=ExecutionBackend.HOST_THREADED]()` |
| Device | The kernel does enough arithmetic per entity to outweigh copying data to the device and back | `context.run[move, backend=ExecutionBackend.DEVICE]()` |
:::

The targets differ in the data and kernels they accept. See
[Compare target requirements](#compare-target-requirements) for the full list.

A *thin kernel* is a named `def` function that `run` receives as a compile-time
parameter, as in `context.run[move]()`. A thin kernel captures no local
variables. Every target is synchronous, so `run` returns only after all
invocations finish. On a device, `run` also waits until written data is back on
the host. A failed call does not roll back writes that already happened.

On every target, a row's `idx` counts from zero within one invocation. As a
result, the same entity can have a different `idx` in the next call. Identify
entities with {{< api Entity >}} handles. Do not index shared output with `idx`.

## The portable particle model

Every program on this page uses the same variant of the particle types, shown in
[](#lst-portable-model).

:::listing[The portable particle model]{#lst-portable-model}
{{< example file="particles/device.mojo" region="model" >}}
:::

This model differs from the first simulation in two ways, both needed for device
execution:

- The fields are `Float32`, because Apple GPUs have no 64-bit floating-point
  arithmetic. The host runs use `Float32` too, so host and device compute the
  same values.
- `Position` and `Velocity` conform to `TrivialRegisterPassable`, which makes
  them trivially copyable and trivially deletable. Device execution requires
  these properties for every component that a kernel accesses, because Larecs
  copies those components to the device byte by byte. Pointers that a component
  holds must refer to device-accessible memory.

Threaded host execution needs neither change. It accepts any component whose
fields hold no pointers and own no memory, such as the `Float64` types from the
first simulation. `Time` needs no trait on any target, because Larecs checks
resources by their fields.

## Run threaded host kernels

Split one movement call into chunks that run concurrently on host worker
threads. When a single kernel call covers many independent rows and dominates a
step, use threaded execution. Larecs splits only the rows of one call.
Systems still run one after another in registration order.
[](#lst-threaded-kernel) shows the kernel.

:::listing[The movement kernel for threaded execution]{#lst-threaded-kernel}
{{< example file="particles/threaded.mojo" region="kernel" >}}
:::

Each row writes only its own `Position`, so no two chunks write the same data.
`Resources.read[Time]()` declares `Time` read-only, so all chunks share one
immutable value. Opt in for one call with
`backend=ExecutionBackend.HOST_THREADED`, as in [](#lst-threaded-system).

:::listing[Opt in to threaded execution for one call]{#lst-threaded-system}
{{< example file="particles/threaded.mojo" region="system" >}}
:::

Then give the scheduler more than one worker, as in [](#lst-threaded-check).

:::listing[Give the scheduler four workers and compare the results]{#lst-threaded-check}
{{< example file="particles/threaded.mojo" region="check" >}}
:::

{{< api ThreadedExecutionConfig >}} sets the number of tasks that Larecs
submits per call, not reserved cores. `chunks_per_worker=2` targets two chunks
per worker. `min_parallel_rows=0` removes the row cutoff, so the 4097 particles
split into chunks.

The driver runs the same two steps in three modes: sequentially, threaded with
one worker, and threaded with four workers. Each mode uses a fresh world. The
driver checks that every particle ends at `(0.5, 1.0)`.

### How Larecs splits the rows

A [physical store](../data_model#declare-the-worlds-component-types) is the
contiguous rows that hold entities with the same components. Larecs splits each
matching physical store into *kernel chunks*. Each kernel chunk is a contiguous
row range passed to one kernel invocation. Workers claim chunks in an
unspecified order. Chunking changes what code outside the row loop sees:

- Code before or after the `for` loop runs once per chunk, not once per store.
- A row's `idx` restarts at zero in each chunk.
- Work that reads rows of other chunks needs a later `run`.

The default configuration has one worker, four chunks per worker, and a cutoff
of 65,536 matched rows. With one worker, or with fewer matched rows than
`min_parallel_rows`, a `backend=ExecutionBackend.HOST_THREADED` call runs
sequentially, once per physical store. Keep
`backend=ExecutionBackend.HOST_THREADED` in the system. Set the worker budget
per world. The compile-time eligibility checks apply either way.

Each threaded call takes one structural lock in addition to any locks already
held, even when it runs sequentially. A structural lock keeps rows in place, but
it does not serialize threads, so shared state still needs a race-free write
strategy, as in [Coordinate shared writes](../shared_resources#coordinate-shared-writes).

## Execute on a device

Run the same movement kernel on an accelerator. Check that it produces the same
positions as the host. When a kernel does enough arithmetic per particle to
outweigh copying data to the device and back, use device execution. It
needs the repository's pinned Mojo and MAX environment and a supported
accelerator. [](#lst-device-kernel) and [](#lst-device-system) show the kernel
and the system.

:::listing[The movement kernel for device execution]{#lst-device-kernel}
{{< example file="particles/device.mojo" region="kernel" >}}
:::

:::listing[A system specialized by execution backend]{#lst-device-system}
{{< example file="particles/device.mojo" region="system" >}}
:::

`Move[ExecutionBackend.DEVICE]()` runs `move` on the device.
`Move[ExecutionBackend.HOST]()` runs `move` sequentially on the host, which is
also the default when you omit `backend`. The {{< api ExecutionBackend >}}
value is a compile-time parameter, so each system specialization runs on one
target.

### Let the filter decide what moves

Larecs copies only the data that the kernel declares. For each call, Larecs
takes three steps:

1. Larecs packs the matching rows of every physical store into contiguous device
   columns.
2. It runs the kernel once over all packed rows.
3. It copies written columns back to their original rows.

![Readable Position and Velocity ranges pack from two host stores into device columns; only written Position scatters back after synchronization.](/images/device-transfer.svg)

*Access declarations determine transfer directions.*

[](#tbl-device-transfers) lists the transfers for each declaration.

:::table[Device transfers for each access declaration]{#tbl-device-transfers}
| Declaration | Upload before the kernel | Copy back after the kernel |
| --- | --- | --- |
| `read_write[Position]` | Yes | Yes |
| `read[Velocity]`, `Resources.read[Time]` | Yes | No |
| `write[T]` | No; the kernel must `set` every row it visits | Yes |
:::

Rows that the filter does not match stay untouched. When no rows match, Larecs
still validates the declared resources, but it allocates, uploads, and launches
nothing.

### Compare the device with the host

The driver in [](#lst-device-parity) runs two steps on 37 moving particles and
one unmatched marker. It runs the steps once per target, each in a fresh world.

:::listing[Compare device and host results]{#lst-device-parity}
{{< example file="particles/device.mojo" region="parity" >}}
:::

Every mover ends at `(0.5, 1.0)`, while the marker stays at `(-3, -3)`. The
device sums match the host sums. `backend=ExecutionBackend.DEVICE` never falls
back to the host. Without a usable accelerator, `run` raises, even when no rows
match. To choose a target at run time, branch on `has_accelerator()` and call
each specialization explicitly, as [](#lst-device-parity) does.

### How device threads visit rows

On the host, a kernel invocation covers one physical store or one kernel chunk.
On a device, one launch covers all packed rows, and each device thread runs the
kernel body. The `for` loop over the context uses *grid-stride iteration*. Each
thread starts at its global thread index and advances by the total number of
launched threads. Together, the threads visit every row exactly once.

![Sequential host calls each matching store, threaded host calls disjoint chunks, and device threads stride through packed matching rows.](/images/execution-mapping.svg)

*One row loop, three invocation mappings.*

Code outside the `for` loop runs once per device thread. A row's `idx` is its
offset in the packed rows.

## Pass local values to kernels

Give the kernel a step-local scale and get a particle count back without storing
either value as a resource. If the kernel runs only sequentially on the host,
use a lexical closure. If it must also run on a device, use named captures.
Threaded execution accepts neither option, so pass its inputs through read-only
resources or components.

### Borrow locals with a closure on the host

A *lexical closure* is a `def` nested inside another function. The closure names
the local variables that it uses in a capture list, as in [](#lst-closure).

:::listing[A lexical closure that borrows a scale and a counter]{#lst-closure}
{{< example file="particles/lexical_closure.mojo" region="closure" >}}
:::

The capture list `{imm scale, mut visits}` borrows `scale` read-only and
`visits` mutably. `context.run(move)` selects the overload that takes a callable
value. This overload runs only sequentially on the host. Larecs calls `move` once
per matching physical store, and `visits` increases once per row.

:::listing[Check the positions and the visit count]{#lst-closure-check}
{{< example file="particles/lexical_closure.mojo" region="check" >}}
:::

In [](#lst-closure-check), the extra `Int32` component gives `climber` its own
physical store. As a result, `move` runs twice, and `visits` counts rows across
both calls.

### Bind named captures to a thin kernel

Import {{< api experimental.Captures Captures >}},
{{< api experimental.ReadCapture ReadCapture >}},
{{< api experimental.MutCapture MutCapture >}},
{{< api experimental.read_capture read_capture >}}, and
{{< api experimental.mut_capture mut_capture >}} from
[`larecs.experimental`](/larecs/experimental/). These APIs are experimental. A
declaration gives each capture a name and a type, as in
[](#lst-captures-kernel).

:::listing[A thin kernel with named captures]{#lst-captures-kernel}
{{< example file="particles/captures.mojo" region="kernel" >}}
:::

`scale` is read-only, and `processed` is mutable. All invocations share
`processed`. Sequential host invocations can each add their count. On the
device, only the thread with global index zero writes, so there is no race.

:::listing[Bind the captures when running the kernel]{#lst-captures-system}
{{< example file="particles/captures.mojo" region="system" >}}
:::

[](#lst-captures-system) binds the captures. A binding's name matches its
declaration, so the bindings can appear in either order. Use distinct values for
mutable bindings, because the compiler does not prove that they refer to
separate storage. Inside the kernel, you can pass different captures mutably to
one function, but passing one capture mutably twice does not compile. Larecs
borrows the values for one call. On a device, Larecs
uploads the bindings and copies mutable values back before `run` returns.

## Reuse unchanged device copies

Skip uploading data that has not changed since the last device call. Once the
kernel matches the host and a measurement shows that uploads matter, use
device-copy reuse. Reuse is off by default, and you set it per world. Written
outputs still copy back after every call.

The kernel and system stay unchanged. Enable reuse on the world with
{{< api World.reuse_device_copies >}}, as in [](#lst-copy-reuse).

:::listing[Enable device-copy reuse and run a sequence of steps]{#lst-copy-reuse}
{{< example file="particles/copy_reuse.mojo" region="sequence" >}}
:::

Larecs keeps a *revision* for each resource and for each component column of a
physical store. It advances the revision whenever the host may have changed that
data. A *device copy* is the bytes already on the device. Larecs records the
revision that a device copy was made from. With reuse enabled, a device call
uploads a resource or column only when that recorded revision differs from the
current one. In [](#lst-copy-reuse):

- `read` calls leave the revisions unchanged, so the second step reuses every
  input.
- `get` through mutable storage advances the revision whether or not you write.
  As a result, the step after `get[Time]().delta = 0.5` uploads `Time` again.
- A successful device call leaves the written `Position` current on both sides,
  so the next call can skip its upload too.

![First use uploads, an unchanged revision reuses bytes, and a tracked write or explicit invalidation makes the next call upload again; allocation capacity persists.](/images/device-copy-reuse.svg)

*Retained capacity does not prove that its contents are current.*

Structural changes, row layout maintenance, and kernels that declare writes also
advance revisions. Larecs reuses a component copy only for the same contiguous
row range at the same packed offset. As a result, alternating filters or batches
can cause uploads of unchanged values.

### Invalidate a write Larecs cannot see

Larecs advances a revision when you call `get`, not when you later write through
the reference that `get` returned. For resources, the compiler rejects a
reference that you use after a run. A raw pointer avoids that check:
[](#lst-copy-reuse) casts `time_ptr` to an untracked origin, keeps it across a
run, and then writes through it, so Larecs cannot see that write.
`scheduler.world.resources.invalidate_device[Time]()` marks the device copy of
`Time` stale. For writes through raw pointers to several resources or columns,
{{< api World.invalidate_device_copies >}} marks every device copy stale.
To avoid the problem, reacquire references with `get` after each run.

:::listing[Compare host, default device, and reuse results]{#lst-copy-reuse-check}
{{< example file="particles/copy_reuse.mojo" region="check" >}}
:::

[](#lst-copy-reuse-check) checks that the host, default device transfers, and
device transfers with reuse all end at `(4.5, 7.0)`.
`world.reuse_device_copies(False)` discards the reuse records. The next device
call then uploads every input again.

## Run kernels on a world or batch

Call {{< api World.run >}} to run a kernel outside a system. For a threaded
call, pass `execution_config` to set the worker and chunk counts. Calls through
`WorldAccessor.run` use the scheduler's settings.

A [batch](../structural_changes#select-exactly-the-entities-you-change) is an
`EntityBatch`. {{< api EntityBatch.run >}} runs only on batch members that match
the kernel filter. A batch from a `WorldAccessor` inherits the scheduler's
settings. For a threaded batch call, pass `execution_config` to override the
defaults for that call. A device call packs only the matching rows.

## Run the programs

Run each stage from the repository root with the commands in
[](#lst-run-backends).

:::listing[Run each stage from the repository root]{#lst-run-backends}
```sh
pixi run mojo run -I src examples/particles/threaded.mojo
pixi run mojo run -I src examples/particles/device.mojo
pixi run mojo run -I src examples/particles/lexical_closure.mojo
pixi run mojo run -I src examples/particles/captures.mojo
pixi run mojo run -I src examples/particles/copy_reuse.mojo
```
:::

A PASS line for the device means that the kernel ran on the accelerator and
matched the host. A SKIP line means that this machine has no supported
accelerator, so only the host ran.

## Compare target requirements

[](#tbl-backend-contracts) compares what each target accepts and how often it
runs the kernel.

:::table[What each execution target accepts and how often it runs the kernel]{#tbl-backend-contracts}
| Contract | Sequential host | Threaded host | Device |
| --- | --- | --- | --- |
| Kernel | Thin kernel or lexical closure | Thin kernel without captures | Thin kernel |
| Accessed components | Any `ComponentType`, including owning ones | Pointer-free values that own no memory | Trivially copyable and trivially deletable values |
| Ordinary resources | Any declared access | `read` only, pointer-free values | `read` or `read_write`, pointer-free values |
| Owning resource data | Ordinary resource | [Portable resource](../shared_resources#read-owning-data-on-any-target) | Portable resource |
| Named captures | Read and mutable bindings | Rejected | Read and mutable bindings |
| Kernel invocations | One per matching physical store | One per kernel chunk | One launch over all matching rows |
:::

## Failures and limits

[](#tbl-backend-failures) lists the common failures and their fixes.

:::table[Execution backend failures]{#tbl-backend-failures}
| Failure | Cause and fix |
| --- | --- |
| `Threaded components require pointer-free trivial plain values` | An accessed component holds a pointer or owns memory. Remove it from the filter, or keep that data in a portable resource. |
| `Threaded resources require explicit read access` | The kernel declares an ordinary resource writable, for example with `Resources.read_write[Time]()`. Declare it with `read`, or write per-particle output. |
| `Threaded resources require pointer-free plain values or DevicePassableResource adapters` | A `read` resource owns memory or holds a pointer. Use a [portable resource](../shared_resources#read-owning-data-on-any-target). |
| `ThreadedExecutionConfig` raises | `workers` and `chunks_per_worker` must be positive, their product must fit in an `Int`, and `min_parallel_rows` must not be negative. |
| Structural lock exhaustion in a threaded call | Live queries and batches, even empty ones, hold the other locks. End those you no longer need. |
| `run` raises that DEVICE requires accelerator support or a working device context | No usable accelerator. Fix the toolchain or select `ExecutionBackend.HOST`; there is no fallback. |
| Compile error: every accessed component type must be device-safe | Give the component trivial copy and destruction, for example by conforming to `TrivialRegisterPassable`. Only accessed components are checked. |
| Compile error: device resources require pointer-free trivial plain values | The resource owns memory. Use a portable resource. |
| Compile error: device write-only resources are unsupported | Declare an ordinary device resource with `read` or `read_write`. |
| Compile error for a lexical closure with `DEVICE` or `HOST_THREADED` | Lexical closures run only sequentially on the host. Use named captures for a device. |
| Compile error on a capture binding | Supply one binding per declared name with the matching type and mutability. |
| Wrong result from a mutable capture | The binding provides no synchronization. Use one writer, or [per-particle output](../shared_resources#coordinate-shared-writes). |
| The device reads old values with reuse enabled | A write went through a raw pointer or a component reference kept from before a run. Reacquire references with `get` after each run, or invalidate the copy. |
| `run` raises about a missing resource, even with no matching rows | Add every declared resource during setup. |
| No speedup | Dispatch, transfers, and preparation cost time. Measure complete steps before you keep a target or change the threaded cutoff. |
:::

If a device transfer or synchronization fails, Larecs discards outputs that it
has not yet written to the host. When completion stays unknown, the world
rejects further execution, so you must replace the world.

## Complete programs

The complete programs are [](#lst-threaded-program) (threaded host),
[](#lst-device-program) (device), [](#lst-closure-program) (lexical closure),
[](#lst-captures-program) (named captures), and [](#lst-copy-reuse-program)
(device-copy reuse).

:::listing[The complete threaded execution program]{#lst-threaded-program}
{{< example file="particles/threaded.mojo" full=true >}}
:::

:::listing[The complete device execution program]{#lst-device-program}
{{< example file="particles/device.mojo" full=true >}}
:::

:::listing[The complete lexical closure program]{#lst-closure-program}
{{< example file="particles/lexical_closure.mojo" full=true >}}
:::

:::listing[The complete named captures program]{#lst-captures-program}
{{< example file="particles/captures.mojo" full=true >}}
:::

:::listing[The complete device-copy reuse program]{#lst-copy-reuse-program}
{{< example file="particles/copy_reuse.mojo" full=true >}}
:::

## Next steps

- [Share values with resources](../shared_resources) reads owning collections
  on the device and combines results from many invocations.
- [Maintain particle locality](../spatial_locality) groups nearby particles in
  memory.
