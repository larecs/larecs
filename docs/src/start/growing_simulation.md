+++
type = "docs"
title = "Create and remove particles"
weight = 20
+++

In this tutorial, you extend the [movement program](../first_simulation) with a
system that creates three moving particles and removes the stationary marker.
You learn how to change which entities exist without affecting the particles
that you did not create.

The program keeps `Position`, `Velocity`, `Time`, `move`, and `Move` from the
first tutorial unchanged.

## The program

[](#lst-lifecycle-program) is the complete program.

:::listing[The complete program that creates and removes particles]{#lst-lifecycle-program}
{{< example file="particles/lifecycle.mojo" full=true >}}
:::

Run the program from the repository root with the command in
[](#lst-run-lifecycle).

:::listing[Run the program from the repository root]{#lst-run-lifecycle}
```sh
pixi run mojo run -I src examples/particles/lifecycle.mojo
```
:::

The command prints `Created three particles and removed the stationary marker.`

## Set positions without reading them

New particles start at (9, 9). Before they move, the kernel in
[](#lst-reset-position) resets them to the origin.

:::listing[A write-only kernel that resets positions]{#lst-reset-position}
{{< example file="particles/lifecycle.mojo" region="write_only" >}}
:::

`Components.write[Position]()` grants write-only access. The kernel can replace
a position with `set`, but it cannot read a position with `get`. A kernel that
writes every value that it touches needs no more than write-only access.

## Create the batch in a system

A *structural change* creates or removes entities, or adds or removes
components. Make structural changes inside a system. In [](#lst-spawn), the
`Spawn` system makes them in `initialize`, which runs once before the first
step.

:::listing[The `Spawn` system creates, changes, and removes particles]{#lst-spawn}
{{< example file="particles/lifecycle.mojo" region="lifecycle" >}}
:::

{{< api WorldAccessor.add_entities "context.add_entities(Position(9, 9), count=3)" >}}
creates three particles and returns an `EntityBatch` of exactly those three
particles. The `with` block binds that batch to `selected`:

1. `selected.add(Velocity(1, 0))` gives the three particles a velocity.
2. `selected.run[reset_position]()` moves them to (0, 0).
3. `selected.run[move]()` advances them once by `Time.delta`, so they start at
   x=0.1.

Each `selected.run` visits only the particles in the batch, even though `walker`
also has a `Position` and a `Velocity`. While the `with` block is open, the
batch holds a *structural lock*. Because of the lock, Larecs rejects any other
structural change in the world. The lock ends when the block ends, even if an
error occurs.

After the block,
{{< api WorldAccessor.remove_entities "context.remove_entities" >}}
deletes stationary particles left of the origin. In this world, only `marker`
matches. The
[predicate example](../../guide/structural_changes#remove-entities-by-component-value)
shows how the filter and predicate work together. `Spawn` leaves `update` empty
because it does all its work once.

## Inspect the world before it starts

Before the scheduler takes the world, `main` calls `inspect`, which reads the
world with the queries in [](#lst-inspection).

:::listing[Inspect the world with queries before the scheduler starts]{#lst-inspection}
{{< example file="particles/lifecycle.mojo" region="inspection" >}}
:::

The first query visits every entity with a `Position` and no `Velocity`. In this
world, only `marker` matches. Each row reads the components that the filter
names, and `get_entity()` returns the row's entity handle.

A query holds a structural lock while it lives. `for row in query^` consumes the
query with `^`, so the loop ends the query and its lock.

`query.copy()` makes a second query with its own cursor and lock. The empty loop
ends the second query in the same way. Every query must end before `world^`
moves the world into the scheduler.

`exclusive()` matches only entities with exactly the listed components, so the
count is 1.
[Read many entities with a query](../../guide/data_model#read-many-entities-with-a-query)
covers queries in detail.

## Register Spawn before Move

:::listing[Register `Spawn` before `Move` and run ten steps]{#lst-lifecycle-scheduler}
{{< example file="particles/lifecycle.mojo" region="scheduler" >}}
:::

In [](#lst-lifecycle-scheduler), `run` initializes `Spawn` and `Move` in order,
then updates them ten times. `Move` has no initialization, so the three new
particles exist before the first movement step.

## Check the result

:::listing[Check the final particles]{#lst-lifecycle-check}
{{< example file="particles/lifecycle.mojo" region="check" >}}
:::

[](#lst-lifecycle-check) checks the result. `walker` and `climber` end where
they did in the first tutorial. Each new particle starts at x=0.1 and moves ten
steps of 0.1, so it ends at x=1.1. The marker is gone, so five particles have a
position.

## Next steps

- Continue with [Share time and configuration](../shared_configuration).
- [Change entity structure](../../guide/structural_changes) covers batches,
  locks, and deletion in detail.
