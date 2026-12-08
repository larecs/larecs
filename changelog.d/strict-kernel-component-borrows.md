### Fixed

- Borrow-check component references in kernels. Passing two references from one `KernelContext` mutably into the same call, such as `swap(entity.get[A](), entity.get[A]())`, is now a compile error. This also applies to different components. ([#340](https://github.com/larecs/larecs/pull/340))
