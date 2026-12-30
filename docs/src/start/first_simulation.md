+++
type = "docs"
title = "Your first simulation"
weight = 10
+++

In this tutorial you build a program that moves particles across a plane and
checks where they end up. You define the particle data, write the movement
logic once, and let Larecs apply it to every entity with the required components.

You need a working Mojo installation and the Larecs source, as described in
[Installation](../../start/installation). The tutorial assumes you can read
basic Mojo: structs, functions, and `var` declarations. See the
[Mojo manual](https://docs.modular.com/mojo/manual/) for the language basics.

## The program

[](#lst-movement-program) is the complete program, a single file. You can open
it now, or read it piece by piece in the following sections.

:::listing[The complete particle movement program]{#lst-movement-program}
{{< example file="particles/movement.mojo" full=true >}}
:::

Run it from the repository root with the command in [](#lst-run-movement).

:::listing[Run the program from the repository root]{#lst-run-movement}
```sh
pixi run mojo run -I src examples/particles/movement.mojo
```
:::

It prints `All particles reached their expected positions.`

## Describe particles with components

An _entity_ is a particle's identity: a handle with no data of its own.
_Components_ are the data you attach to an entity. A particle has a position
and a velocity, defined as components in [](#lst-components).

:::listing[The `Position` and `Velocity` components]{#lst-components}
{{< example file="particles/movement.mojo" region="components" >}}
:::

Components are ordinary structs. `@fieldwise_init` generates the constructor
`Position(x, y)`. Both structs conform to Larecs’s
{{< api ComponentType >}} constraint, which requires copyable,
destructible values. Each component type appears at most once per entity.

## Share the step length as a resource

Every particle moves for the same amount of simulated time per step. Data that
exists once for the whole simulation, rather than once per entity, is a
_resource_. [](#lst-time) defines the step length as one.

:::listing[The `Time` resource]{#lst-time}
{{< example file="particles/movement.mojo" region="time" >}}
:::

`Time` conforms to {{< api ResourceType >}}, the constraint for values
stored as resources.

## Write the movement kernel

A _kernel_ is a function that Larecs calls with a {{< api KernelContext >}}.
Iterating the context visits every entity that matches the kernel's filter.
[](#lst-move) shows the movement kernel.

:::listing[The `move` kernel]{#lst-move}
{{< example file="particles/movement.mojo" region="kernel" >}}
:::

`move_filter` declares two things at compile time:

- **Which entities match.** The kernel visits only entities with both `Position`
  and `Velocity`.
- **How the kernel accesses each component.** `read_write[Position]` grants
  read-write access, and `read[Velocity]` grants read-only access. Larecs
  rejects writes to `Velocity` at compile time.

`move_resources` declares that the kernel reads `Time`. A kernel can access
only the resources that it declares.

`ref` binds a reference to the stored component, so assigning to
`position.x` changes the stored component in place.

## Run the kernel from a system

A _system_ holds application logic and runs once per simulation step. `Move`,
in [](#lst-system), runs the kernel.

:::listing[The `Move` system]{#lst-system}
{{< example file="particles/movement.mojo" region="system" >}}
:::

`Move` implements the {{< api System >}} trait. The scheduler calls its
`update` method once per step and passes a {{< api WorldAccessor >}}.
`WorldAccessor[...]` lets the compiler infer the context's parameters from the
world that the context belongs to.
{{< api WorldAccessor.run "context.run[move]()" >}} calls `move` for the
particles that match `move_filter`.

`System` has two optional methods. `initialize` runs once before the first
step, and `finalize` runs once after the last step. `Move` keeps their default
empty implementations.

## Create the world

A {{< api World >}} stores all entities, components, and resources. Its
parameters list every type that it can hold: component types in
{{< api ComponentTypes >}} and resource types in {{< api ResourceTypes >}}.
[](#lst-world) creates a world and three particles.

:::listing[Create the world and three particles]{#lst-world}
{{< example file="particles/movement.mojo" region="world" >}}
:::

`add_entity` creates an entity with the given components and returns its
{{< api Entity >}} handle. `walker` and `climber` have both components. `marker`
has only a position, so `move` never visits it.

## Run the scheduler

The {{< api Scheduler >}} owns the world and calls your systems in the order
you add them. [](#lst-scheduler) adds `Move` and runs ten steps.

:::listing[Add the system to a scheduler and run ten steps]{#lst-scheduler}
{{< example file="particles/movement.mojo" region="scheduler" >}}
:::

`Scheduler` repeats the world's two type lists because the scheduler's type must
match the world that it owns. `world^` transfers ownership
of the world to the scheduler, so `world` is no longer usable. `run(steps=10)`
initializes every system, calls each `update` ten times, and finalizes every
system.

## Check the result

After ten steps of `0.1`, `walker` moved one unit along x and `climber` moved
two units along y. `marker` did not move. [](#lst-check) checks all three
positions.

:::listing[Check the final positions]{#lst-check}
{{< example file="particles/movement.mojo" region="check" >}}
:::

Read components back through `scheduler.world.storage` with the entity handles
from `add_entity`. `assert_almost_equal` tolerates the rounding error of
adding `0.1` ten times.

## What happened in each step

![Diagram of one run of the move kernel. Larecs stores walker and climber
together because they have the same components, and marker separately. The
filter matches only the Position and Velocity store, so Larecs creates one
KernelContext for it and calls move once on the host thread. The context visits
walker and then climber. The Position-only store gets no context and no
call.](/images/host-execution.svg)

_One `context.run[move]()` call. Larecs keeps entities with the same set of
components together in one store. The filter decides which stores `move` sees.
The store with `Position` and `Velocity` gets a `KernelContext`, and `move`
visits its rows in order. Larecs skips the store without `Velocity`._

On the host, `context.run[move]()` calls `move` once for each non-empty store
that matches the filter, one after the other. It returns when all calls finish.
Write kernels so that each call handles only the rows of its own context. A
world with more component combinations has more stores, and therefore more calls
per step.

## Next steps

Continue with [Create and remove particles](../growing_simulation), then
[Share time and configuration](../shared_configuration).

- {{< api WorldAccessor.run >}} lists every way to run a kernel, including the
  errors that it raises.
- [Read many entities with a query](../../guide/data_model#read-many-entities-with-a-query)
  shows how to read entities with a query.
- [Share values with resources](../../guide/shared_resources) covers adding,
  reading, and changing resources.
