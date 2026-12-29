### Breaking changes

- Move kernel captures to the new `larecs.experimental` module, which the stable API guarantee does not cover. `Captures`, `ReadCapture`, `MutCapture`, `read_capture`, and `mut_capture` are no longer exported from `larecs`; change `from larecs import Captures` to `from larecs.experimental import Captures`. ([#368](https://github.com/larecs/larecs/pull/368), [#378](https://github.com/larecs/larecs/pull/378))
- Rename the `Value` associated type of `CaptureSpec` and `CaptureBindingType` to `ValueType`. Code that implements these traits or reads `Spec.Value` must use `ValueType`. ([#368](https://github.com/larecs/larecs/pull/368))
- `PredicateContext` and the `capture` accessor of both kernel and predicate contexts can no longer be copied, because references from two copies could alias without a compile error. Pass the context by reference instead. ([#398](https://github.com/larecs/larecs/pull/398))

### Fixed

- Borrow-check kernel capture references per capture. Passing one mutable capture twice into a call, such as `swap(context.capture.get["a"](), context.capture.get["a"]())`, is a compile error; different captures can be passed mutably together. ([#398](https://github.com/larecs/larecs/pull/398))
