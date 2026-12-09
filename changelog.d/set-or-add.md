### Added

- Add `set_or_add` on `World` and `WorldAccessor` to upsert components: it overwrites present components and adds missing ones, for one entity or for all entities matching a filter. The filtered form returns a locked batch of the matching entities. ([#379](https://github.com/larecs/larecs/pull/379))
