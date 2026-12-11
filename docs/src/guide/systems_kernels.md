+++
type = "docs"
title = "Update entities with systems and kernels"
weight = 3
+++

Put repeated simulation work in a system, and let the system run a kernel over
every entity that matches a filter. This page uses the movement code from
[Your first simulation](../../start/first_simulation).

:::listing[The `move` kernel]{#lst-move}
{{< example file="particles/movement.mojo" region="kernel" >}}
:::

{{< example file="particles/movement.mojo" region="system" >}}

{{< example file="particles/movement.mojo" region="scheduler" >}}

`move` is the kernel, `Move` is the system that runs it, and the
{{< api Scheduler >}} calls `Move.update` once per step.

## Declare component and resource access

{{< api Components >}} builds a {{< api Filter >}} that selects entities and sets
how the kernel may access their components. Chain the steps and call the result
once, as in `Components.read_write[Position].read[Velocity]()`:

:::table[Filter steps and the access they grant]{#tbl-filter-steps}
| Step | Matches | Access through the kernel |
| --- | --- | --- |
| `read_write[T]` | Entities with `T` | Read and write with `get` |
| `read[T]` | Entities with `T` | Read with `get` |
| `write[T]` | Entities with `T` | Write with `set` only |
| `exclude[T]` | Entities without `T` | None |
| {{< api Filter.exclusive "exclusive" >}} | Only entities without further components | Unchanged |
:::

Selectors combine their access. For example, `Components.read[T].write[T]()`
grants the same access as `Components.read_write[T]()`. Use `includes[T]()`
and `excludes[T]()` to test membership. Both return `Bool`.
A type both included and excluded can never match, so the compiler rejects it.

A kernel can access only the components its filter names. Larecs uses the
filter to prepare the {{< api KernelContext >}}'s columns before the kernel
runs and, on a device, to decide which columns travel between host and device,
so a component the filter does not name is not available to the kernel.
{{< api Resources >}} declares [resource access](../shared_resources)
separately.

All component references from a kernel context share an origin. Passing two
of them mutably to one function fails the borrow check. Copy a value first,
update the components in separate statements, or write a component with
{{< api EntityAccessor.set >}}, which takes the new value instead of a
reference.

## How often a kernel runs

Put per-entity work inside the loop over the context. The backend decides how
to split the rows across invocations, so work outside the loop may run more
than once. An empty match runs no kernel. The call finishes before
`run` returns.

## Write values without reading them

{{< example file="particles/lifecycle.mojo" region="write_only" >}}

{{< api Filter.write >}} allows {{< api EntityAccessor.set >}}. On the host,
an unwritten row keeps its existing value. On a device, the old value is
not uploaded for a write-only column. The device buffer is still copied back,
so an unwritten row can receive stale or uninitialized data. Write every row,
or declare `read_write` if some rows must keep their old values.

## Order systems and steps

{{< api System >}} has three hooks: `initialize`, `update`, and `finalize`.
{{< api Scheduler.run >}} initializes all systems, updates them once per step,
and then finalizes them. Within each phase, systems run in the order you added
them.

An error in a hook propagates out of `run`, and the remaining hooks do not run:
if `initialize` or `update` raises, `finalize` is skipped. To step the
simulation in several batches, call
`initialize`, `update(steps=...)`, and `finalize` yourself.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `run` raises about a missing resource | The kernel declares a resource the world lacks. Add it during setup. |
| Compile error on component access | The filter does not guarantee the component, or grants only `read` access. Adjust the filter. |
| Locked-world error | A query or batch is still alive. End its scope before the structural change. |

## Next steps

{{< legacy-anchor inspect-entities-outside-a-kernel >}}{{< legacy-anchor compare-handles-queries-and-selections >}}

- [Run kernels on threads and devices](../execution_backends) covers threaded
  host kernels, device execution, and captures.
- [Model data with entities and components](../data_model#read-many-entities-with-a-query)
  reads entities outside a kernel with queries.
