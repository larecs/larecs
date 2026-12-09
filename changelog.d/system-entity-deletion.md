### Breaking changes

- Replace `SystemContext.world` access with `WorldAccessor` methods in systems. Use `context.query[filter]()` for queries, `context.resources()` for resource storage, and the accessor’s entity and maintenance methods for structural operations. ([#349](https://github.com/larecs/larecs/pull/349))

### Added

- Create or delete a single entity with `add_entity` or `remove_entity`, delete all matching entities with `remove_entities[filter]()`, and run explicit spatial maintenance with `maintain_spatial` on `World` or `WorldAccessor`. Use `EntityBatch.remove_entities` to delete a batch's exact members. ([#349](https://github.com/larecs/larecs/pull/349))
