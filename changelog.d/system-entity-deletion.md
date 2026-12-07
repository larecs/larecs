### Breaking changes

- Replace `SystemContext.world` access with context methods. Use `context.query[filter]()` for queries, `context.resources()` for resource storage, and the context's entity and maintenance methods for structural operations. ([#349](https://github.com/larecs/larecs/pull/349))

### Added

- Create or delete a single entity with `SystemContext.add_entity` or `SystemContext.remove_entity`. Delete filtered entities with `SystemContext.remove_entities`, delete the exact selected batch with `EntitySelection.remove_entities`, and run explicit spatial maintenance with `SystemContext.maintain_spatial`. ([#349](https://github.com/larecs/larecs/pull/349))
