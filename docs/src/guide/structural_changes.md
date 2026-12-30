+++
type = "docs"
title = "Change entity structure"
weight = 5
aliases = ["/guide/single_entity/"]
+++

Create and remove entities, and add, remove, or replace their components,
for one entity by handle or for many at once. These are *structural changes*:
they change which components entities have, so Larecs may move rows in memory.
To change component values without moving rows, see
[Read and change components by handle](../data_model#read-and-change-components-by-handle)
or use a [kernel](../systems_kernels).

[](#lst-lifecycle) creates a batch, changes it, and removes entities after
the batch ends. It uses the write-only kernel in [](#lst-reset-position).
[Create and remove particles](../../start/growing_simulation) runs this code
and checks the result.

:::listing[A write-only kernel that resets positions]{#lst-reset-position}
{{< example file="particles/lifecycle.mojo" region="write_only" >}}
:::

:::listing[Create a scoped batch, change it, and remove entities afterwards]{#lst-lifecycle}
{{< example file="particles/lifecycle.mojo" region="lifecycle" >}}
:::

`context.add_entities` creates three particles and returns a batch of
exactly those three. Inside the `with` block, `selected.add`, `selected.run`,
and other batch methods act on those particles only. After the block,
`remove_entities` deletes the stationary particles selected by the predicate
in [](#lst-predicate).

The batch holds a *structural lock* so that its member list stays valid while
you work on it. A structural lock is a guard that keeps rows in place. While
the lock is held, other structural changes raise a locked-world error.
`remove_entities` needs an unlocked world, so the batch's lock must end
first. The `with` block ends the lock when the block exits, even if a call
inside raises.

## Values versus structure

Assigning `position.x` in a kernel changes a value. Creating or deleting an
entity, or adding or removing a component type, changes the world's
*structure*. A structural change can move rows in memory. After one,
component references and row accessors are invalid; look components up again
by entity handle. Kernels cannot change structure because their row ranges and
component references would become invalid during iteration.

## Change one entity's components

The examples in this section use one more component, `Frozen`, in
[](#lst-structure-setup), and two particles in [](#lst-structure-entities).
`Frozen` replaces `Velocity` when a particle stops.

In a system, `WorldAccessor` offers `add_entity`, `remove_entity`, and the
single-entity `set_or_add`. The calls on `world.storage` in this section are
for code outside a system.

:::listing[The `Frozen` component]{#lst-structure-setup}
{{< example file="particles/entity_structure.mojo" region="components" >}}
:::

:::listing[Two particles for the single-entity examples]{#lst-structure-entities}
{{< example file="particles/entity_structure.mojo" region="setup" >}}
:::

{{< api HostStorage.add >}} and {{< api HostStorage.remove >}} accept any
number of components, as in [](#lst-add-remove). Each call moves the entity to
the storage for its new composition.

:::listing[Add and remove a component]{#lst-add-remove}
{{< example file="particles/entity_structure.mojo" region="add_remove" >}}
:::

{{< api HostStorage.replace >}} names the components to remove, and
{{< api Replacer.by >}} supplies the components to add. The entity moves once;
a separate `remove` followed by `add` moves it twice. [](#lst-replace) replaces
`walker`'s velocity with a `Frozen` marker.

:::listing[Replace `Velocity` with `Frozen` in one move]{#lst-replace}
{{< example file="particles/entity_structure.mojo" region="replace" >}}
:::

When the composition is unknown, {{< api World.set_or_add >}} overwrites the
components that the entity has and adds the missing ones. [](#lst-upsert)
overwrites the marker's position and adds its velocity. A filtered form updates
every matching entity and returns a batch, as described in the next section.

:::listing[Set or add components]{#lst-upsert}
{{< example file="particles/entity_structure.mojo" region="upsert" >}}
:::

[](#tbl-entity-failures) lists when these calls raise, and [](#lst-failures)
checks each case.

:::table[When single-entity structural changes raise]{#tbl-entity-failures}
| Situation | Result |
| --- | --- |
| The entity was removed | Every operation on its handle raises. |
| `remove` names a component that the entity lacks | The call raises. |
| `add` names a component that the entity already has | The call raises and names the component. Use `set_or_add` if either composition is valid. |
| A query or entity batch holds a structural lock | `add`, `remove`, `replace`, and `set_or_add` raise; end the query or close the `with` block first. |
:::

:::listing[Failing structural changes]{#lst-failures}
{{< example file="particles/entity_structure.mojo" region="failures" >}}
:::

## Select exactly the entities you change

These operations on `World` and `WorldAccessor` return an `EntityBatch`:

- {{< api WorldAccessor.add_entities >}} selects exactly the new entities.
- {{< api WorldAccessor.add >}}, {{< api WorldAccessor.remove >}}, and
  {{< api WorldAccessor.replace >}} select the entities that match the filter
  you pass. {{< api World.set_or_add >}} also returns those rows after
  overwriting present components and adding missing ones.

`replace` takes its filter as `matching=`, as in
`world.replace[ComponentTypes[Position](), matching=moving](Velocity(2.0, 2.0))`.
`add` and `remove` take `filter=`.

`add`, `remove`, and `replace` on `World` and `WorldAccessor` take a filter,
whereas the batch's own `add`, `remove`, and `replace` act on its members. A
batch keeps its members when their components change. The batch methods change
the members' components in place and return nothing. On a batch, `remove`
removes components, not entities. The batch's `run` method visits the members
that also match the kernel's filter, and never other entities with the same
components.

{{< api EntityBatch >}}
documents every batch method.

## End the structural lock with `with`

A batch holds a structural lock until the batch is released. While any lock is
held, unrelated structural changes raise a locked-world error because moving
rows would invalidate the active query or batch. Those changes include creating
or deleting entities and adding or removing components.

- Use `with` so the lock ends when the block ends, including on an error or an
  early return.
- To scope a batch that you already hold, write `with batch^ as selected:`.
- Inside `with`, the lock lasts until the block ends, even if you release the
  bound batch earlier.
- Without `with`, the lock ends when you call the consuming `release` method
  or the batch is destroyed.

Batches are movable but not copyable.

## Empty and invalid batches

- `add_entities` with `count=0` returns an empty batch that still holds a
  lock.
- Running a kernel on an empty batch never runs the kernel body.
- A negative `count` raises.

## Remove entities

`World` and `WorldAccessor` can delete one entity by handle with
{{< api World.remove_entity >}} or all entities matching a filter with
{{< api World.remove_entities >}}. Both operations require an unlocked world.
To delete only a batch's members, call {{< api EntityBatch.remove_entities >}}.
The batch must hold the world's only structural lock. The batch becomes empty
and retains that lock until release.

### Remove entities by component value

Pass a non-raising predicate as the second compile-time argument to
`remove_entities`. In [](#lst-predicate), `stationary` selects particles with
a position and no velocity, and `is_outside` chooses those left of the
origin.

:::listing[The filter and predicate that select stationary particles left of the origin]{#lst-predicate}
{{< example file="particles/lifecycle.mojo" region="predicate" >}}
:::

The filter declares what the predicate can read. Larecs evaluates all matches
before moving rows, so each predicate sees the original components. Do not rely
on the order predicates run.

> [!Tip]
> When you delete many entities at once, use
> `remove_entities[filter, predicate]()`. It evaluates all entities first, then
> compacts each archetype with the fewest row moves that leave it dense.
> Collecting IDs needs an extra query pass and one
> {{< api World.remove_entity >}} call per entity. Tagging first moves
> each tagged entity to another archetype. The
> {{< repo docs/benchmarks/README.md#removal-by-predicate "removal benchmark" >}}
> measures all three methods.

### Compare against a shared value

This section's examples remove trees whose nutrition is below a threshold.
The predicate compares all entities with one shared value, such as this year's
nutrition threshold, so compute it once before the call. To read it from a
resource, give the predicate a second `PredicateContext` argument. Declare the
resource with `Resources.read`, as in [](#lst-threshold-predicate).
[](#lst-threshold-removal) adds the threshold and removes the entities below
the threshold.

```mojo {doctest="guide_remove_by_shared_value" global=true hide=true}
from std.testing import assert_equal
from larecs import (
    ComponentTypes,
    ResourceTypes,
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

:::listing[A predicate that reads a threshold resource]{#lst-threshold-predicate}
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
:::

```mojo {doctest="guide_remove_by_shared_value" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Nutrition], ResourceTypes[Threshold]]()
```

:::listing[Remove the entities below the threshold]{#lst-threshold-removal}
```mojo {doctest="guide_remove_by_shared_value" global=true}
    for value in [0.2, 0.5, 0.9]:
        _ = world.add_entity(Nutrition(value))
    world.resources.add(Threshold(0.4))

    world.remove_entities[trees, starved]()
    assert_equal(len(world), 2)
```
:::

The predicate reads resources as a kernel does. It cannot write them: declaring
write access does not compile. If a declared resource is missing, the call
raises before it removes any entity.

> [!Warning]
> Captures are experimental. Import them from `larecs.experimental`, which the
> stable API guarantee does not cover.

You can pass a host local without storing it in a resource. Declare the local
as a {{< api experimental.ReadCapture ReadCapture >}} and bind it with
{{< api experimental.read_capture read_capture >}}, as for
[kernel captures](../execution_backends#bind-named-captures-to-a-thin-kernel).
[](#lst-capture-predicate) declares the capture, and [](#lst-capture-removal)
binds it.

```mojo {doctest="guide_remove_by_capture" global=true hide=true}
from std.testing import assert_equal
from larecs import (
    ComponentTypes,
    World,
    Components,
    EntityAccessor,
    PredicateContext,
)
from larecs.experimental import Captures, ReadCapture, read_capture

@fieldwise_init
struct Nutrition(Copyable, Movable):
    var value: Float64

comptime trees = Components.read[Nutrition]()
```

:::listing[A predicate that reads a captured limit]{#lst-capture-predicate}
```mojo {doctest="guide_remove_by_capture" global=true}
comptime limits = Captures[ReadCapture["limit", Float64]]()

def below_limit(
    tree: EntityAccessor[trees], context: PredicateContext[captures=limits]
) -> Bool:
    return tree.get[Nutrition]().value < context.capture.get["limit"]()
```
:::

```mojo {doctest="guide_remove_by_capture" global=true hide=true}
def main() raises:
    var world = World[ComponentTypes[Nutrition]]()
    for value in [0.5, 0.9]:
        _ = world.add_entity(Nutrition(value))
```

:::listing[Bind the local limit and remove the entities below it]{#lst-capture-removal}
```mojo {doctest="guide_remove_by_capture" global=true}
    var limit = 0.6
    world.remove_entities[trees, below_limit](read_capture["limit"](limit))
    assert_equal(len(world), 1)
```
:::

## Create entities outside a system

Use {{< api World.add_entities >}} directly in setup or standalone code. In a
system, use {{< api WorldAccessor.add_entities >}}. The lower-level
{{< api HostStorage.add_entities >}} returns a locked storage row range for
direct component access.

## Compare handles, queries, and batches

[](#tbl-handles-queries-batches) summarizes how long each kind of value stays
valid and which structural lock it holds.

:::table[Entity handles, queries, and batches]{#tbl-handles-queries-batches}
| Value | Copy and move | Structural lock | Use |
| --- | --- | --- | --- |
| Entity handle | Copyable and movable | None | The stable handle for an entity in storage calls; survives row movement, not deletion |
| Query row accessor | Movable, not copyable | Held by its query | Read the query's components; discard before structural changes |
| Query | Copy: own cursor and lock. Move: transfers the lock | Until destroyed, even when exhausted or empty | Read-only traversal |
| Entity batch | Movable, not copyable | Until released, destroyed, or its `with` block ends, even when empty | Change components and run kernels on exactly its members |
| Storage batch range ({{< api HostStorage.add_entities >}}) | Copy: own cursor and lock. Move: transfers the lock | Until destroyed, even when exhausted or empty | Low-level traversal and mutable `unsafe_get`; no `run` |
:::

## Next steps

- [Model data with entities and components](../data_model) reads and changes
  component values without structural changes.
- [Update entities with systems and kernels](../systems_kernels) runs a change
  on every matching entity.
