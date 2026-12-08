### Breaking changes

- Rename `SystemContext` to `WorldAccessor` for system lifecycle methods and `EntitySelection` to `EntityBatch` for exact locked batches. Standalone callers run kernels directly on `World` and pass their threaded settings per invocation. ([#349](https://github.com/larecs/larecs/pull/349))

### Added

- Expose exact locked batches for world creation, filtered component mutations, and cluster lookup. Batches inherit scheduler settings when created through a world accessor and accept a per-run threaded override. ([#349](https://github.com/larecs/larecs/pull/349))
