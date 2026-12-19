### Fixed

- Borrow-check component references in kernels and row accessors per component. Passing one component mutably twice into a call, such as `swap(entity.get[A](), entity.get[A]())`, is a compile error, also from nested loops over one `KernelContext`. Different components, such as `add(entity.get[A](), entity.get[B]())`, can be passed mutably together. ([#340](https://github.com/larecs/larecs/pull/340))
