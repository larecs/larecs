+++
type = "docs"
title = "Update entities with systems and kernels"
weight = 3
+++

Put repeated simulation work in a system, and let the system run a kernel over
every entity that matches a filter. This page uses the movement code from
[Your first simulation](../../start/first_simulation).

{{< example file="particles/movement.mojo" region="kernel" >}}

{{< example file="particles/movement.mojo" region="system" >}}

{{< example file="particles/movement.mojo" region="scheduler" >}}

`move` is the kernel, `Move` is the system that runs it, and the
{{< api Scheduler >}} calls `Move.update` once per step.

## Declare component and resource access

{{< api Components >}} builds a {{< api Filter >}} that selects entities and sets
how the kernel may access their components. Chain the steps and call the result
once, as in `Components.read_write[Position].read[Velocity]()`:

| Step | Matches | Access through the kernel |
| --- | --- | --- |
| `read_write[T]` | Entities with `T` | Read and write with `get` |
| `read[T]` | Entities with `T` | Read with `get` |
| `write[T]` | Entities with `T` | Write with `set` only |
| `exclude[T]` | Entities without `T` | None |
| {{< api Filter.exclusive "exclusive" >}} | Only entities without further components | Unchanged |

Selectors combine their access. For example, `Components.read[T].write[T]()`
grants the same access as `Components.read_write[T]()`. Use `includes[T]()`
and `excludes[T]()` to test membership. Both return `Bool`.
A type both included and excluded can never match, so the compiler rejects it.

The {{< api KernelContext >}} only has columns named in the filter. You
cannot use `has` to access an undeclared component from a kernel. Use a
separate filter for the case where that component is present. Larecs uses
the declarations to prepare the columns and to decide what travels between
host and device. {{< api Resources >}} declares [resource access](../shared_resources)
separately.

All component references from a kernel context share an origin. Passing two
of them mutably to one function fails the borrow check. Copy a value first
or update the components in separate statements.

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

## Inspect entities outside a kernel

Use {{< api World.query >}} to read entities during setup or
{{< api WorldAccessor.query >}} inside a system. [Create and remove particles](../../start/growing_simulation)
inspects the marker before it starts the scheduler:

{{< example file="particles/lifecycle.mojo" region="inspection" >}}

Each query row is an {{< api ArchetypeRowAccessor >}}, not an entity handle.
`get` reads a component the filter guarantees, and `get_entity` returns the
entity's handle. A query borrows the rows immutably, so use a kernel to change
values. A mutable host row accessor still enforces the declared directions
for included components. For a component outside a host row's filter, use
`has[T]()` before `unsafe_get[T]()`. `exclusive()` restricts a query to entities with
exactly the listed components, so the last assertion counts only `marker`.

A live query holds a structural lock until it ends;
empty and exhausted queries still hold it.
Consume it in a short loop, or let it go out of scope, before
you create or remove entities. A copy starts at the same position with its own
cursor and lock; a move transfers the existing lock. The example copies the
query to show this, and consumes both with `^` so their locks end before the
scheduler takes the world. Do not keep a row accessor beyond its query or
across structural changes. Structural locks protect references from
invalidation; they do not serialize threads or make concurrent writes
race-free.

## Compare handles, queries, and selections

| Value | Copy and move | Structural lock | Use |
| --- | --- | --- | --- |
| Entity handle | Copyable and movable | None | Identify an entity in storage calls; survives row movement, not deletion |
| Query row accessor | Movable, not copyable | Held by its query | Read the query's components; discard before structural changes |
| Query | Copy: own cursor and lock. Move: transfers the lock | Until destroyed, even when exhausted or empty | Read-only traversal |
| Entity batch | Movable, not copyable | Until released, destroyed, or its `with` block ends, even when empty | Change components and run kernels on exactly its members |
| Storage batch range ({{< api HostStorage.add_entities >}}) | Copy: own cursor and lock. Move: transfers the lock | Until destroyed, even when exhausted or empty | Low-level traversal and mutable `unsafe_get`; no `run` |

[Create and remove entities in batches](../structural_changes) covers
batches.

## Migrate standalone and scheduled code

Replace `HostStorage.apply` with a kernel and call `world.run[kernel]()`.
A kernel declares the component access that the old batch callback performed.

| Earlier API | Current API |
| --- | --- |
| Construct a `SystemContext` to run a standalone kernel | Call `world.run[kernel]()` or `world.run(closure)` directly. |
| Pass threaded settings to a standalone context | Pass `execution_config` to `world.run`. Scheduled kernels take their settings from the scheduler. |
| Accept `SystemContext[...]` in a system method | Accept `WorldAccessor[...]`. Call `context.resources()` for lifecycle resource access. |
| Annotate a result as `EntitySelection` | Use `EntityBatch` for the locked batch returned by the world or its accessor. |

See [the world execution and entity batch decision](https://github.com/larecs/larecs/blob/main/docs/adr/0027-world-owned-execution-and-batches.md).

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `run` raises about a missing resource | The kernel declares a resource the world lacks. Add it during setup. |
| Compile error on component access | The filter does not guarantee the component, or grants only `read` access. Adjust the filter. |
| Locked-world error | A query or batch is still alive. End its scope before the structural change. |

## Next steps

- [Run kernels on threads and devices](../execution_backends) covers threaded
  host kernels, device execution, and captures.
- {{< api HostStorage >}} and {{< api ArchetypeRowAccessor >}} document
  lower-level traversal.
