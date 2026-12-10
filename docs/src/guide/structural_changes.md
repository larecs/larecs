+++
type = "docs"
title = "Create and remove entities in batches"
weight = 5
+++

Create a batch of entities, change their components, and run kernels on only
those entities with a scoped batch. Then remove entities once the scope
ends. [Create and remove particles](../../start/growing_simulation) runs this
code and checks the result.

{{< example file="particles/lifecycle.mojo" region="write_only" >}}

{{< example file="particles/lifecycle.mojo" region="lifecycle" >}}

`context.add_entities` creates three particles and returns a batch of
exactly those three. Inside the `with` block, `selected.add`, `selected.run`,
and other batch methods act on those particles only. After the block,
`remove_entities` deletes the stationary particles selected by the predicate below.

## Values versus structure

Assigning `position.x` in a kernel changes a value. Creating or deleting an
entity, or adding or removing a component type, changes the world's
*structure*. A structural change can move rows in memory. After one, discard
component references and row accessors, and look components up again by
entity handle. Kernels cannot change structure because their row ranges and
component references would become invalid during iteration.

## Select exactly the entities you change

These operations on `World` and `WorldAccessor` return an `EntityBatch`:

- {{< api WorldAccessor.add_entities >}} selects exactly the new entities.
- {{< api WorldAccessor.add >}}, {{< api WorldAccessor.remove >}}, and
  {{< api WorldAccessor.replace >}} select the entities that match the filter
  you pass. {{< api World.set_or_add >}} also returns those rows after overwriting
  present components and adding missing ones.

A batch keeps its members when their components change. Its `add`,
`remove`, and `replace` methods change the members' components in place and
return nothing; `remove` removes components, not entities. Its `run` method
visits the members that also match the kernel's filter, and never other
entities with the same components.

{{< api EntityBatch >}}
documents every batch method.

## End the structural lock with `with`

A batch holds a structural lock until it is released. While any lock is
held, unrelated entity creation, entity deletion, and component additions or
removals raise a locked-world error because moving rows would invalidate the
active query or batch.

- Use `with` so the lock ends when the block ends, including on an error or an
  early return.
- To scope a batch you already hold, write `with batch^ as selected:`.
- Inside `with`, the lock lasts until the block ends, even if you release the
  bound batch earlier.
- Without `with`, the lock ends when you call the consuming `release` method
  or the batch is destroyed.

Batches are movable but not copyable.

## Empty and invalid batches

- `add_entities` with `count=0` returns an empty batch that
  still holds a lock.
- Running a kernel on an empty batch never runs the kernel body.
- A negative `count` raises.

## Remove entities

`World` and `WorldAccessor` can delete one entity by handle with
{{< api World.remove_entity >}} or all entities matching a filter with
{{< api World.remove_entities >}}. Both operations require an unlocked world.
To delete only a batch's members, call {{< api EntityBatch.remove_entities >}}.
The batch must hold the world's only structural lock. It becomes empty and
retains that lock until release.

### Remove entities by component value

Pass a non-capturing, non-raising predicate as the second compile-time
argument to `remove_entities`. In the example, `stationary` selects particles
with a position and no velocity, and `is_outside` chooses those left of the
origin.

{{< example file="particles/lifecycle.mojo" region="predicate" >}}

The filter declares what the predicate can read. Larecs evaluates all matches
before moving rows, so each predicate sees the original components. Do not rely
on the order predicates run.

## Create entities outside a system

Use {{< api World.add_entities >}} directly in setup or standalone code. In a
system, use {{< api WorldAccessor.add_entities >}}. The lower-level
{{< api HostStorage.add_entities >}} returns a locked storage row range for
direct component access.

## Next steps

- [Update entities with systems and kernels](../systems_kernels#compare-handles-queries-and-selections)
  compares batches with queries and entity handles.
- [Change one entity's components](../single_entity) shows the
  single-entity storage operations.
