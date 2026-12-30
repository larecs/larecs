+++
type = "docs"
title = "Update entities with systems and kernels"
weight = 3
+++

[Model data with entities and components](../data_model) describes the data
of a simulation. Systems and kernels describe its behavior:

- A *kernel* is a function that Larecs runs over every entity that matches a
  filter. The filter states which components the kernel reads or writes, and
  the kernel's body holds the work for one entity.
- A *system* is a struct that holds the application logic of one simulation
  step. The {{< api Scheduler >}} calls its hooks, and a system runs kernels to
  update entities.

This page uses the movement code from
[Your first simulation](../../start/first_simulation): the kernel `move`
advances every particle, and the system `Move` runs `move` once per step.

## Kernels

### Define a kernel

:::listing[The `move` kernel]{#lst-move}
{{< example file="particles/movement.mojo" region="kernel" >}}
:::

A kernel is a `def` function with one argument, a {{< api KernelContext >}}.
The context's parameters declare the kernel's access: `move_filter` names the
components, and `move_resources` names the resources. Iterating the context
visits the matching entities; each `particle` gives access to one entity's
declared components.

### Declare component access

{{< legacy-anchor declare-component-and-resource-access >}}

{{< api Components >}} is an empty {{< api Filter >}} type. Each step adds one
component and its access, and returns a new filter type. [](#lst-filter-buildup)
builds the filter of `move` one step at a time:

```mojo {doctest="guide_filter_buildup" global=true hide=true}
from larecs import Components, ComponentType

@fieldwise_init
struct Position(ComponentType):
    var x: Float64

@fieldwise_init
struct Velocity(ComponentType):
    var dx: Float64

def main():
    _ = move_filter
```

:::listing[Build a filter type step by step, then create the filter]{#lst-filter-buildup}
```mojo {doctest="guide_filter_buildup" global=true}
comptime positions = Components.read_write[Position]
comptime moving = positions.read[Velocity]
comptime move_filter = moving()
```
:::

`positions` and `moving` are types. The trailing `()` creates an instance of
`moving`, the filter value that `KernelContext` takes. In practice, write the
steps in one expression, as `move` does:
`Components.read_write[Position].read[Velocity]()`. [](#tbl-filter-steps)
lists every step.

:::table[Filter steps and the access they grant]{#tbl-filter-steps}
| Step | Matches | Access through the kernel |
| --- | --- | --- |
| `read_write[T]` | Entities with `T` | Read and write with `get` |
| `read[T]` | Entities with `T` | Read with `get` |
| `write[T]` | Entities with `T` | Write with `set` only |
| `exclude[T]` | Entities without `T` | None |
| {{< api Filter.exclusive "exclusive" >}} | Only entities without further components | Unchanged |
:::

Steps combine their access. For example, `Components.read[T].write[T]()`
grants the same access as `Components.read_write[T]()`. Use `includes[T]()`
and `excludes[T]()` to test membership. Both return `Bool`. A type both
included and excluded can never match, so the compiler rejects it.

A kernel can access only the components its filter names. Larecs uses the
filter to prepare the context's columns before the kernel runs and, on a
device, to decide which columns travel between host and device, so a component
the filter does not name is not available to the kernel.

### Declare resource access

{{< api Resources >}} declares the resources a kernel uses, in the same
step-by-step form: `move_resources` lets `move` read `Time`. The kernel gets
them with `context.resources.get[T]()`. A kernel can access only the resources
it declares; [Share values with resources](../shared_resources) covers write
access and resources on threads and devices.

### Access components in the loop

`particle.get[T]()` returns a reference to the entity's component; with
`read_write` access, assigning through it changes the stored value, as in
[](#lst-move). You can pass references to different components mutably to one
function. Passing the same component mutably twice does not compile, even when
the references come from two nested loops over one context. In that case, copy
a value first, update the entities in separate statements, or write the
component with {{< api EntityAccessor.set >}}, which takes the new value
instead of a reference.

### Write values without reading them

:::listing[A write-only kernel]{#lst-write-only}
{{< example file="particles/lifecycle.mojo" region="write_only" >}}
:::

{{< api Filter.write >}} allows `set` but not `get`; the kernel in
[](#lst-write-only) sets every position it visits. On the host, an unwritten
row keeps its existing value. On a device, the old value is not uploaded for a
write-only column. The device buffer is still copied back, so an unwritten row
can receive stale or uninitialized data. Write every row, or declare
`read_write` if some rows must keep their old values.

### How often a kernel runs

A single `run` can invoke the kernel several times, each time with a part of
the matching rows; the backend decides how to split them. [](#lst-invocations)
marks which code of `move` runs once per invocation and which runs once per
entity:

:::listing[Code that runs once per invocation and once per entity]{#lst-invocations}
{{< example file="particles/movement.mojo" region="kernel" mark="11:Once per invocation;13-16:Once per entity" >}}
:::

Put per-entity work inside the loop over the context. Code before the loop may
run more than once per `run`, so keep it to setup such as reading a resource.
An empty match runs no kernel, and every invocation finishes before `run`
returns.

## Systems

### Define a system

:::listing[The `Move` system]{#lst-system}
{{< example file="particles/movement.mojo" region="system" >}}
:::

A system is a struct that conforms to {{< api System >}}. It has three hooks:
`initialize`, `update`, and `finalize`; `Move`, in [](#lst-system), implements
only `update`. Each
hook receives a {{< api WorldAccessor >}}, the system's access to the world.
{{< api WorldAccessor.run >}} runs a kernel over every matching entity, so
`context.run[move]()` advances all particles.

### Order systems and steps

:::listing[Add the system to a scheduler and run ten steps]{#lst-scheduler}
{{< example file="particles/movement.mojo" region="scheduler" >}}
:::

[](#lst-scheduler) adds `Move` to a scheduler and runs ten steps.
{{< api Scheduler.run >}} initializes all systems, updates them once per step,
and then finalizes them. Within each phase, systems run in the order you added
them.

An error in a hook propagates out of `run`, and the remaining hooks do not run:
if `initialize` or `update` raises, `finalize` is skipped. To step the
simulation in several batches, call `initialize`, `update(steps=...)`, and
`finalize` yourself.

{{< legacy-anchor troubleshooting >}}

## Failures and limits

[](#tbl-kernel-troubleshooting) lists common failures and their fixes.

:::table[Kernel and system failures]{#tbl-kernel-troubleshooting}
| Failure | Cause and fix |
| --- | --- |
| `run` raises about a missing resource | The kernel declares a resource the world lacks. Add it during setup. |
| Compile error on component access | The filter does not guarantee the component, or grants only `read` access. Adjust the filter. |
| Locked-world error | A query or batch is still alive. End its scope before the structural change. |
:::

## Next steps

{{< legacy-anchor inspect-entities-outside-a-kernel >}}{{< legacy-anchor compare-handles-queries-and-selections >}}

- [Run kernels on threads and devices](../execution_backends) covers threaded
  host kernels, device execution, and captures.
- [Change entity structure](../structural_changes) creates and removes
  entities and runs kernels on exactly a batch of them.
- [Read many entities with a query](../data_model#read-many-entities-with-a-query)
  reads entities outside a kernel.
