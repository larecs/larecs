### Breaking changes

- Declare a world's component and resource types as type lists: `World[ComponentTypes[Position, Velocity], ResourceTypes[Time]]`, and `Scheduler` likewise. `ResourceTypes` defaults to none. Replace `World[A, B]` with `World[ComponentTypes[A, B]]`, and list every resource type a world stores in `ResourceTypes[...]`; resource operations on undeclared types, and runs of kernels that require one, are compile errors. Code that names the storage type writes `HostStorage[*World[ComponentTypes[A, B]].component_types]`, since `HostStorage[A, B]` no longer matches `world.storage`.

- Store resources inside `ResourceStorage` instead of in separate heap allocations. Moving a world now moves its resources, so a raw pointer to a resource is invalid after the move.

### Fixed

- Borrow-check resource references per resource type. References from `world.resources.get` can be borrowed mutably together for different resources, passing one resource mutably twice into a call is a compile error, and a reference is unusable after the next mutating call on the storage or world, such as `World.run`.
