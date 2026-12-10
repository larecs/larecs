### Added

- Remove entities by component value with `remove_entities[filter, predicate]()` on `World` or `WorldAccessor`. The predicate reads one entity through a read-only `EntityAccessor`, now exported from `larecs`, and the matching entities are removed in one pass. To compare entities with a shared value, give the predicate a `PredicateContext` that reads resources or experimental captures. ([#374](https://github.com/larecs/larecs/pull/374))
