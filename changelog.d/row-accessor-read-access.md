### Changed

- `ArchetypeRowAccessor.get[T]` now fails to compile when its filter declares `T` write-only, matching `EntityAccessor.get`, and `ArchetypeRowAccessor.set` fails to compile for a component its filter includes read-only. Host queries that read a component through `Filter.write` must declare it with `Filter.read` or `Filter.read_write`. `unsafe_get` still bypasses the filter. ([#371](https://github.com/larecs/larecs/pull/371))
