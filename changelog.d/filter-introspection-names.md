### Breaking changes

- `Filter.includes[T]()` and `Filter.excludes[T]()` now return `Bool`. Migration: where you need the index, replace `filter.includes[T]()` with `filter.index_of[T]()` and `filter.excludes[T]()` with `filter.excluded_index_of[T]()`; where you compare the result with `-1`, use the predicate alone. ([#373](https://github.com/larecs/larecs/pull/373))

### Added

- Add `Filter.index_of[T]()` and `Filter.excluded_index_of[T]()`, which return the component's position or `-1`. ([#373](https://github.com/larecs/larecs/pull/373))
