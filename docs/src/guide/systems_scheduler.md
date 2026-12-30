+++
type = "docs"
title = "Systems and the scheduler"
weight = 60
+++

A key feature of entity-component systems is that
operations on the entities are organized in systems,
which operate independently from one another and can
be added or removed as required.

## Systems

Systems are the principal way to mutate the state of the ECS. Application
logic that creates or removes entities, changes components, or updates
resources should generally live in a system, where the scheduler can run it
in a defined order with access to the appropriate context.

Systems are structs implementing the {{< api System >}} trait, so they can
retain state between calls. A system implements
{{< api System.update update >}}, which is called at every step of the ECS run.
It can also override the default no-op
{{< api System.initialize initialize >}} and
{{< api System.finalize finalize >}} methods, which run before and after the
update loop.

Each lifecycle method receives a {{< api WorldAccessor >}} from the scheduler.
It exposes the world's entity operations, queries, and resources. The system
calls {{< api WorldAccessor.run >}} to delegate a kernel to the world. The kernel
receives a {{< api KernelContext >}} for the matching rows.

```mojo {doctest="guide_systems_scheduler" global=true}
from larecs import (
    ResourceTypes,
    ComponentTypes,
    ExecutionBackend,
    World,
    System,
    WorldAccessor,
    KernelContext,
    Components,
    Resources,
    ResourceType,
)

@fieldwise_init
struct Time(ResourceType, TrivialRegisterPassable):
    var delta: Float32

# This kernel writes Position and reads Velocity for every matching entity.
# Move.update invokes it through the system's WorldAccessor below.
comptime move_resources = Resources.read_write[Time]()

def move_entities(
    context: KernelContext[
        Components.read_write[Position].read[Velocity](), move_resources
    ]
):
    ref time = context.resources.get[Time]()
    for entity in context:
        ref pos = entity.get[Position]()
        ref vel = entity.get[Velocity]()
        pos.x += vel.dx * time.delta
        pos.y += vel.dy * time.delta

@fieldwise_init
struct Move(System):

    # This is executed once at the beginning
    def initialize(mut self, mut context: WorldAccessor[...]) raises:
        # We do not need to do anything here
        pass

    # This is executed in each step
    def update(mut self, mut context: WorldAccessor[...]) raises:
        # Move all entities with a position and velocity
        context.run[move_entities]()

    # This is executed at the end
    def finalize(mut self, mut context: WorldAccessor[...]) raises:
        # We do not need to do anything here
        pass
```

`entity.get[T]()` returns a mutable reference for components declared with
`read_write` or `write`, and an immutable one for `read`. Each component has
its own origin within the kernel context, so passing one component mutably
twice into the same call is a compile error, also from nested loops over the
context. Different components can be passed mutably together.

> [!Note]
> `WorldAccessor[...]` uses `...` to let the compiler infer the context's
> world origin and component types from where the system is used.

## Scheduler

The {{< api Scheduler >}} is responsible for executing the systems
in the correct order. A `Scheduler` contains a {{< api World >}} instance
and a list of systems. The scheduler has
{{< api Scheduler.initialize initialize >}},
{{< api Scheduler.update update >}}, and {{< api Scheduler.finalize finalize >}}
methods, which call the respective functions of all
registered systems in the order they are added to the scheduler.
In addition, the scheduler has a {{< api Scheduler.run run >}}
method, which initializes the systems, calls their `update` methods a requested
number of times, and then finalizes them.

To construct an example of a scheduler, let us define
further systems for adding entities and logging their positions.

```mojo {doctest="guide_systems_scheduler" global=true hide=true}
@fieldwise_init
struct Position(Copyable):
    var x: Float32
    var y: Float32

@fieldwise_init
struct Velocity(Copyable):
    var dx: Float32
    var dy: Float32
```

```mojo {doctest="guide_systems_scheduler" global=true}
@fieldwise_init
struct AddMovers[count: Int](System):

    # This is executed once at the beginning
    def initialize(mut self, mut context: WorldAccessor[...]) raises:
        _ = context.add_entities(
            Position(0, 0), Velocity(1, 0), count=Self.count
        )

    # This is executed in each step
    def update(mut self, mut context: WorldAccessor[...]) raises:
        # We do not need to do anything here
        pass

    # This is executed at the end
    def finalize(mut self, mut context: WorldAccessor[...]) raises:
        # We do not need to do anything here
        pass

@fieldwise_init
struct Logger[interval: Int](System):

    var _logging_step: Int

    def __init__(out self):
        self._logging_step = 0

    def _print_positions(self, mut context: WorldAccessor[...]) raises:
        for entity in context.query[Components.read_write[Position, Velocity]()]():
            ref pos = entity.get[Position]()
            print("(", pos.x, ",", pos.y, ")")

    # This is executed once at the beginning
    def initialize(mut self, mut context: WorldAccessor[...]) raises:
        print("Starting with", len(context.query[Components.read_write[Position, Velocity]()]()),
              "moving entities.")

    # This is executed in each step
    def update(mut self, mut context: WorldAccessor[...]) raises:
        if not self._logging_step % self.interval:
            print("Current Mover positions:")
            self._print_positions(context)
        self._logging_step += 1

    # This is executed at the end
    def finalize(mut self, mut context: WorldAccessor[...]) raises:
        print("Final positions:")
        self._print_positions(context)
```

Now we can create a scheduler and add the systems to it.
Import the scheduler struct:

```mojo {doctest="guide_systems_scheduler" global=true}
from larecs import Scheduler
```

Create and run the scheduler:

```mojo {doctest="guide_systems_scheduler" global=true}
def main() raises:
    # Create a scheduler
    var scheduler = Scheduler[
        ComponentTypes[Position, Velocity], ResourceTypes[Time]
    ]()

    # Add every resource required by a kernel before it can run
    scheduler.world.resources.add(Time(1.0))

    # Add the systems to the scheduler
    scheduler.add_system(AddMovers[10]())
    scheduler.add_system(Move())
    scheduler.add_system(Logger[2]())

    # Run the scheduler for 10 steps
    scheduler.run(10)
```

## Resources in kernels

Systems may access the world's resource storage directly through
`context.resources()`, for example when adding a resource during
`initialize`. The example above adds `Time` before `Move` runs and declares it
in the kernel's `Resources.read_write[Time]()` list. See
[Resources](../resources#using-resources-in-kernels) for the complete kernel
API, missing-resource behavior, mutation semantics, and runnable examples.

## Migrate standalone and scheduled code

| Before | Use |
| --- | --- |
| `var context = SystemContext(world)` followed by `context.run[kernel]()` | `world.run[kernel]()` |
| `context.run(kernel)` on a standalone context | `world.run(kernel)` for a host closure |
| `World(execution_config=config)` | Use `Scheduler(execution_config=config)` for scheduled kernels. Pass `execution_config=config` to each standalone threaded `world.run` call. |
| `SystemContext(world, execution_config=config)` | Pass `execution_config=config` to each threaded `world.run` call. |
| `mut context: SystemContext[...]` in a system lifecycle method | `mut context: WorldAccessor[...]` |
| `EntitySelection` in a type annotation | `EntityBatch` |

For standalone entity changes and queries, call the corresponding `World`
methods. For standalone component access by entity handle, use
`world.storage.get[T](entity)` or `world.storage.set(entity, ...)`. In scheduled
code, use `context.query[filter]()` for read-only component access and
`context.run` with a writable kernel filter for updates. Access resources
through `world.resources` in standalone code and `context.resources()` in systems. See
[Adding and removing entities](../adding_and_removing_entities) for batch
lifetimes and [decision 0027](../../adr/0027-world-owned-execution-and-batches.md)
for the API change.

## Threaded host execution (experimental)

Select `ExecutionBackend.HOST_THREADED` on each threaded call. Pass
`execution_config=ThreadedExecutionConfig(...)` to the scheduler for scheduled
runs or to {{< api World.run >}} for one standalone invocation.

```mojo {doctest="guide_threaded_execution" global=true}
from larecs import ExecutionBackend, ComponentTypes
from larecs import World, KernelContext, Components, ThreadedExecutionConfig


def increment_threaded(rows: KernelContext[Components.read_write[Int32]()]):
    """Increments each row in one prepared range.

    Args:
        rows: Disjoint host range with chunk-local indices.
    """
    for row in rows:
        row.get[Int32]() += 1


def threaded_example() raises:
    """Runs the same kernel sequentially and on the shared CPU runtime.

    Raises:
        Error: If configuration or execution preparation fails.
    """
    var world = World[ComponentTypes[Int32]]()
    _ = world.storage.add_entities(Int32(0), count=65_536)
    world.run[increment_threaded, backend=ExecutionBackend.HOST_THREADED](
        execution_config=ThreadedExecutionConfig(workers=4)
    )
    world.run[increment_threaded]()
```

```mojo {doctest="guide_threaded_execution" hide=true global=true}
def main() raises:
    """Runs the threaded execution example.

    Raises:
        Error: If execution fails.
    """
    threaded_example()
```

`ThreadedExecutionConfig()` defaults to one worker, four target chunks per
worker, and a 65,536 matched-row cutoff. Custom construction requires `workers`;
`chunks_per_worker` and `min_parallel_rows` are optional. Worker and chunk counts
must be positive, the cutoff nonnegative, and their product representable.
`min_parallel_rows=0` disables the row cutoff. Invalid settings raise an error.
Scheduled accessors and the batches they return inherit the scheduler's settings.
Batches returned by `World` use the library defaults. Pass `execution_config`
to `EntityBatch.run` to override its settings for one call. The worker budget
limits tasks submitted to MAX's shared runtime.

The engine splits each physical store or exact batch range independently,
including partition and staging stores. Rows outside the batch remain untouched. Workers claim jobs
dynamically. Each row executes once, and the call joins all workers before
returning. Systems and successive kernel calls retain their sequential order.

Ordinary calls keep existing whole-range sequential behavior. Explicit threaded
calls also use whole ranges when there is one worker or fewer matched rows than
the cutoff, after validating threaded eligibility. Empty matches invoke no
kernel. Only parallel dispatch introduces chunking: invocation order is
unspecified, local indices restart in each chunk, and code outside the entity
loop runs once per chunk. Kernels must tolerate these changes when the cutoff
or worker settings change; cross-chunk dependencies require a later run.
`KernelContext.thread_count` remains one within each host chunk; it does not
report the configured worker-task budget.

The initial engine accepts nonraising thin kernels, pointer-free plain-value
accessed components, and explicit `Resources.read[T]()` resources.
Reflection cannot inspect `StaticTuple` or `InlineArray` storage, so a type
holding such a field of scalars must conform to `PlainValue` to declare that it
holds no pointers; Larecs trusts the declaration. Ordinary
read resources must also be plain values; heap-backed resources use adapter
views, bound once on the caller and shared until join. Adapted resources may be
declared `write` or `read_write` when their adapter declares
`supports_concurrent_mutation`; see
[mutable adapted resources](../resources#mutable-adapted-resources-experimental).
Unaccessed owning components do not prevent threading. Other mutable resources,
explicit captures, and lexical closures are rejected even on whole-range fallback.

Every explicitly threaded call acquires an additional structural lock, including
whole-range fallback and calls on an already locked selection. Exhausting the
world's lock slots raises before execution; the selection's own lock remains
held. Ordinary sequential calls retain their existing lock behavior.

Keep the world confined to one coordinating caller. Reentrant execution and
structural mutation during a threaded call are rejected; copying, moving,
replacing, or destroying an active world aborts. Escaped aliases must not mutate
resource backing data or invalidate component storage. Avoid mutable globals
and non-thread-safe callees: signature and representation checks cannot prove
an arbitrary kernel safe. Overlapping selected ranges are rejected before dispatch.
All fallible preparation completes before spatial invalidation and row writes;
fatal worker/runtime failures have no recovery or rollback guarantee.

Linux correctness tests exercise actual worker overlap. The overlap check
uses a Python test probe to skip hosts with fewer than two available CPUs,
accounting for process affinity and inherited Linux cgroup v1/v2 CPU quotas.
Fractional quotas round down; a skip does not establish concurrency coverage.
macOS arm64 validation and performance measurements remain pending, so this
engine is experimental.

## Capturing host kernels

Pass a closure as an argument to `world.run(kernel)` to borrow surrounding
values on the host. Use `imm` for read-only captures and `mut` for values the
kernel updates. Capturing kernels may also declare required resources.

If Mojo 1.0 reports an invalid redefinition for two capturing kernels with
different resource declarations, use distinct names for their context arguments.

```mojo {doctest="guide_cpu_captures" global=true}
from larecs import (
    ResourceTypes,
    World,
    KernelContext,
    Components,
    Resources,
    ResourceType,
    ComponentTypes,
)
from std.testing import assert_equal

@fieldwise_init
struct Offset(ResourceType):
    var value: Int32

def main() raises:
    var world = World[ComponentTypes[Int32], ResourceTypes[Offset]]()
    world.resources.add(Offset(2))
    var entity = world.storage.add_entity(Int32(4))
    var factor: Int32 = 3
    var visits = 0

    def scale_rows(
        rows: KernelContext[Components.read_write[Int32](), Resources.read_write[Offset]()]
    ) {imm factor, mut visits}:
        """Updates matching rows and counts visits.

        Args:
            rows: Components and resources available to the kernel.
        """
        for row in rows:
            row.get[Int32]() = row.get[Int32]() * factor + rows.resources.get[Offset]().value
            visits += 1

    world.run(scale_rows)
    assert_equal(visits, 1)
    assert_equal(world.storage.get[Int32](entity), 14)
```

Execution is synchronous: changes to mutable captures are visible after
`run` returns. The kernel runs once per matching dense physical store and visits only
that store's rows. With a `GROUPING` row layout, each cluster store contributes
a separate host invocation. Do not structurally modify the world from a captured
alias while those rows are being processed.

## Passing host-local values to a device kernel

> [!Warning]
> Kernel captures are experimental. Import them from `larecs.experimental`,
> which the stable API guarantee does not cover. Mutable captures can alias
> until disjoint origins land
> ([#333](https://github.com/larecs/larecs/issues/333)).

Declare named captures with {{< api "experimental/Captures" "Captures" >}}, using
{{< api "experimental/ReadCapture" "ReadCapture" >}} for inputs and
{{< api "experimental/MutCapture" "MutCapture" >}} for values that
must be copied back. Bind host locals with
{{< api "experimental/read_capture" "read_capture" >}} and
{{< api "experimental/mut_capture" "mut_capture" >}} when calling `run`. Inside the kernel,
`context.capture.get["name"]()` returns a reference with the declared access.
The declaration, the binding, and the access share the compile-time name, so
captures of the same value type stay distinct and neither the declaration order
nor the binding order changes which value a name reads.

```mojo {doctest="guide_gpu_captures" global=true hide=true}
# SKIP_ASAN
# SKIP_DEBUG
```

```mojo {doctest="guide_gpu_captures" global=true}
from larecs import (
    ComponentTypes,
    ExecutionBackend,
    World,
    KernelContext,
    Components,
)
from larecs.experimental import (
    Captures,
    ReadCapture,
    MutCapture,
    read_capture,
    mut_capture,
)
from max.gpu import global_idx
from std.sys import has_accelerator
from std.sys.info import is_gpu
from std.testing import assert_equal

comptime locals_spec = Captures[
    ReadCapture["factor", Int32], MutCapture["processed", Int32]
]()

def scale(
    context: KernelContext[Components.read_write[Int32](), captures=locals_spec]
):
    """Scales components and reports the number of processed entities.

    Args:
        context: Matching rows and the explicitly bound host-local values.
    """
    for entity in context:
        entity.get[Int32]() *= context.capture.get["factor"]()

    # The output is shared by all threads: only one GPU thread updates it.
    comptime if is_gpu():
        if global_idx.x != 0:
            return
    context.capture.get["processed"]() += context.length

def main() raises:
    """Demonstrates input transfer and synchronous copy-back.

    Raises:
        Error: If setup, execution, or a result check fails.
    """
    comptime if has_accelerator():
        var world = World[ComponentTypes[Int32]]()
        var entity = world.storage.add_entity(Int32(4))
        var factor: Int32 = 3
        var processed: Int32 = 0
        world.run[scale, backend=ExecutionBackend.DEVICE](
            read_capture["factor"](factor),
            mut_capture["processed"](processed),
        )
        assert_equal(world.storage.get[Int32](entity), 12)
        assert_equal(processed, 1)
```

The example runs on machines with an accelerator. Each invocation uploads
the current bound values. Mutable captures are shared device allocations, and
their final values are copied back to the original host locals before `run`
returns. Read-only captures are not downloaded and cannot
be written through `get`. Empty matches leave captures unchanged. Captures
need no entry in the world's resource storage and can coexist with required
resources.

Every declared capture needs exactly one binding with its name, and the value
type and mutability must match the declaration. Repeating a declared name,
using an undeclared name, and omitting a binding are compile errors that name
the capture.
Bindings borrow their locals, so the borrow checker rejects conflicting
read-only and mutable bindings to the same value. Neither a capture reference
nor its pointer may escape the kernel invocation.

Device captures currently support trivially copyable, trivially deletable values,
such as numbers and plain structs. They copy bytes, not object graphs:
`List`, `Dict`, host-backed tensors, and pointers to host-only memory cannot
be transferred this way. `DevicePassable` conversion is not performed for
capture values. Writes to a mutable capture must use a single writer or
appropriate synchronization/atomics, just like writes to shared resources.

The same explicit bindings work with host kernels, including the closure
overload. Host execution borrows the original values directly and calls the
kernel once per matching physical store (each spatial partition block when
enabled); device execution processes the matching rows
in one launch. In the example, adding `context.length` once per host store
or once for the device launch gives the same total.

## Device execution

The **host** is the CPU running the system and managing ECS storage; the
**device** is the GPU accelerator running the launched kernel. Host/device
describes their execution and memory roles. Import the target enum with
`from larecs import ExecutionBackend` and select `backend=ExecutionBackend.HOST`
or `backend=ExecutionBackend.DEVICE`.

The `WorldAccessor.run` call used by `Move` executes its kernel on the host by
default. Pass `backend=ExecutionBackend.DEVICE` to run a compatible kernel on an
accelerator. The same kernel function works on both targets unchanged; see the
{{< api WorldAccessor.run >}} and {{< api KernelContext >}} API docs for
details. Device execution requires an available accelerator and the corresponding
Mojo GPU toolchain. Selecting `DEVICE` raises an error when accelerator compilation
support or a working world device context is unavailable, including for empty
matches. There is no automatic backend selection or host fallback.

Component columns require trivially copyable and trivially deletable types.
The scalar-field `Position` and `Velocity` structs above meet these
requirements. Pointers dereferenced on device must refer to device-accessible
memory.

`backend` is a compile-time parameter on `World.run`, `WorldAccessor.run`,
and `EntityBatch.run`. This specializes kernel compilation and transfer checks
for the chosen target. Runtime choices require an explicit branch calling each
specialization. Thin compile-time kernels support both targets; value-taking
callables (including lexical closures) require `HOST`, checked at compile time.
`HOST_THREADED` selects synchronous host workers and requires a thin kernel.

Migrate `on_device=True` (formerly `on_gpu=True`) to
`backend=ExecutionBackend.DEVICE`, and `on_device=False` / `on_gpu=False` to
`backend=ExecutionBackend.HOST` or omit the parameter for the host default.
Boolean parameters are removed without compatibility aliases. Applications
that previously relied on the no-accelerator fallback must choose `HOST`
explicitly when device support is unavailable.

Required resources use the same `context.resources.get[T]()` API on the device.
Resource transfer constraints, shared-write safety, and the non-capturing
kernel requirement are covered in
[Resources](../resources#using-resources-in-kernels).

Each device run uploads the components and resources it reads. Worlds that opt
into `world.reuse_device_copies(True)` (experimental) skip uploading unchanged
resources and component column ranges; this requires re-obtaining references
after runs or invalidating device copies explicitly. See
[Reusing unchanged device copies](../resources#reusing-unchanged-device-copies-experimental).

Use explicit bindings above to pass host-local values to device entry points;
lexical host borrows are not transferred automatically. Nested closures **inside**
a device kernel can capture that thread's kernel-local variables with `imm` and
`mut`. Each thread owns its local values; updating a local capture does not
update a variable on the host or communicate with other GPU threads.
