### Fixed

- Merge repeated component mentions in a `Filter` instead of appending duplicate types. `Components.read[A].write[A]()` now equals `Components.read_write[A]()`, repeating a selector or a type within one call is idempotent, and `len(filter)` counts each included component once. Previously such filters failed deep inside the component manager with a duplicate-type error. ([#370](https://github.com/larecs/larecs/pull/370))
