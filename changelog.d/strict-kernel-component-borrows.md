### Fixed

- Borrow-check component references in kernels and row accessors per component. Passing one component mutably twice into a call, such as `swap(entity.get[A](), entity.get[A]())`, is a compile error, also from nested loops over one `KernelContext`. Different components, such as `add(entity.get[A](), entity.get[B]())`, can be passed mutably together. ([#340](https://github.com/larecs/larecs/pull/340))
- **Breaking:** `KernelContext` can no longer be copied, because references from two copies could alias without a compile error. Iterate the same context again instead. ([#395](https://github.com/larecs/larecs/pull/395))
- **Breaking:** Remove `KernelContext.Columns`. Larecs builds the component columns of a context itself; read them by iterating the context. ([#395](https://github.com/larecs/larecs/pull/395))
- **Breaking:** `EntityAccessor` can no longer be imported from `larecs.entity`. Use `from larecs import EntityAccessor`. ([#403](https://github.com/larecs/larecs/pull/403))
