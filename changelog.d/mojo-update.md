### Breaking changes

- Require Mojo 1.2, MAX 26.7, and mojo-tracy 2.0. ([#392](https://github.com/larecs/larecs/pull/392), [#393](https://github.com/larecs/larecs/pull/393))
- Parameterize `AtomicValue`, `AtomicView`, and `CompareExchangeResult` on a
  `DType` instead of a scalar type: write `AtomicValue[DType.uint32]` and
  `AtomicView[True, DType.int32, origin]` in place of `AtomicValue[UInt32]`
  and `AtomicView[True, Int32, origin]`. Values stay `UInt32` and `Int32`.
  ([#392](https://github.com/larecs/larecs/pull/392))
