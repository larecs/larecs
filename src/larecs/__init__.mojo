"""
Larecs🌲 is a performance-oriented archetype-based ECS for Mojo.

It is based on the ECS [Arche](https://github.com/mlange-42/arche), implemented in the Go programming language.

Larecs 1.0 is currently in beta, so public APIs may still change before the
stable 1.0.0 release. After that release, public APIs follow semantic
versioning unless they are explicitly marked experimental. Device execution is
currently such an experimental API. Threaded host execution is also experimental.
Kernel captures are experimental and live in `larecs.experimental`.

Example:

```mojo {doctest="readme" global=true}
# Import the package
from larecs import (
    World,
    Scheduler,
    System,
    WorldAccessor,
    KernelContext,
    Components,
)


# Define components
@fieldwise_init
struct Position(Copyable, Movable):
    var x: Float64
    var y: Float64


@fieldwise_init
struct IsStatic(Copyable, Movable):
    pass


@fieldwise_init
struct Velocity(Copyable, Movable):
    var x: Float64
    var y: Float64


# A kernel processes the components selected by its filter.
comptime move_filter = Components.read_write[Position].read[Velocity]()


def move(context: KernelContext[move_filter]):
    for entity in context:
        ref pos = entity.get[Position]()
        ref vel = entity.get[Velocity]()
        pos.x += vel.x
        pos.y += vel.y


# Systems are the principal place for application logic that mutates ECS state.
@fieldwise_init
struct Move(System):
    def update(mut self, mut context: WorldAccessor[...]) raises:
        context.run[move]()


# Run the ECS
def main() raises:
    # Create a world, list all components that will / may be used
    var world = World[ComponentTypes[Position, Velocity, IsStatic]]()

    for _ in range(100):
        # Add an entity. The returned value is the
        # entity's ID, which can be used to access the entity later
        var entity = world.storage.add_entity(Position(0, 0), IsStatic())

        # For example, we may want to change the entity's position
        world.storage.get[Position](entity).x = 2

        # Or we may want to replace the IsStatic component
        # of the entity by a Velocity component
        world.storage.replace[IsStatic]().by(Velocity(2, 2), entity=entity)

    # We can query entities with specific components, read-only
    for entity in world.storage.query[Components.read_write[Position, Velocity]()]():
        _ = entity.get[Position]()
        _ = entity.get[Velocity]()

    # Give the initialized world to a scheduler, then run application logic
    # through a system. The system delegates filtered component work to `move`.
    var scheduler = Scheduler(world^)
    scheduler.add_system(Move())
    scheduler.run(1)
```

```mojo {doctest="readme" hide=true}
main()
```

Exports:
 - sync.AtomicValue
 - sync.AtomicView
 - sync.CompareExchangeResult
 - sync.Synchronized
 - sync.SyncView
 - sync.TryAccess
 - archetype.ArchetypeRowAccessor
 - archetype.MutArchetypeRowAccessor
 - component.ComponentManager
 - component.ComponentType
 - device_storage.DeviceComponentStorage
 - device_storage.DeviceResourceStorage
 - entity.Entity
 - entity.EntityAccessor
 - error.ComponentError
 - error.EntityError
 - error.LarecsError
 - error.UnknownError
 - error.WorldError
 - filter.BitMaskFilter
 - filter.Filter
 - filter.Components
 - host_storage.HostStorage
 - host_storage.Replacer
 - lock.LockGuard
 - lock.LockManager
 - pool.BitPool
 - resource.ResourceSpec
 - resource.Resources
 - resource.ResourceStorage
 - resource.ResourceType
 - scheduler.Scheduler
 - system.System
 - system.WorldAccessor
 - system.EntityBatch
 - system.KernelContext
 - system.PredicateContext
 - types.ComponentId
 - row_layout.RowLayoutPolicy
 - row_layout.RowLayoutMode
 - spatial.grid_cell
 - spatial.morton_key_3d
 - execution.ExecutionBackend
 - execution.ThreadedExecutionConfig
 - resource_representation.PlainValue
 - world.World
 - experimental
"""
from .world import World
from .host_storage import HostStorage
from .error import (
    LarecsError,
    WorldError,
    ComponentError,
    EntityError,
    UnknownError,
)
from .component import ComponentType, ComponentTypeList, ComponentTypes
from .types import ComponentId
from .archetype import MutArchetypeRowAccessor, ArchetypeRowAccessor
from .resource import (
    Resources,
    ResourceSpec,
    ResourceStorage,
    ResourceType,
    ResourceTypeList,
    ResourceTypes,
)
from .entity import Entity, EntityAccessor
from .lock import LockGuard, LockManager
from .filter import Components, Filter, BitMaskFilter
from .system import (
    System,
    WorldAccessor,
    KernelContext,
    PredicateContext,
    EntityBatch,
)
from .entity import EntityRange
from .scheduler import Scheduler

from .row_layout import RowLayoutPolicy, RowLayoutMode
from .spatial import grid_cell, morton_key_3d

from .sync import (
    AtomicValue,
    AtomicView,
    CompareExchangeResult,
    Synchronized,
    SyncView,
    TryAccess,
)

from .resource_adapter import (
    DevicePassableResource,
    ResourceAccess,
    ResourceAdapter,
    ResourceDeviceCache,
    ReadBuffer,
    BufferResource,
)

from .execution import ExecutionBackend, ThreadedExecutionConfig
from .resource_representation import PlainValue
