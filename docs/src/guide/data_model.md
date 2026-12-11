+++
type = "docs"
title = "Model data with entities and components"
weight = 2
+++

Larecs models your application's data with two building blocks. An *entity*
is the identity of one object in your domain, such as a particle, an animal,
or a grid cell. It is a handle and holds no data of its own. A *component* is
a struct that holds one aspect of an object's data, such as its position or
its velocity. You describe an object by attaching components to its entity.
Data that exists once for the whole application rather than once per object,
such as the simulation's step length, is a [*resource*](../shared_resources).

Behavior does not live on the objects. A kernel defines which components an
entity must have for the kernel to run on it; see
[Update entities with systems and kernels](../systems_kernels). Components can
be added to and removed from an entity at runtime, which changes which kernels
process its data.

Take the particle simulation from
[Your first simulation](../../start/first_simulation) as an example domain.
Particles move across a plane, each with its own position and velocity, and
all particles advance by the same step length. Model it as follows:

- Each particle is an object with its own state, so each particle is an
  entity.
- A particle's state splits into a `Position` and a `Velocity` component.
  Size components so that each kernel loads only the data it needs: a kernel
  that draws particles needs only `Position`, so it does not load velocities.
  Splitting further, into separate components for `x` and `y`, gains nothing,
  because every kernel that reads `x` also reads `y`.
- The step length is the same for every particle, so it is the resource
  `Time`, not a component.

:::note
Real applications rarely reach this ideal. When kernels need overlapping parts
of an object's data, split the components so that it serves the kernels that run most
often or cost the most.
:::

{{< example file="particles/movement.mojo" region="components" >}}

{{< example file="particles/movement.mojo" region="world" >}}

`Position` and `Velocity` are components. `World[Position, Velocity]` declares
the component types the world can store. Each
{{< api HostStorage.add_entity >}} call creates an entity with the given
components and returns its handle.

## Define components

A component is a struct that conforms to
{{< api ComponentType >}}, which requires `Copyable` and
`Deinitable`. Use `ComponentType` to name this constraint in your type declaration. An entity holds at most one
value of each component type.

A component with no fields is a *tag*. Its presence carries the information,
and filters can require or exclude it like any other component.

## Declare the world's component types

{{< api World >}} lists every component type at compile time. An entity of
`World[Position, Velocity]` can have either component, both, or neither: in the
example, `marker` has only a `Position`. Resources live in separate storage and
do not appear in this list.

Internally, Larecs groups entities with the same set of components into a
*logical archetype* and stores their components together. This is an
implementation detail: you do not need to think about archetypes to create
entities or run systems. For background on archetype-based storage, see
[Building an ECS #2: Archetypes and Vectorization](https://ajmmertens.medium.com/building-an-ecs-2-archetypes-and-vectorization-fe21690805f9)
by Sander Mertens or the
[Ark architecture overview](https://mlange-42.github.io/ark/architecture/#archetypes).

## Keep entity handles

An {{< api Entity >}} is a copyable ID and generation, not the address of its
components. Keep the handle to find the entity again, for example with
{{< api HostStorage.get >}}.

- Removing an entity invalidates its handle. Larecs increments the 32-bit
  generation before it reuses the ID, so an old handle refers to a new entity
  only after the same ID has been reused 2³² times.
- A handle belongs to the world that created it. Do not use it with another
  world.
- The handle is the only stable way to refer to an entity.
  [Structural changes](../structural_changes) can move its components in
  memory, so keep the handle, not component references or row indices.
- Use a component reference only locally, for example to avoid repeated
  lookups inside a kernel, and never store it. Its origin ties it to the
  storage access or kernel context it came from.

## Next steps

- [Update entities with systems and kernels](../systems_kernels) for repeated
  simulation work.
- [Create and remove entities in batches](../structural_changes) for creating
  many entities at once.
