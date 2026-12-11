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

Behavior does not live on the objects. A kernel requires a set of components
and updates every entity that has them. The components an entity has therefore
decide which kernels process it, and adding or removing a component changes
how the simulation treats that entity without changing any type.

To model a domain:

- Make each object with its own state an entity.
- Split that state into components by what kernels read and write together.
  A kernel accesses only the components it declares, so a kernel that moves
  objects needs `Position` and `Velocity`, not every value an object carries.
- Keep data that exists once for the whole application, such as the step
  length, in a [resource](../shared_resources) rather than a component.

This page uses the particles from
[Your first simulation](../../start/first_simulation): each particle is an
entity, and its `Position` and `Velocity` are components.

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

Larecs groups entities with the same set of components into a *logical
archetype*. You need no knowledge of this layout to create entities or run
systems over them.

## Keep entity handles

An {{< api Entity >}} is a copyable ID and generation, not the address of its
components. Keep the handle to find the entity again, for example with
{{< api HostStorage.get >}}.

- Removing an entity invalidates its handle. Larecs increments the 32-bit
  generation before it reuses the ID, so an old handle refers to a new entity
  only after the same ID has been reused 2³² times.
- A handle belongs to the world that created it. Do not use it with another
  world.
- Structural changes can move an entity's components in memory. Keep the
  handle across [structural changes](../structural_changes), not component
  references or row indices.

## Next steps

- [Update entities with systems and kernels](../systems_kernels) for repeated
  simulation work.
- [Create and remove entities in batches](../structural_changes) for creating
  many entities at once.
