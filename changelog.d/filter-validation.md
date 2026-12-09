### Changed

- Validate filters inside `Filter`. A filter that includes and excludes the same component type, or that includes or excludes a type the `World` does not register, now fails to compile with a message that names the type, instead of silently matching nothing or failing in the component manager. ([#372](https://github.com/larecs/larecs/pull/372))
