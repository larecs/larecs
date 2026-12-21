+++
type = "docs"
title = "Changing entities"
weight = 30
+++

Entities may be changed by altering the values / attributes
of their components, adding new components, or removing
existing components.

Use `World.storage` for component access by entity handle in standalone code.
In a [system](../systems_scheduler), use `WorldAccessor.query[filter]()` to
read matching rows and run a [kernel](#writing-components-in-a-system) to
write component values.

## Accessing and changing individual components

The values of an entity's component can be
accessed and changed via the {{< api HostStorage.get get >}}
method of {{< api World World.storage >}}.

```mojo {doctest="guide_change_entities" global=true hide=true}
from larecs import World, Entity, Components, ComponentTypes
from std.testing import *

@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64

@fieldwise_init
struct Velocity(Copyable, Movable):
    var dx: Float64
    var dy: Float64
```

```mojo {doctest="guide_change_entities" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Position, Velocity]]()
```

A reference to a component can be obtained
as follows:

```mojo {doctest="guide_change_entities" global=true}
    # Add an entity with a component
    var entity = world.storage.add_entity(Position(0, 0))

    # Get a reference to the position;
    ref pos = world.storage.get[Position](entity)

    # We can change the reference.
    pos.x = 5
    assert_equal(world.storage.get[Position](entity).x, 5)

    # We can also replace the component completely.
    world.storage.get[Position](entity) = Position(10, 0)
    assert_equal(world.storage.get[Position](entity).x, 10)
```

Of course, accessing a component only works if the entity has
the component in question. Accessing a component
that the entity does not have will result in an error.

```mojo {doctest="guide_change_entities" global=true}
    # Add an entity without a velocity component
    entity = world.storage.add_entity(Position(0, 0))

    with assert_raises():
        # This will result in an error
        _ = world.storage.get[Velocity](entity)
```

We can check if an entity has a component using the
{{< api HostStorage.has has >}} method.

```mojo {doctest="guide_change_entities" global=true}
    # Check if the entity has a velocity component
    if world.storage.has[Velocity](entity):
        print("Entity has a velocity component")
    else:
        print("Entity does not have a velocity component")
```

## Setting multiple components at once

We can set the values of multiple components at once
using the {{< api HostStorage.set set >}}
method. This method takes an arbitrary number of
components and sets them all in one go.

```mojo {doctest="guide_change_entities" global=true}
    # Add an entity with two components
    entity = world.storage.add_entity(Position(0, 0), Velocity(1, 1))

    # Set multiple components at once
    world.storage.set(entity, Position(5, 5), Velocity(2, 2))
```

## Adding and removing components

Components can be added and removed from entities using the
{{< api HostStorage.add add >}} and {{< api HostStorage.remove remove >}} methods.

```mojo {doctest="guide_change_entities" global=true}
    # Add an entity without components
    entity = world.storage.add_entity()

    # Add components to the entity
    world.storage.add(entity, Position(0, 0), Velocity(1, 1))

    # Remove a component from the entity
    world.storage.remove[Velocity](entity)
```

This works with arbitrary numbers of components, so we can add or remove
any number of components at once.

If we want to remove some components and replace
them with other components directly, we can use the
{{< api HostStorage.replace replace >}} method in combination with the
{{< api Replacer.by by >}} method. The `replace` method takes
Components to be removed as parameters, whereas the `by` method
takes the new components to be added.

```mojo {doctest="guide_change_entities" global=true}
    # Replace the position component with a velocity component
    world.storage.replace[Position]().by(Velocity(2, 2), entity=entity)
```

Similar to the `add` and `remove`
methods, this works with arbitrary numbers of
components, so we can replace any number of components with
any other number of new components.

> [!Tip]
> Replacing components in one go is significantly
> more efficient than removing and adding components separately.

### Adding or overwriting components

`add` requires that the entity lacks the components, and `set` requires that it
has them. Use {{< api World.set_or_add >}} when you do not know which is the
case: it overwrites the present components and adds the missing ones.

```mojo {doctest="guide_change_entities" global=true}
    # The entity has a velocity, but no position.
    world.set_or_add(entity, Position(3, 3), Velocity(4, 4))
    assert_equal(world.storage.get[Position](entity).x, 3)
    assert_equal(world.storage.get[Velocity](entity).dx, 4)
```

### Batch operations

Sometimes you need to add or remove components from multiple entities at once.
Larecs🌲 provides batch operations that are more efficient than performing
individual operations on each entity.

> [!Tip]
> Batch operations are significantly more efficient than individual operations
> when working with large numbers of entities, as they minimize memory
> reorganization and improve cache locality.

Use {{< api World.add >}}, {{< api World.remove >}}, and
{{< api World.replace >}} to change components on all matching entities. Each
returns a locked batch containing exactly the modified rows. These methods are
also available on `WorldAccessor`.

```mojo {doctest="guide_change_entities" global=true}
    _ = world.add_entities(Position(0, 0), count=10)
    var changed = world.add[
        Velocity, filter=Components.read_write[Position].exclude[Velocity]()
    ](Velocity(1.0, 0.5))
```

The returned batch supports further changes in place. A filter on a batch
mutation narrows the batch to the modified rows. Without a filter, the mutation
applies to the entire batch.

```mojo {doctest="guide_change_entities" global=true}
    changed.remove[Velocity]()
```

Pass the removed types as a compile-time `ComponentTypes` list. The replacement
value types are inferred from the arguments. To filter a `replace` call, pass
the filter as `matching=`, as in
`world.replace[ComponentTypes[Position](), matching=moving](Velocity(2.0, 2.0))`.
`add` and `remove` take `filter=`.

```mojo {doctest="guide_change_entities" global=true}
    changed.replace[ComponentTypes[Position]()](Velocity(2.0, 2.0))
    changed^.release()
```

> [!Important]
> Selection component-changing calls mutate the same object and return nothing.
> Validation errors preserve its membership and lock, so it can be used again.
> Release it explicitly when finished, or use a `with` block for cleanup.

To write components to all matching entities whether or not they have them, pass
a filter to {{< api World.set_or_add >}}. It returns a locked batch of exactly
the matching entities, including those whose composition does not change.
Entities with different compositions can end up in the same one. This form is
also available on `WorldAccessor`; a batch has no `set_or_add` of its own.

```mojo {doctest="guide_change_entities" global=true}
    var written = world.set_or_add[Components.read_write[Position]()](
        Velocity(0.5, 0.5)
    )
    written^.release()
```

## Writing components in a system

Declare writable components in the kernel filter. The system invokes the
kernel through its accessor, and matching rows expose mutable references
for the declared components.

```mojo {doctest="guide_system_component_writes" global=true hide=true}
from larecs import Components, KernelContext, Scheduler, System, World, WorldAccessor, ComponentTypes
from std.testing import assert_equal

@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64
```

```mojo {doctest="guide_system_component_writes" global=true}
def advance_positions(rows: KernelContext[Components.read_write[Position]()]):
    for row in rows:
        row.get[Position]().x += 1


@fieldwise_init
struct AdvancePositions(System):
    def update(mut self, mut context: WorldAccessor[...]) raises:
        context.run[advance_positions]()
```

The scheduler calls the system, and the kernel updates the entity added here.

```mojo {doctest="guide_system_component_writes" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Position]]()
```

```mojo {doctest="guide_system_component_writes" global=true}
    var moving = world.add_entity(Position(5, 0))
    var scheduler = Scheduler[ComponentTypes[Position]](world^)
    scheduler.add_system(AdvancePositions())
    scheduler.update()
    assert_equal(scheduler.world.storage.get[Position](moving).x, 6)
```
