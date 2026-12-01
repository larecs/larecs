### Breaking changes

- Use `Components.read_write[T]()` or `Filter().read_write[T]()` in place of `Filter().include[T]()`.
- Use `Resources.read_write[T]()` in place of `Resources[T]()` and `Resources()` for an empty declaration. Use `ResourceSpec` in generic type annotations.
- Use `ComponentTypes[T]()` in place of `Components[T]()` when passing a list of component types, such as the types to remove in `replace`.

### Added

- Build kernel access declarations with one trailing constructor call, as in `Components.read[A].write[B]()` and `Resources.read[X].read_write[Y]()`. ([#336](https://github.com/larecs/larecs/issues/336))
