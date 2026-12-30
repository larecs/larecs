+++
type = "docs"
title = "Queries and iteration"
weight = 40
+++

Iterating over entities can be done via
classic `for` loops applied to [queries](#queries). Queries provide
read-only access to their results. In application logic, systems are the
principal place for mutations; use a
[kernel](#processing-components-with-kernels) to update components across all
entities matching a filter.

## Queries

The {{< api HostStorage.query query >}} method of
{{< api HostStorage >}} allows to iterate over all
entities with or without a specific
set of components. It takes a compile-time {{< api Filter >}}
that specifies which components entities must have or lack. See
[composing filters](#composing-filters) for how to build one. The following
examples query entities with a `Position` component.

```mojo {doctest="guide_queries_iteration" global=true hide=true}
from larecs import World, Components, KernelContext, ComponentTypes

@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64

@fieldwise_init
struct Velocity(Copyable, Movable):
    var dx: Float64
    var dy: Float64

comptime move_filter = Components.read_write[Position].read[Velocity]()

def move_entities(context: KernelContext[move_filter]):
    for entity in context:
        ref pos = entity.get[Position]()
        ref vel = entity.get[Velocity]()
        pos.x += vel.dx
        pos.y += vel.dy
```

```mojo {doctest="guide_queries_iteration" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Position, Velocity]]()
```

```mojo {doctest="guide_queries_iteration" global=true}
    # Add entities with different components
    _ = world.storage.add_entity()
    _ = world.storage.add_entity(Position(0, 0))
    _ = world.storage.add_entity(Velocity(1, 0))
    _ = world.storage.add_entity(Position(1, 0), Velocity(1, 0))

    # Query all entities that have a position.
    var query = world.query[Components.read_write[Position]()]()

    # Of the entities we have just added,
    # two have a position component
    print(len(query)) # "2"

    # Query iterators are copyable. A copy starts at the same position.
    var query_copy = query.copy()

    # Now let us iterate over the queried entities
    # (`^` transfers this iterator into the loop without copying it).
    for entity in query^:
        ref pos = entity.get[Position]()
        print(
            "Entity at position: ("
            + String(pos.x) + ", " + String(pos.y) + ")"
        )

    # The copy has an independent cursor, so it can be consumed separately.
    for _ in query_copy^:
        pass
```

The filter can also exclude entities that have
certain components. For example, if we want to iterate
over all entities that have a `Position` component
but not a `Velocity` component, we can do this
using {{< api Filter.exclude exclude >}}:

```mojo {doctest="guide_queries_iteration" global=true}
    var excluding_query = world.query[
        Components.read_write[Position].exclude[Velocity]()
    ]()
    print(len(excluding_query)) # "1"
```

Furthermore, we can also query for entities that have
exactly the components we are looking for but no more.
This can be done using {{< api Filter.exclusive exclusive >}}.
For example, if we want to iterate
over all entities that have only a `Position` component,
we can do this as follows:

```mojo {doctest="guide_queries_iteration" global=true}
    var exclusive_query = world.query[
        Components.read_write[Position].exclusive()
    ]()
    print(len(exclusive_query)) # "1"
```

> [!Note]
> Determining the length of a query is not a trivial operation
> and may require an internal iteration if the ECS involves many components.
> Therefore, it is advisable to avoid applying the `len` function
> to queries in "hot" code. Nonetheless, the `len` function
> is much faster than counting entities manually by iterating over a query.

## Composing filters

Start from `Components`, chain selectors, and call `()` once on the
final type:

- {{< api Filter.read read >}}, {{< api Filter.write write >}}, and
  {{< api Filter.read_write read_write >}} require components and declare how
  they are accessed.
- {{< api Filter.exclude exclude >}} rejects entities with a component.
- {{< api Filter.exclusive exclusive >}} rejects every component the filter
  does not include.

Each selector returns a new filter *type*. The trailing `()` constructs the
value that `query` and `KernelContext` take, so a chain without it does not
work as a filter.

You can extend a named filter with further selectors. The original stays
unchanged:

```mojo {doctest="guide_queries_iteration" global=true}
    comptime positioned = Components.read[Position]()
    comptime resting = positioned.exclude[Velocity]()

    print(len(world.query[positioned]())) # "2"
    print(len(world.query[resting]())) # "1"
```

Selectors combine as a union. `Components.read[Position].write[Position]()` is
the same filter as `Components.read_write[Position]()`, and repeating a
selector changes nothing. A filter that includes and excludes the same
component, or names a component the world does not register, fails to compile.

## Iterating over queries

As we have seen, we can iterate over queries using a for loop.
Here, the control variable ("entity") is an {{< api ArchetypeRowAccessor >}}
object, i.e., not technically an {{< api Entity >}}, which is
merely an identifier of an entity. Instead, the `ArchetypeRowAccessor`
directly provides methods to get and check the existence
of components, so that we do not need to call the storage's
methods for this, making the code more efficient. Since `query`'s
iterator gives read-only access, components can only be read this
way, not written. Use a [kernel](#processing-components-with-kernels) from a
system to mutate matching components.

Because a query's filter guarantees which components every matching
entity has, {{< api ArchetypeRowAccessor.get get >}} checks its
component type against that filter at _compile time_: requesting a
component the filter didn't include is a compile error, not a runtime
one. For a component the filter doesn't guarantee -- typically one
you only conditionally access after checking
{{< api ArchetypeRowAccessor.has has >}} -- use
{{< api ArchetypeRowAccessor.unsafe_get unsafe_get >}} instead, which
checks at runtime and raises if the component is missing.

```mojo {doctest="guide_queries_iteration" global=true}
    for entity in world.query[Components.read_write[Position]()]():
        ref pos = entity.get[Position]()
        print(
            "Entity at position: ("
            + String(pos.x) + ", " + String(pos.y) + ")"
        )
        if entity.has[Velocity]():
            # `Velocity` isn't included by this query's filter, so it isn't
            # guaranteed to exist on every matching entity -- `get` would be
            # a compile error here. `unsafe_get` is the checked-at-runtime
            # escape hatch for exactly this case.
            ref vel = entity.unsafe_get[Velocity]()
            # Also print the velocity
            print(
                " - with velocity ("
                + String(vel.dx) + ", " + String(vel.dy) + ")"
            )
```

> [!Note]
> The `ArchetypeRowAccessor` is only valid while its query is alive.
> Using it, or a component reference obtained from it, after the query
> ends is undefined behavior: the query's lock is released, and a later
> structural change can move or free the row. Use
> {{< api ArchetypeRowAccessor.get_entity >}} if you need to keep the
> entity for later.

## Processing components with kernels

A kernel is a component-processing function passed to
{{< api World.run >}}, {{< api WorldAccessor.run >}}, or
{{< api EntityBatch.run >}}. It receives a {{< api KernelContext >}} and
iterates over the entities matching its filter. The filter declares which
components the kernel can write and which it can only read. The same kernel
can run on the host or, for supported component types, an accelerator device.

The `move_entities` kernel declared above writes `Position` and only reads
`Velocity`. Run it directly on the world:

```mojo {doctest="guide_queries_iteration" global=true}
    world.run[move_entities]()
```

Running the kernel on a batch intersects its filter with the batch's saved
ranges and preserves the batch's membership. Host row indices are local to each
range and device row indices are local to the packed launch.

In an application, the scheduler supplies a world accessor to each system's
lifecycle methods, and the system calls `run` from there. The system is the
scheduled unit of application logic; the kernel is the function it delegates
filtered component processing to. See
[Systems and the scheduler](../systems_scheduler) for the complete pattern.

With a [`GROUPING` row layout](spatial_clustering.md#grouping-into-cluster-local-stores),
ordinary queries traverse all matching blocks and staging rows. Logical
archetype composition and query membership stay the same; row indices name a
physical store and are not stable identifiers. Query locks and independent copy
cursors apply across block boundaries too.

Queries return `iteration.LockedEntityRange` through `HostStorage.Iterator`.
They share immutable store indices across copies; each copy owns its traversal
position and a separate structural lock. Query access stays read-only. For
execution on changed rows, use `World` or `WorldAccessor` batch operations and
`EntityBatch.run`; low-level storage ranges are described in
[batch creation](../adding_and_removing_entities).
