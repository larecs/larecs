### Breaking changes

- Require Mojo 1.3, MAX 26.8, and mojo-tracy 2.1. ([#392](https://github.com/larecs/larecs/pull/392), [#393](https://github.com/larecs/larecs/pull/393), [#397](https://github.com/larecs/larecs/pull/397))
- Parameterize `AtomicValue`, `AtomicView`, and `CompareExchangeResult` on a
  `DType` instead of a scalar type: write `AtomicValue[DType.uint32]` and
  `AtomicView[True, DType.int32, origin]` in place of `AtomicValue[UInt32]`
  and `AtomicView[True, Int32, origin]`. Values stay `UInt32` and `Int32`.
  ([#392](https://github.com/larecs/larecs/pull/392))
