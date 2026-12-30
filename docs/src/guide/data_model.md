+++
type = "docs"
title = "Model data with entities and components"
weight = 2
+++

Larecs models your application's data with two building blocks. An *entity* is
the identity of one object in your domain, such as a particle, an animal, or a
grid cell. It is a handle and holds no data of its own. A *component* is a
struct that holds one aspect of an object's data, such as its position or its
velocity. You describe an object by attaching components to its entity. Data
that exists once for the whole application rather than once per object, such as
the simulation's step length, is a [*resource*](../shared_resources).

Behavior does not live on the objects. A kernel defines which components an
entity must have for the kernel to run on it. See
[Update entities with systems and kernels](../systems_kernels). You can add
components to an entity or remove them at runtime, which changes which kernels
process its data.

Take the particle simulation from
[Your first simulation](../../start/first_simulation) as an example domain.
Particles move across a plane, each with its own position and velocity, and all
particles advance by the same step length. Model it as follows:

- Each particle is an object with its own state, so each particle is an
  entity.
- A particle's state splits into a `Position` and a `Velocity` component. Size
  components so that each kernel loads only the data it needs. For example, a
  kernel that draws particles needs only `Position`, so it does not load
  velocities. Splitting further, into separate components for `x` and `y`, gains
  nothing, because every kernel that reads `x` also reads `y`.
- The step length is the same for every particle, so it is the resource `Time`,
  not a component.

:::note
Real applications rarely reach this ideal. When kernels need overlapping parts
of an object's data, split the components to serve the kernels that run most
often or cost the most.
:::

:::listing[The `Position` and `Velocity` components]{#lst-components}
{{< example file="particles/movement.mojo" region="components" >}}
:::

:::listing[A world with three particles]{#lst-world}
{{< example file="particles/movement.mojo" region="world" >}}
:::

[](#lst-components) defines `Position` and `Velocity` as components, and
[](#lst-world) creates a world for them. `ComponentTypes[Position, Velocity]`
declares the component types that the world can store, and
`ResourceTypes[Time]` declares its one [resource](../shared_resources). Each
{{< api HostStorage.add_entity >}} call creates an entity with the given
components and returns its handle.

## Define components

A component is a struct that conforms to {{< api ComponentType >}}, which
requires `Copyable` and `Deinitable`. Use `ComponentType` to name this
constraint in your type declaration. An entity holds at most one value of each
component type.

A component with no fields is a *tag*. Its presence carries the information,
and filters can require or exclude it like any other component.

## Declare the world's component types

{{< api World >}} lists every component type at compile time, in
{{< api ComponentTypes >}}. An entity of
`World[ComponentTypes[Position, Velocity]]` can have either component, both, or
neither. In [](#lst-world), `marker` has only a `Position`. Resources live in
separate storage and have their own list, `ResourceTypes[...]`. Omit that list
if the world stores no resources.

Internally, Larecs groups entities with the same set of components into a
*logical archetype* and stores their components together. It keeps a logical
archetype's entities in contiguous rows, which form a *physical store*. An
archetype normally has one physical store, but the `GROUPING` mode described in
[Maintain particle locality](../spatial_locality) can give it several. This
layout is an implementation detail, so you do not need to think about
archetypes to create entities or run systems. For background on archetype-based
storage, see
[Building an ECS #2: Archetypes and Vectorization](https://ajmmertens.medium.com/building-an-ecs-2-archetypes-and-vectorization-fe21690805f9)
by Sander Mertens or the
[Ark architecture overview](https://mlange-42.github.io/ark/architecture/#archetypes).

## Keep entity handles

An {{< api Entity >}} is a copyable ID and generation, not the address of its
components. Keep the handle to find the entity again, as in the next section.

- Removing an entity invalidates its handle. Larecs increments the 32-bit
  generation before it reuses the ID. As a result, an old handle refers to a
  new entity only after Larecs reuses the same ID 2³² times.
- A handle belongs to the world that created it. Do not use it with another
  world.
- The handle is the only stable way to refer to an entity.
  [Structural changes](../structural_changes) can move an entity's components
  in memory, so keep the handle instead of component references or row
  indices.
- Use a component reference only locally, for example to avoid repeated lookups
  inside a kernel. Do not store the reference. Its origin ties it to the
  storage access or kernel context that it came from.

## Read and change components by handle

Outside a kernel, reach one entity's components through its handle and
`world.storage`. These calls change component values but never which components
an entity has, so they do not move rows. The examples use the world with two
particles in [](#lst-access-setup).

:::listing[Two particles: `walker` moves, `marker` has only a position]{#lst-access-setup}
{{< example file="particles/entity_access.mojo" region="setup" >}}
:::

:::note
Entity and component operations currently go through `world.storage`. It
borrows only entity storage, so references from `world.resources` stay valid
across these calls. The operations are expected to move onto `World` once a
`World` method can borrow only its entity storage.
:::

{{< api HostStorage.read >}} returns an immutable reference to a component, as
in [](#lst-read).

:::listing[Read a component]{#lst-read}
{{< example file="particles/entity_access.mojo" region="read" >}}
:::

{{< api HostStorage.get >}} returns a mutable reference. Change a field through
that reference or assign a whole new value, as in [](#lst-get). If you only
read, use `read`, because `get` counts as a possible write. In a world that
[reuses device copies](../execution_backends), `get` therefore marks the
component's device copy as stale.

:::listing[Change a component through a mutable reference]{#lst-get}
{{< example file="particles/entity_access.mojo" region="get" >}}
:::

`read` and `get` raise when the entity lacks the component. Check with
{{< api HostStorage.has >}} first when the composition is not known, as in
[](#lst-has).

:::listing[Check for a component before reading it]{#lst-has}
{{< example file="particles/entity_access.mojo" region="has" >}}
:::

{{< api HostStorage.set >}} assigns new values to several components that the
entity already has, as in [](#lst-set). It raises for a component that the
entity lacks instead of adding it. To add components, see
[Change entity structure](../structural_changes#change-one-entitys-components).

:::listing[Assign several components at once]{#lst-set}
{{< example file="particles/entity_access.mojo" region="set" >}}
:::

Every operation on the handle of a removed entity raises.
{{< api HostStorage.is_alive >}} tells whether a handle still refers to a live
entity. [](#lst-removed) checks both.

:::listing[Operations on a removed entity]{#lst-removed}
{{< example file="particles/entity_access.mojo" region="removed" >}}
:::

Each call looks up the entity's location before it reaches the component. To
process many entities, iterate them with a [kernel](../systems_kernels) or a
query instead of calling these operations in a loop over handles.

## Read many entities with a query

A query visits every entity that matches a filter, the same
[filter that a kernel declares](../systems_kernels). Use {{< api World.query >}}
to read entities during setup or {{< api WorldAccessor.query >}} inside a
system. [](#lst-query), from
[Create and remove particles](../../start/growing_simulation), inspects the
marker before the scheduler starts:

:::listing[Inspect the particles without a velocity]{#lst-query}
{{< example file="particles/lifecycle.mojo" region="inspection" >}}
:::

Each query row is an {{< api ArchetypeRowAccessor >}}, not an entity handle.
`get` reads a component that the filter guarantees, and `get_entity` returns
the entity's handle. Calling `exclusive()` restricts a query to entities with
exactly the listed components, so the last assertion in [](#lst-query) counts
only `marker`.

A query from `World.query` or `WorldAccessor.query` borrows its rows immutably,
so use a kernel to change component values.

A *structural lock* is a guard that keeps rows in place, so structural changes
raise a locked-world error while the lock is held. A live query holds one until
the query ends. Empty and exhausted queries still hold theirs. Consume the query
in a short loop, or let it go out of scope, before you create or remove
entities.

Do not use a row accessor, or a component reference obtained from it, after its
query ends. Doing so is undefined behavior, because a later structural change
can move or free the row, and the compiler does not reject it. Keep the handle
from `get_entity` instead.

Copying a query creates a second query at the same position with its own cursor
and its own structural lock. Moving a query transfers the existing lock.
[](#lst-query) copies the query to show this. It then consumes both queries
with `^` so that their locks end before the scheduler takes the world.

Structural locks protect references from invalidation. They do not serialize
threads, and they do not make concurrent writes race-free.

A mutable host row accessor from a storage query is a special case. It still
enforces the declared access directions for included components. For a component
outside the filter, call `has[T]()` before `unsafe_get[T]()`.

## Next steps

- [Update entities with systems and kernels](../systems_kernels) for repeated
  simulation work.
- [Change entity structure](../structural_changes) for creating and removing
  entities and adding or removing components.
