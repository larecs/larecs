### Breaking changes

- Rename `SystemContext` to `WorldAccessor` for system lifecycle methods and `EntitySelection` to `EntityBatch` for exact locked batches. Standalone callers run kernels directly on `World` and pass their threaded settings per invocation. ([#349](https://github.com/larecs/larecs/pull/349))
- Replace `SystemContext.world` access with `WorldAccessor` methods in systems. Use `context.query[filter]()` for queries, `context.resources()` for resource storage, and the accessor’s entity and maintenance methods for structural operations. ([#349](https://github.com/larecs/larecs/pull/349))

### Added

- Expose exact locked batches for world creation, filtered component mutations, and cluster lookup. Batches inherit scheduler settings when created through a world accessor and accept a per-run threaded override. ([#349](https://github.com/larecs/larecs/pull/349))
- Create or delete a single entity with `add_entity` or `remove_entity`, delete all matching entities with `remove_entities[filter]()`, and run explicit row layout maintenance with `maintain_row_layout` on `World` or `WorldAccessor`. Use `EntityBatch.remove_entities` to delete a batch's exact members. ([#349](https://github.com/larecs/larecs/pull/349), [#369](https://github.com/larecs/larecs/pull/369))
