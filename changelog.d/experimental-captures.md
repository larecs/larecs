### Breaking changes

- Move kernel captures to the new `larecs.experimental` module, which the stable API guarantee does not cover. `Captures`, `ReadCapture`, `MutCapture`, `read_capture`, and `mut_capture` are no longer exported from `larecs`; change `from larecs import Captures` to `from larecs.experimental import Captures`. Captures are experimental because mutable captures can alias until disjoint origins land. ([#368](https://github.com/larecs/larecs/pull/368), [#378](https://github.com/larecs/larecs/pull/378))
- Rename the `Value` associated type of `CaptureSpec` and `CaptureBindingType` to `ValueType`. Code that implements these traits or reads `Spec.Value` must use `ValueType`. ([#368](https://github.com/larecs/larecs/pull/368))
