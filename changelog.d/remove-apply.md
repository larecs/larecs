### Removed

- Remove `HostStorage.apply`. Run a kernel with `World.run` instead, declaring every accessed component in its `KernelContext` filter. ([#377](https://github.com/larecs/larecs/pull/377))
- Remove the `load`, `store`, `load2`, and `store2` SIMD helpers from `larecs.test_utils`. ([#377](https://github.com/larecs/larecs/pull/377))
