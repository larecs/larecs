### Fixed

- Accept trivially copyable and trivially deletable components in device kernels, including ordinary scalar-field structs. ([#324](https://github.com/larecs/larecs/pull/324))

### Removed

- **Breaking:** Remove `DeviceComponentStorage.copy_from_host` and `DeviceComponentStorage.copy_to_host`. Run kernels with `ExecutionBackend.DEVICE` instead, which transfers the component columns the filter declares. ([#402](https://github.com/larecs/larecs/pull/402))
