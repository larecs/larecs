### Breaking changes

- `Filter.includes[T]()` and `Filter.excludes[T]()` now return `Bool`. Migration: replace `filter.includes[T]()` where you need the index with `filter.index_of[T]()`, replace `filter.excludes[T]()` with `filter.excluded_index_of[T]()`, and replace `!= -1` checks with the predicates. ([#373](https://github.com/larecs/larecs/pull/373))

### Added

- Add `Filter.index_of[T]()` and `Filter.excluded_index_of[T]()`, which return the component's position or `-1`. ([#373](https://github.com/larecs/larecs/pull/373))
