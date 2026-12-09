### Breaking changes

- Reject a `World` or `HostStorage` that lists a component type twice at compile time. Remove the repeated type. ([#380](https://github.com/larecs/larecs/pull/380))

### Changed

- Name the offending type in compile errors about unregistered or repeated component types. ([#380](https://github.com/larecs/larecs/pull/380))
