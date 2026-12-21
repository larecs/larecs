+++
type = "docs"
title = "Adding and removing entities"
weight = 20
+++

Use {{< api World.add_entity >}} to create an entity and get its handle. Pass
that handle to {{< api World.remove_entity >}} to delete it. Both calls require an
unlocked world. In a system, call the same methods on the scheduler-provided
{{< api WorldAccessor >}}.

```mojo {doctest="guide_add_remove_entities" global=true hide=true}
from larecs import World, Components, KernelContext, ComponentTypes

@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64

@fieldwise_init
struct Velocity(Copyable, Movable):
    var dx: Float64
    var dy: Float64

def place_batch(rows: KernelContext[Components.read_write[Position]()]):
    """Places each execution-local row one unit farther along the x axis."""
    for row in rows:
        row.get[Position]().x = Float64(row.idx)
```

```mojo {doctest="guide_add_remove_entities" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Position, Velocity]]()
```

```mojo {doctest="guide_add_remove_entities" global=true}
    var entity = world.add_entity()
    world.remove_entity(entity)
```

Pass initial component values to create a populated entity:

```mojo {doctest="guide_add_remove_entities" global=true}
    _ = world.add_entity(Position(0, 0), Velocity(1, 0))
```

## Batch addition

Create multiple entities with {{< api World.add_entities >}}.
The result is a movable, noncopyable {{< api EntityBatch >}} containing
exactly the new rows and owning the world's structural-change lock:

```mojo {doctest="guide_add_remove_entities" global=true}
    var created = world.add_entities(
        Position(0, 0), Velocity(1, 0), count=10
    )
    created.run[place_batch]()
    created^.release()
```

Use a `with` block to release the lock automatically, including when an error
or early return exits the block:

```mojo {doctest="guide_add_remove_entities" global=true}
    with world.add_entities(Position(0, 0), count=10) as selected:
        selected.add(Velocity(1, 0))
        selected.run[place_batch]()
        selected.run[place_batch]()
    # The structural lock is released here.
```

For an existing batch, write `with batch^ as selected:` to transfer
ownership into the manager. The bound batch cannot escape the block's
manager. The manager retains the lock until exit, even if the bound batch
is consumed or explicitly released inside the block.

> [!Note]
> A batch can run kernels repeatedly. Component-changing methods update
> its membership in place and retain the same lock; they return nothing.
> Call `batch^.release()` when finished, or let it be destroyed. While it
> lives, unrelated creation, deletion, and archetype changes are rejected.
> An empty batch is still locked and follows the same rule.

The lower-level `HostStorage.add_entities` remains available for setup code,
and returns `iteration.LockedEntityRange` (also named by the
`HostStorage.Iterator` type alias). It borrows storage and its lock manager,
records exact bounded batch rows, and supports `len`, `Bool`, iteration, and
mutable `unsafe_get` access. Copies share membership metadata but retain
independent cursor positions and structural locks; moves transfer the existing
lock. Exhaustion, including an empty result, retains the lock until destruction.

The beta concrete return type `LockedWorldEntityIterator` was renamed to
`LockedEntityRange`; explicit `HostStorage.Iterator` specializations use
`has_ranges=True` instead of `has_start_indices=True`. Inferred storage loops
need no change. See [decision 0024](../../adr/0024-locked-storage-ranges.md).

## Batch removal

Use {{< api EntityBatch.remove_entities remove_entities >}} to delete the
batch's exact members. The batch must hold the world's only structural lock.
A successful call empties the batch and retains the lock
until release or scope exit.

```mojo {doctest="guide_add_remove_entities" global=true}
    with world.add_entities(Position(0, 0), count=2) as temporary:
        temporary.remove_entities()
```

Use {{< api World.remove_entities >}} to delete all
entities matching a component filter. Release active queries and batches
before the call. For example, delete all entities with `Position`:

```mojo {doctest="guide_add_remove_entities" global=true}
    world.remove_entities[Components.read[Position]()]()
```

See [Queries and iteration](../queries_iteration) for filter syntax.

> [!Tip]
> Adding and removing many components in one go is significantly
> more efficient than adding and removing components
> one by one.

## Removal by value

Pass a filter and a predicate to {{< api World.remove_entities >}} to delete
the matching entities for which the predicate returns `True`. Use this when a
component value, rather than the set of components, decides which entities go.
In a system, call the same method on the scheduler-provided
{{< api WorldAccessor >}}.

> [!Tip]
> Use `remove_entities[filter, predicate]()` when you delete many entities at
> once. It determines all results first and then compacts each archetype with
> the fewest row moves that leave it dense. Collecting IDs for
> {{< api World.remove_entity >}}, or tagging entities for filtered removal,
> is slower; the [removal benchmark](../benchmarks#removal-by-predicate)
> compares the three.

The predicate is a function that takes an `EntityAccessor` for the filter and
returns `Bool`. Here it removes the entities that have left a field:

```mojo {doctest="guide_remove_by_value" global=true hide=true}
from std.testing import assert_equal
from larecs import World, Components, EntityAccessor, ComponentTypes

@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64
```

```mojo {doctest="guide_remove_by_value" global=true}
comptime positioned = Components.read[Position]()

def left_the_field(entity: EntityAccessor[positioned]) -> Bool:
    return entity.get[Position]().x > 100
```

```mojo {doctest="guide_remove_by_value" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Position]]()
```

```mojo {doctest="guide_remove_by_value" global=true}
    _ = world.add_entity(Position(10, 0))
    _ = world.add_entity(Position(200, 0))

    world.remove_entities[positioned, left_the_field]()
    assert_equal(len(world), 1)
```

The accessor reads the components that the filter includes. It cannot write
them, even if the filter declares them writable. The predicate cannot capture
variables or raise.

The call evaluates all matching entities before it removes the first one.
Removed IDs are recycled and the remaining handles stay valid. Like other
structural changes, it raises if a query or batch holds a structural lock, and
kernels cannot call it.

### Compare against a shared value

Compute a value that all entities are compared with, such as this year's
nutrition threshold, once before the call. To read it from a resource, give the
predicate a second argument of type `PredicateContext` that declares the
resource with `Resources.read`:

```mojo {doctest="guide_remove_by_shared_value" global=true hide=true}
from std.testing import assert_equal
from larecs import (
    ResourceTypes,
    ComponentTypes,
    World,
    Components,
    EntityAccessor,
    PredicateContext,
    Resources,
)

@fieldwise_init
struct Nutrition(Copyable, Movable):
    var value: Float64
```

```mojo {doctest="guide_remove_by_shared_value" global=true}
@fieldwise_init
struct Threshold(Copyable, Movable):
    var value: Float64

comptime trees = Components.read[Nutrition]()
comptime yearly = Resources.read[Threshold]()

def starved(
    tree: EntityAccessor[trees], context: PredicateContext[yearly]
) -> Bool:
    var threshold = context.resources.get[Threshold]().value
    return tree.get[Nutrition]().value < threshold
```

```mojo {doctest="guide_remove_by_shared_value" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Nutrition], ResourceTypes[Threshold]]()
```

```mojo {doctest="guide_remove_by_shared_value" global=true}
    for value in [0.2, 0.5, 0.9]:
        _ = world.add_entity(Nutrition(value))
    world.resources.add(Threshold(0.4))

    world.remove_entities[trees, starved]()
    assert_equal(len(world), 2)
```

The predicate reads resources as a kernel does. It cannot write them: declaring
write access does not compile. If a declared resource is missing, the call
raises before it removes any entity.

> [!Warning]
> Captures are experimental. Import them from `larecs.experimental`, which the
> stable API guarantee does not cover.

To pass a host local without storing it in a resource, declare it as a
{{< api "experimental/ReadCapture" "ReadCapture" >}} and bind it with
{{< api "experimental/read_capture" "read_capture" >}}, as for
[kernel captures](../systems_scheduler#passing-host-local-values-to-a-device-kernel):

```mojo {doctest="guide_remove_by_capture" global=true hide=true}
from std.testing import assert_equal
from larecs import World, Components, EntityAccessor, PredicateContext, ComponentTypes
from larecs.experimental import Captures, ReadCapture, read_capture

@fieldwise_init
struct Nutrition(Copyable, Movable):
    var value: Float64

comptime trees = Components.read[Nutrition]()
```

```mojo {doctest="guide_remove_by_capture" global=true}
comptime limits = Captures[ReadCapture["limit", Float64]]()

def below_limit(
    tree: EntityAccessor[trees], context: PredicateContext[captures=limits]
) -> Bool:
    return tree.get[Nutrition]().value < context.capture.get["limit"]()
```

```mojo {doctest="guide_remove_by_capture" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Nutrition]]()
    for value in [0.5, 0.9]:
        _ = world.add_entity(Nutrition(value))
```

```mojo {doctest="guide_remove_by_capture" global=true}
    var limit = 0.6
    world.remove_entities[trees, below_limit](read_capture["limit"](limit))
    assert_equal(len(world), 1)
```
