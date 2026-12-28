"""The central entry point tying entities, components, and resources together.

Provides `World`, which owns a [HostStorage], a
[..device_storage.DeviceComponentStorage], and a [ResourceStorage].
"""

from std.sys import has_accelerator
from std.os import abort
from std.reflection import reflect_fn

from tracy import Zone

from max.gpu.host import DeviceContext, DevicePointer

from std.builtin.variadics import TypeList

from .component import (
    ComponentType,
    ComponentTypeList,
    ComponentTypes,
    constrain_device_safe_components,
)
from .debug_utils import debug_warn
from .host_storage import HostStorage
from .device_storage import DeviceComponentStorage
from .resource import (
    ResourceSpec,
    ResourceStorage,
    ResourceTypeList,
    ResourceTypes,
    _ResourceInvocation,
    _drain_failed_device,
    _validate_resource_spec,
)
from .resource_adapter import (
    _TransferFrame,
    _TransferStats,
)
from .filter import Components, Filter
from .row_layout import RowLayoutPolicy, RowLayoutMode, _maintain_row_layout
from .unsafe_box import UnsafeBox
from .error import LarecsError, WorldError
from .entity import Entity, EntityAccessor, EntityRange

from .execution import ExecutionBackend, ThreadedExecutionConfig
from .experimental.capture import (
    CaptureAccessor,
    CaptureBindingType,
    Captures,
    DeviceCaptureStorage,
    _bind_captures,
)
from .gpu_launch import BLOCK_SIZE, gpu_grid_dim
from .system import (
    EntityBatch,
    HostKernelContext,
    KernelContext,
    PredicateContext,
    ResourceAccessor,
    _bind_host_resources,
    _commit_device_columns,
    _host_kernel_context,
    _run_threaded,
    _stage_device_columns,
    _validate_backend,
    _validate_predicate_context,
)


struct World[
    Components: ComponentTypeList,
    Resources: ResourceTypeList = ResourceTypes[],
](Copyable, Sized):
    """
    World is the central type holding entity and component data, as well as resources.

    Use the world to run kernels, query entities, and mutate entity batches.
    The storage field exposes low-level component access and row iterators.

    The first parameter lists the component types of this world, as
    `ComponentTypes[...]`. The second lists the resource types it can store, as
    `ResourceTypes[...]`, and defaults to none.
    """

    comptime component_types = TypeList.Tabulate[
        Trait=ComponentType, Self.Components.count, Self.Components.Type[Idx=_]
    ]()
    """The component types of this world as a type list."""

    comptime HostStorage = HostStorage[*Self.component_types]
    """The host storage type used by the world."""
    var storage: Self.HostStorage
    """[HostStorage Component Storage] associated with the world."""

    comptime DeviceComponentStorage = DeviceComponentStorage[
        *Self.component_types
    ]
    """The device component storage type used by the world."""
    var _device_storage: Optional[Self.DeviceComponentStorage]
    """[..device_storage.DeviceComponentStorage Component Storage] associated with the world."""

    var _execution_active: Bool
    """Caller-confined flag protecting threaded invocation lifetimes."""

    var _execution_unusable: Bool
    """Completion health retained even if the public resource table is replaced."""

    var _last_device_upload: _TransferStats
    """Uploads queued by the latest device invocation, for tests and benchmarks."""

    var resources: ResourceStorage[Self.Resources]
    """[ResourceStorage Resource Storage] associated with the world."""

    var _row_layout_policy: Optional[UnsafeBox]
    """Owned optional row layout policy; ordinary operations do not consult it."""
    var _row_layout_maintenance: Optional[
        def(
            mut storage: Self.HostStorage, policy_box: UnsafeBox
        ) thin raises LarecsError
    ]
    """Typed maintenance adapter paired with the policy box."""

    def _check_execution(self) raises:
        """Rejects reentrant execution or unconfirmed prior device completion.

        Raises:
            Error: If threaded execution is active or a prior queue failure
                made this world unusable.
        """
        if self._execution_active:
            raise Error("World execution is already active")
        if self._execution_unusable:
            raise Error("World is unusable after unconfirmed device completion")

    def __init__(out self):
        """Creates an empty world.

        Constraints:
            The world's component types must be pair-wise different.
        """
        with Zone(function_name="World.__init__()"):
            self.storage = Self.HostStorage()
            self._execution_active = False
            self._execution_unusable = False
            self._last_device_upload = _TransferStats()
            self._row_layout_policy = None
            self._row_layout_maintenance = None

            comptime if not has_accelerator():
                # This build's compilation target has no accelerator
                # support at all -- not merely "no device plugged into
                # this particular machine", which is the runtime condition
                # the `else` branch below handles, but no ability to
                # target a device backend in the first place. `DeviceContext()`
                # would have nothing to succeed at here, so skip constructing
                # it rather than attempting then immediately catching a
                # doomed call: only `self.storage` (host storage) gets built,
                # `self._device_storage` stays empty, and
                # DEVICE requests raise before execution and compile out
                # the entire device path under this same `has_accelerator()`
                # check (see `system.mojo`), so no device method is reachable
                # from a world built this way.
                self._device_storage = None
            else:
                try:
                    self._device_storage = Self.DeviceComponentStorage(
                        DeviceContext(), 0
                    )
                except e:
                    # No working accelerator at *runtime* is still a
                    # routine, expected condition even on a build that
                    # supports GPU compilation (most hosts don't have one
                    # plugged in), so this constructor -- unlike
                    # explicit DEVICE execution, which does
                    # raise a clear error when it actually needs a device --
                    # must not fail outright here just because a device
                    # context could not be created. But it must not stay
                    # silent either: the only sign of this failure from
                    # here on is `self._device_storage` being empty, and
                    # the first thing a caller who *did* expect a device sees
                    # is an unrelated-looking error much later, at the
                    # first DEVICE run. Surface the real cause now,
                    # in debug builds, at the point it actually occurred.
                    self._device_storage = None
                    debug_warn(
                        t"World.__init__: device storage did not initialize"
                        t" ({String(e)}); backend=ExecutionBackend.DEVICE"
                        t" system runs will raise until a working accelerator"
                        t" is available."
                    )

            self.resources = ResourceStorage[Self.Resources]()

    def __init__(out self, *, copy: Self):
        """Copies an idle world.

        Args:
            copy: Idle source world; active copies abort unconditionally.
        """
        if copy._execution_active:
            abort("Cannot copy an executing world")
        self.storage = copy.storage.copy()
        self._device_storage = copy._device_storage.copy()
        self._execution_active = False
        self._execution_unusable = copy._execution_unusable
        self._last_device_upload = _TransferStats()
        self.resources = copy.resources.copy()
        self._row_layout_policy = copy._row_layout_policy.copy()
        self._row_layout_maintenance = copy._row_layout_maintenance.copy()

    def __init__(out self, *, deinit move: Self):
        """Transfers an idle world, including device state.

        Args:
            move: Idle source world; active moves abort unconditionally.
        """
        if move._execution_active:
            abort("Cannot move an executing world")
        self.storage = move.storage^
        self._device_storage = move._device_storage^
        self._execution_active = False
        self._execution_unusable = move._execution_unusable
        self._last_device_upload = move._last_device_upload^
        self.resources = move.resources^
        self._row_layout_policy = move._row_layout_policy^
        self._row_layout_maintenance = move._row_layout_maintenance^

    def __deinit__(deinit self):
        """Rejects destruction or replacement while worker pointers are live."""
        if self._execution_active:
            abort("Cannot destroy an executing world")
        # Mojo destroys unused fields eagerly, even inside __deinit__. Keep
        # every owner alive until the active-invocation check has completed.
        _ = self.storage^
        _ = self._device_storage^
        _ = self.resources^
        _ = self._row_layout_policy^
        _ = self._row_layout_maintenance^

    def reuse_device_copies(mut self, enabled: Bool):
        """Lets device runs skip uploading unchanged data (experimental).

        Off by default. Larecs tracks revisions that conservatively advance
        on each Larecs access that may mutate data:

        - Resources: ``add``, ``set``, ``get`` through mutable storage, host
          runs declaring ``write`` or ``read_write``, and device runs
          writing the resource.
        - Component columns, per type and store: ``storage.get``, ``set``,
          kernel runs writing the type, and every structural
          change, row layout reordering, or partition move of the store.

        With reuse enabled, a device run skips uploading a resource or a
        column segment whose device copy matches its current revision.
        Use ``world.resources.read[T]()`` and ``world.storage.read[T](entity)``
        for reads between device runs, since mutable ``get`` counts as a
        mutation.

        Mutations through references obtained before a later Larecs call, or
        through raw pointers, are not detected. Re-obtain references after a
        run, or call ``world.resources.invalidate_device[T]()`` or
        ``invalidate_device_copies()`` after such a mutation; otherwise the
        next device run reads stale values.

        Disabling discards every device copy record. World copies keep the
        setting but start without records.

        Args:
            enabled: Whether device runs may reuse unchanged device copies.
        """
        self.resources._table._set_reuse_device(enabled)
        if self._device_storage:
            self._device_storage.unsafe_value()._set_reuse(enabled)

    def invalidate_device_copies(mut self):
        """Marks every device copy stale, so the next device run uploads it.

        Call this after mutating world data through escaped references or raw
        pointers in a world that reuses device copies.
        """
        self.resources._table._invalidate_device_copies()
        if self._device_storage:
            self._device_storage.unsafe_value()._invalidate_records()

    def __len__(self, out size: Int):
        """
        Returns the number of entities in the world.

        Note that this requires iterating over all archetypes and
        may be an expensive operation.

        Returns:
            The number of entities in the world.
        """
        with Zone(function_name="World.__len__(out size: Int)"):
            size = 0
            for archetype in self.storage._archetypes:
                size += len(archetype)

    @staticmethod
    def filter[filter: Filter]() -> filter.BitMaskFilterType:
        """
        Returns a bitmask filter for querying entities matching the given filter criteria.

        Note:
            The only use case for this is to create a [Filter] at comptime, materialize it to make runtime mutations
            and then use it for some ECS operation.

        Parameters:
            filter: The comptime filter specifying which components to match against.

        Returns:
            A bitmask filter representing the query result.
        """
        with Zone(
            function_name=(
                "World.filter[filter: Filter]() -> filter.BitMaskFilterType"
            )
        ):
            comptime bitmask = filter.get_bitmask_filter[
                *Self.component_types
            ]()
            return bitmask

    def register_row_layout[
        C: RowLayoutPolicy, //, filter: Filter
    ](mut self, var policy: C,) raises LarecsError:
        """Registers the world's single row layout policy without reordering rows.

        The policy's compile-time `mode` selects how rows are arranged:
        `RowLayoutMode.ORDERING` orders them by key within the archetype's
        existing store and `RowLayoutMode.GROUPING` keeps one growable store
        per cluster. Configuration lives in the owned policy value and is
        copied when the world is copied. Multiple registrations are rejected,
        including disjoint filters, until overlap semantics are defined.

        Parameters:
            C: Policy type with an accessor matching the filter.
            filter: Explicit read-only eligibility and access declaration.

        Args:
            policy: Policy and configuration transferred into the world.

        Raises:
            LarecsError: If storage is locked or a policy is already registered.

        Constraints:
            The policy filter must declare no writable components; all included
            and excluded components must belong to this world. The policy
            Accessor must equal EntityAccessor specialized for this filter.
        """
        comptime assert (
            len(filter._written) == 0
        ), "Row layout policy filters must be read-only; use Filter.read"
        comptime assert Self.HostStorage.component_manager.contains_components[
            *filter._include.ComponentTypes
        ](), "Row layout policy includes an unknown world component"
        comptime assert Self.HostStorage.component_manager.contains_components[
            *filter._exclude.ComponentTypes
        ](), "Row layout policy excludes an unknown world component"
        comptime assert (
            C.Accessor == EntityAccessor[filter]
        ), "Policy Accessor must match its registration filter"
        self.storage._assert_unlocked()
        if self._row_layout_policy:
            raise Error("A row layout policy is already registered")
        self.storage._row_layout_grouping = C.mode == RowLayoutMode.GROUPING
        self.storage._row_layout_enabled = True
        comptime for i in range(len(Self.component_types)):
            comptime T = Self.component_types[i]
            comptime if filter.includes[T]():
                self.storage._row_layout_inputs.set[True](i)
        self.storage.invalidate_row_layout()
        self._row_layout_policy = UnsafeBox(policy^)
        self._row_layout_maintenance = _maintain_row_layout[
            filter, C, *Self.component_types
        ]

    def invalidate_row_layout(mut self):
        """Requests a full key recomputation at the next explicit maintenance boundary.

        Use after external policy configuration changes or untracked raw writes.
        No key computation or physical movement happens in this call.
        """
        self.storage.invalidate_row_layout()

    def maintain_row_layout(mut self) raises LarecsError:
        """Explicitly computes keys and groups eligible host rows.

        Dirty identities get their key computed once from their final values. Registration
        and structural changes request a full rebuild; clean calls do no work.
        No registered policy is an unlocked no-op. Queries and selections must
        be released first. Policy errors leave all archetypes unchanged;
        movement uses typed permutations or partition transfers/compaction
        according to the registered mode (decisions 0009 and 0013).
        Component references must not survive maintenance.

        Raises:
            LarecsError: If storage is locked or key computation fails.
        """
        self.storage._assert_unlocked()
        if self._row_layout_policy:
            self._row_layout_maintenance.value()(
                self.storage, self._row_layout_policy.value()
            )

    @always_inline
    def query[
        filter: Filter
    ](
        mut self,
        out iterator: Self.HostStorage.Iterator[
            ImmOrigin(origin_of(self.storage._archetypes)),
            origin_of(self.storage._locks),
            row_filter=filter,
        ],
    ) raises LarecsError:
        """Queries matching entities with read-only component access.

        Queries can coexist. Each copy preserves its traversal position and
        acquires an independent structural lock.

        Parameters:
            filter: Component filter selecting the entities to query.

        Raises:
            LarecsError: If no structural lock is available.

        Returns:
            A query that retains its structural lock until destruction.
        """
        iterator = self.storage.query[filter]()

    @doc_hidden
    def _empty_batch[
        world_origin: MutOrigin, //
    ](
        ref[world_origin] self,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Acquires one structural lock for an empty batch.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.

        Raises:
            LarecsError: If no structural lock is available.

        Returns:
            An empty batch borrowing this world.
        """
        batch = EntityBatch[
            world_origin, Self.Components, Self.Resources
        ].__init__[True](Pointer(to=self))

    def _select[
        world_origin: MutOrigin, //, filter: Filter
    ](
        ref[world_origin] self,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Locks and snapshots bounded ranges matching ``filter``.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            filter: Compile-time filter selecting whole source archetypes.

        Raises:
            LarecsError: If the world is already locked or no lock is available.

        Returns:
            A locked batch of the currently matching rows.
        """
        self.storage._assert_unlocked()
        batch = self._empty_batch()
        var bitmask_filter = self.storage.filter[filter]()
        for archetype_index in range(len(batch._world[].storage._archetypes)):
            ref archetype = batch._world[].storage._archetypes.unsafe_get(
                archetype_index
            )
            if archetype and bitmask_filter.matches(archetype.get_mask()):
                batch._ranges.append(
                    EntityRange(archetype_index, 0, len(archetype))
                )

    def select_cluster[
        world_origin: MutOrigin, //, filter: Filter = Filter()
    ](
        ref[world_origin] self,
        key: UInt64,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Lock exactly the maintained cluster rows matching a component filter.

        Maintenance must be clean when membership is captured. Later writes
        do not change this batch's membership; release it before maintenance.
        Multiple logical archetypes and dense-cluster blocks may contribute.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            filter: Component filter intersected with the cluster membership.

        Args:
            key: Exact registered row layout key.

        Raises:
            LarecsError: If partition storage is disabled, maintenance is pending,
                storage is locked, or no structural lock is available.

        Returns:
            A locked batch, empty when the maintained cluster has no matches.
        """
        self.storage._assert_unlocked()
        if not self.storage._row_layout_grouping:
            raise Error(
                "Cluster selection requires a GROUPING row layout policy"
            )
        if (
            self.storage._row_layout_full
            or len(self.storage._row_layout_dirty) > 0
        ):
            raise Error(
                "Cluster selection requires clean row layout maintenance"
            )
        batch = self._empty_batch()
        var bitmask_filter = self.storage.filter[filter]()
        for index in range(len(batch._world[].storage._archetypes)):
            ref block = batch._world[].storage._archetypes[index]
            if block._partition_key and len(block) > 0:
                if (
                    block._partition_key.value() == key
                    and bitmask_filter.matches(block.get_mask())
                ):
                    batch._ranges.append(EntityRange(index, 0, len(block)))

    def add_entity[
        *Ts: ComponentType
    ](mut self, var *components: *Ts) raises LarecsError -> Entity:
        """Creates one entity with the supplied components.

        Parameters:
            Ts: Distinct component types declared by the world.

        Args:
            components: Initial component values moved into the new entity.

        Raises:
            LarecsError: If the world is structurally locked.

        Returns:
            The handle for the newly created entity.
        """
        return self.storage.add_entity(*components^)

    def add_entities[
        world_origin: MutOrigin, //, *Ts: ComponentType
    ](
        ref[world_origin] self,
        *components: *Ts,
        count: Int,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Creates a batch and returns exactly its rows as a locked batch.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            Ts: Component types assigned to every new entity.

        Args:
            components: Initial component values copied into every new row.
            count: Number of entities to create.

        Raises:
            LarecsError: If ``count`` is negative, the world is locked, or no
                structural lock is available.

        Returns:
            A locked batch containing only the newly created rows.

        Constraints:
            Initial component types must be distinct.
        """
        Self.HostStorage.component_manager.assert_unique_components[*Ts]()
        if count < 0:
            raise LarecsError(WorldError.negative_count)
        self.storage._assert_unlocked()
        batch = self._empty_batch()
        if count == 0:
            return

        comptime component_count = len(Ts)
        var archetype_index: Int
        comptime if component_count:
            archetype_index = batch._world[].storage._get_archetype_index(
                batch._world[].storage.component_manager.get_id_arr[*Ts]()
            )
        else:
            archetype_index = 0
        var first_row = batch._world[].storage._create_entities(
            archetype_index, count
        )
        ref archetype = batch._world[].storage._archetypes.unsafe_get(
            archetype_index
        )
        comptime for i in range(component_count):
            comptime T = Ts[i]
            archetype.init_component_range[T](first_row, count, components[i])
        batch._ranges.append(EntityRange(archetype_index, first_row, count))

    def remove_entity(mut self, entity: Entity) raises LarecsError:
        """Deletes one entity and makes its ID eligible for recycling.

        Args:
            entity: Handle for the live entity to delete.

        Raises:
            LarecsError: If the world is structurally locked or the handle
                does not identify a live entity.
        """
        self.storage.remove_entity(entity)

    def remove_entities[filter: Filter](mut self) raises LarecsError:
        """Deletes every entity matching a component filter.

        Parameters:
            filter: Component filter selecting the entities to delete.

        Raises:
            LarecsError: If the world is structurally locked.
        """
        self.storage.remove_entities[filter]()

    def remove_entities[
        filter: Filter,
        Predicate: def(EntityAccessor[filter]) thin -> Bool,
    ](mut self) raises LarecsError:
        """Deletes every entity that matches a filter and satisfies a predicate.

        The predicate receives a read-only accessor for one entity, limited to
        the components ``filter`` includes. It is a non-capturing, non-raising
        function, and every result is determined before the first entity is
        deleted. Deleted IDs become eligible for recycling and surviving
        entities keep valid handles.

        Parameters:
            filter: Component filter selecting the candidate entities.
            Predicate: Returns `True` for each entity to delete.

        Raises:
            LarecsError: If the world is structurally locked.

        For example, `world.remove_entities[living, is_dead]()` deletes
        entities matched by `living` for which `is_dead` returns `True`.
        """
        self.storage.remove_entities[filter, Predicate]()

    def remove_entities[
        required_resources: ResourceSpec,
        captures: Captures,
        //,
        filter: Filter,
        Predicate: def(
            EntityAccessor[filter],
            PredicateContext[required_resources, captures],
        ) thin -> Bool,
        *Bindings: CaptureBindingType,
    ](mut self, *bindings: *Bindings) raises:
        """Deletes matching entities using a predicate that reads shared values.

        Behaves like the predicate overload without a context. The predicate
        additionally reads the resources and captures that its
        `PredicateContext` declares. Compute a value that all entities compare
        against once, before the call, and share it this way. Because it binds
        resources like `World.run`, it also rejects a world that is executing
        or unusable after an unconfirmed device completion.

        Parameters:
            required_resources: Read-only resources the predicate declares.
            captures: Read-only captures the predicate declares.
            filter: Component filter selecting the candidate entities.
            Predicate: Returns `True` for each entity to delete.
            Bindings: The inferred types of the supplied capture bindings.

        Args:
            bindings: One `larecs.experimental.read_capture` per declared
                capture.

        Raises:
            Error: If the world is structurally locked or unusable, or a
                declared resource is missing. No entity is deleted.

        Constraints:
            Resources and captures must be declared read-only, and the bindings
            must match the declared captures.

        Examples:
            ```mojo {doctest="remove_entities_with_context" global=true hide=true}
            from std.testing import assert_equal
            from larecs import (
                ComponentTypes,
                ResourceTypes,
                World,
                Components,
                EntityAccessor,
                PredicateContext,
                Resources,
            )

            @fieldwise_init
            struct Nutrition(Copyable, Movable):
                var value: Float64

            @fieldwise_init
            struct Threshold(Copyable, Movable):
                var value: Float64

            comptime trees = Components.read[Nutrition]()
            ```

            ```mojo {doctest="remove_entities_with_context" global=true}
            comptime season = Resources.read[Threshold]()

            def starved(
                tree: EntityAccessor[trees], context: PredicateContext[season]
            ) -> Bool:
                var threshold = context.resources.get[Threshold]().value
                return tree.get[Nutrition]().value < threshold
            ```

            ```mojo {doctest="remove_entities_with_context" global=true hide=true}
            def main() raises:
                var world = World[ComponentTypes[Nutrition], ResourceTypes[Threshold]]()
                _ = world.add_entity(Nutrition(0.2))
                _ = world.add_entity(Nutrition(0.9))
                world.resources.add(Threshold(0.4))
            ```

            ```mojo {doctest="remove_entities_with_context" global=true}
                world.remove_entities[trees, starved]()
            ```

            ```mojo {doctest="remove_entities_with_context" global=true hide=true}
                assert_equal(len(world), 1)
            ```
        """
        _validate_predicate_context[required_resources, captures]()
        self._check_execution()
        var host_captures = _bind_captures[captures](*bindings)
        var resource_binding = _bind_host_resources[required_resources](
            self.resources._table
        )
        var context = PredicateContext[required_resources, captures](
            host_captures^,
            ResourceAccessor[required_resources](
                resource_binding.pointers.copy()
            ),
        )
        self.storage._remove_entities_where[filter, Predicate](context)
        resource_binding.finalize()
        resource_binding.release()

    def add[
        world_origin: MutOrigin, //, *Ts: ComponentType, filter: Filter
    ](
        ref[world_origin] self,
        *components: *Ts,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Adds components to all rows matching ``filter``.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            Ts: Component types to add.
            filter: Compile-time operation filter.

        Args:
            components: Values copied into every modified row.

        Raises:
            LarecsError: If the world is locked or the request is invalid.

        Returns:
            A locked batch containing exactly the modified rows.

        Constraints:
            Added component types must be distinct.
        """
        batch = self._select[filter]()
        batch.add(*components)

    def remove[
        world_origin: MutOrigin, //, *Ts: ComponentType, filter: Filter
    ](
        ref[world_origin] self,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Removes components from all rows matching ``filter``.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            Ts: Component types to remove.
            filter: Compile-time operation filter.

        Raises:
            LarecsError: If the world is locked or the request is invalid.

        Returns:
            A locked batch containing exactly the modified rows.

        Constraints:
            Removed component types must be distinct.
        """
        batch = self._select[filter]()
        batch.remove[*Ts]()

    def replace[
        world_origin: MutOrigin,
        //,
        remove: ComponentTypes,
        matching: Filter,
        *AddTs: ComponentType,
    ](
        ref[world_origin] self,
        *components: *AddTs,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Replaces components on all rows matching the ``matching`` filter.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            remove: Component types to remove.
            matching: Compile-time operation filter.
            AddTs: Inferred replacement component types.

        Args:
            components: Values copied into every modified row.

        Raises:
            LarecsError: If the world is locked or the request is invalid.

        Returns:
            A locked batch containing exactly the modified rows.

        Constraints:
            Component types within each removed or added list must be distinct.
        """
        batch = self._select[matching]()
        batch.replace[remove](*components)

    def set_or_add[
        *Ts: ComponentType
    ](mut self, entity: Entity, var *components: *Ts) raises LarecsError:
        """Writes component values to an entity, adding the missing components.

        Present components are overwritten, so the call is valid whatever
        the entity's composition. Adding a component moves the entity, which
        invalidates references to its components.

        Parameters:
            Ts: Distinct component types declared by the world.

        Args:
            entity: Handle for the live entity to modify.
            components: Component values moved into the entity.

        Raises:
            LarecsError: If the world is structurally locked or the handle
                does not identify a live entity.

        Constraints:
            Component types must be distinct.
        """
        self.storage._set_or_add(entity, *components^)

    def set_or_add[
        world_origin: MutOrigin, //, filter: Filter, *Ts: ComponentType
    ](
        ref[world_origin] self,
        *components: *Ts,
        out batch: EntityBatch[world_origin, Self.Components, Self.Resources],
    ) raises LarecsError:
        """Writes components to all rows matching ``filter``, adding missing ones.

        Each matching entity gets the given values: present components are
        overwritten and missing ones are added. Entities from different
        archetypes can end up in the same archetype. Without component
        values, no entity or row layout state changes.

        Parameters:
            world_origin: Origin of the world borrowed by the batch.
            filter: Compile-time operation filter.
            Ts: Distinct component types declared by the world.

        Args:
            components: Values copied into every matching row.

        Raises:
            LarecsError: If the world is structurally locked.

        Returns:
            A locked batch containing exactly the matching entities, or an
            empty one when no components are given.

        Constraints:
            Component types must be distinct.
        """
        self.storage._assert_unlocked()
        batch = self._empty_batch()
        var ranges = batch._world[].storage._batch_set_or_add(
            batch._world[].storage.filter[filter](),
            Int(Pointer(to=batch._world[].storage._locks)),
            batch._active_lock(),
            *components,
        )
        batch._ranges = ranges^

    def run[
        filter: Filter,
        required_resources: ResourceSpec = ResourceSpec[](),
        captures: Captures = Captures[](),
        //,
        KernelFunc: def(
            KernelContext[filter, required_resources, captures]
        ) thin -> None,
        *Bindings: CaptureBindingType,
        backend: ExecutionBackend = ExecutionBackend.HOST,
    ](
        mut self,
        *bindings: *Bindings,
        execution_config: ThreadedExecutionConfig = ThreadedExecutionConfig(),
    ) raises:
        """Runs a kernel over component rows matching ``filter``.

        On the GPU, zero matching rows are a no-op: no columns or resource
        buffers are prepared, no transfers are queued, and no kernel is
        launched. The world's device storage and all required resources are
        still validated, in that order. Selecting DEVICE without accelerator
        support raises an error, including for empty matches.

        Parameters:
            filter: Compile-time component inclusion and exclusion constraints.
            required_resources: Compile-time resources the kernel may access.
            captures: Named read-only and mutable host-local captures.
            KernelFunc: The kernel specialized for ``filter`` and
                ``required_resources``.
            Bindings: The inferred types of the supplied capture bindings.
            backend: HOST (default), HOST_THREADED, or DEVICE; no device fallback.

        Args:
            bindings: Bindings for each name in ``captures``, in any order.
            execution_config: Settings for this threaded invocation.

        Raises:
            Error: If the world is unusable or already executing; bindings or
                required resources are invalid; structural lock slots are
                exhausted; threaded row totals, job counts, or context sizes
                overflow; context preparation fails; or the device execution
                path fails to allocate or synchronize.

        Constraints:
            Threaded kernels cannot bind captures. Accessed device components
            must support raw byte transfer.
        """
        with Zone(
            function_name=String(
                t"World.run[filter: Filter, required_resources:"
                t" ResourceSpec, //, KernelFunc:"
                t" {reflect_fn[KernelFunc].display_name()} , *, backend:"
                t" ExecutionBackend]()"
            )
        ):
            _run_thin[
                KernelFunc,
                backend=backend,
                selected=False,
                WorldComponents=Self.Components,
                WorldResources=Self.Resources,
            ](
                self,
                *bindings,
                ranges=List[EntityRange](capacity=0),
                execution_config=execution_config,
            )

    def run[
        filter: Filter,
        required_resources: ResourceSpec = ResourceSpec[](),
        captures: Captures = Captures[](),
        //,
        KernelFunc: def(
            KernelContext[filter, required_resources, captures]
        ) -> None,
        *Bindings: CaptureBindingType,
        backend: ExecutionBackend = ExecutionBackend.HOST,
    ](mut self, kernel_func: KernelFunc, *bindings: *Bindings) raises:
        """Runs a kernel closure over component rows matching ``filter``.

        Parameters:
            filter: Compile-time component inclusion and exclusion constraints.
            required_resources: Compile-time resources the kernel may access.
            captures: Named read-only and mutable host-local captures.
            KernelFunc: The kernel specialized for ``filter`` and
                ``required_resources``.
            Bindings: The inferred types of the supplied capture bindings.
            backend: Must be HOST; value-taking device callables are unsupported.

        Args:
            kernel_func: The kernel closure to run once per matching
                archetype. Its context iterates over that archetype's matching
                rows.
            bindings: Bindings for each name in ``captures``, in any order.

        Note:
            Captures may borrow host-local values with ``imm`` or ``mut``.
            Resource access uses the same API as the non-capturing overload.
            This overload executes synchronously on the host only.

        Raises:
            Error: If the world is unusable or already executing, bindings
                or resources are invalid, or resource finalization fails.

        Constraints:
            Value-taking closures require the HOST backend.
        """
        _run_closure[
            backend=backend,
            selected=False,
            WorldComponents=Self.Components,
            WorldResources=Self.Resources,
        ](
            self,
            *bindings,
            ranges=List[EntityRange](capacity=0),
            kernel_func=kernel_func,
        )


def _run_thin[
    filter: Filter,
    required_resources: ResourceSpec,
    captures: Captures,
    //,
    KernelFunc: def(
        KernelContext[filter, required_resources, captures]
    ) thin -> None,
    *Bindings: CaptureBindingType,
    WorldComponents: ComponentTypeList,
    WorldResources: ResourceTypeList,
    backend: ExecutionBackend,
    selected: Bool,
](
    mut world: World[WorldComponents, WorldResources],
    *bindings: *Bindings,
    ranges: List[EntityRange],
    execution_config: ThreadedExecutionConfig,
) raises:
    """Dispatches a thin kernel over the requested rows.

    Parameters:
        filter: Component access declarations and matching constraints.
        required_resources: Resources available to the kernel.
        captures: Named captures available to the kernel.
        KernelFunc: Thin kernel to invoke.
        Bindings: Types of the supplied capture bindings.
        WorldComponents: Component types declared by the world.
        WorldResources: Resource types declared by the world.
        backend: Execution target.
        selected: Whether to restrict execution to the supplied ranges.

    Args:
        world: World whose rows and resources the kernel uses.
        bindings: Bindings matched to ``captures`` by name.
        ranges: Exact batch ranges. Whole-world execution ignores this argument.
        execution_config: Settings for threaded execution.

    Raises:
        Error: If the backend, world, ranges, or bindings are invalid,
            or preparation, execution, or finalization fails.

    Constraints:
        Threaded kernels cannot bind captures. Device components must
        support raw byte transfer.
    """
    _validate_backend[backend]()
    comptime if backend == ExecutionBackend.HOST_THREADED:
        comptime assert (
            len(Bindings) == 0
        ), "Threaded execution does not support captures"
        _run_threaded[
            filter, required_resources, captures, KernelFunc, selected
        ](world, ranges, execution_config)
    else:
        world._check_execution()
        _validate_resource_spec[
            required_resources, backend == ExecutionBackend.DEVICE
        ]()
        var host_captures = _bind_captures[captures](*bindings)
        comptime if backend == ExecutionBackend.HOST:

            @always_inline
            def invoke(
                context: KernelContext[filter, required_resources, captures]
            ):
                """Wraps the thin kernel in the closure type the host loop takes.

                Args:
                    context: Host context for one matching range.
                """
                KernelFunc(context)

            _run_host[selected=selected](world, ranges, host_captures, invoke)
        elif has_accelerator():
            _run_device[KernelFunc, selected=selected](
                world, ranges, host_captures
            )


def _run_closure[
    filter: Filter,
    required_resources: ResourceSpec,
    captures: Captures,
    //,
    KernelFunc: def(
        KernelContext[filter, required_resources, captures]
    ) -> None,
    *Bindings: CaptureBindingType,
    WorldComponents: ComponentTypeList,
    WorldResources: ResourceTypeList,
    backend: ExecutionBackend,
    selected: Bool,
](
    mut world: World[WorldComponents, WorldResources],
    *bindings: *Bindings,
    ranges: List[EntityRange],
    kernel_func: KernelFunc,
) raises:
    """Binds a value-taking closure for synchronous host dispatch.

    Parameters:
        filter: Component access declarations and matching constraints.
        required_resources: Resources available to the kernel.
        captures: Named captures available to the closure.
        KernelFunc: The caller's typed closure.
        Bindings: Types of the supplied capture bindings.
        WorldComponents: Component types declared by the world.
        WorldResources: Resource types declared by the world.
        backend: Requested execution target.
        selected: Whether to restrict execution to the supplied ranges.

    Args:
        world: World whose rows and resources the kernel uses.
        bindings: Bindings matched to ``captures`` by name.
        ranges: Exact batch ranges. Whole-world execution ignores this argument.
        kernel_func: Closure invoked once per matching nonempty range.

    Raises:
        Error: If the world cannot execute or binding and finalization fail.

    Constraints:
        Value-taking closures require the HOST backend.
    """
    with Zone(function_name="World.run(host closure)"):
        comptime assert (
            backend == ExecutionBackend.HOST
        ), "Value-taking kernel callables require ExecutionBackend.HOST"
        _validate_backend[backend]()
        world._check_execution()
        _validate_resource_spec[required_resources, False]()
        var host_captures = _bind_captures[captures](*bindings)
        _run_host[selected=selected](world, ranges, host_captures, kernel_func)


def _run_host[
    filter: Filter,
    required_resources: ResourceSpec,
    captures: Captures,
    //,
    KernelFunc: def(
        KernelContext[filter, required_resources, captures]
    ) -> None,
    selected: Bool,
    WorldComponents: ComponentTypeList,
    WorldResources: ResourceTypeList,
](
    mut world: World[WorldComponents, WorldResources],
    ranges: List[EntityRange],
    host_captures: CaptureAccessor[captures],
    kernel_func: KernelFunc,
) raises:
    """Runs a synchronous host kernel once per matching nonempty range.

    Parameters:
        filter: Component access declarations and matching constraints.
        required_resources: Resources available to the kernel.
        captures: Named captures available to the kernel.
        KernelFunc: Closure type of the kernel.
        selected: Whether to restrict execution to the supplied ranges.
        WorldComponents: Component types declared by the world.
        WorldResources: Resource types declared by the world.

    Args:
        world: World whose rows and resources the kernel uses.
        ranges: Exact batch ranges. Whole-world execution discovers its own.
        host_captures: Host binding for each declared capture.
        kernel_func: Kernel called while each context is live.

    Raises:
        Error: If required resources cannot be bound or finalized.
    """
    var resource_binding = _bind_host_resources[required_resources](
        world.resources._table
    )
    var resource_accessor = ResourceAccessor[required_resources](
        resource_binding.pointers.copy()
    )
    comptime bitmask_filter = filter.get_bitmask_filter[
        *World[WorldComponents, WorldResources].component_types
    ]()
    # Fix the invocation boundary and reacquire stores by index across calls.
    var range_count = len(ranges) if selected else len(
        world.storage._archetypes
    )
    for index in range(range_count):
        var rows: EntityRange
        comptime if selected:
            rows = ranges[index]
        else:
            rows = EntityRange(index, 0, len(world.storage._archetypes[index]))
        if rows.row_count == 0 or not bitmask_filter.matches(
            world.storage._archetypes[rows.archetype_index].get_mask()
        ):
            continue
        world.storage._mark_row_layout_range[filter](
            rows.archetype_index, rows.first_row, rows.row_count
        )
        ref archetype = world.storage._archetypes.unsafe_get(
            rows.archetype_index
        )
        var context = _host_kernel_context[
            filter, required_resources, captures
        ](
            archetype,
            rows.first_row,
            rows.row_count,
            resource_accessor,
            host_captures,
        )
        kernel_func(context)
    resource_binding.finalize()
    resource_binding.release()


def _run_device[
    filter: Filter,
    required_resources: ResourceSpec,
    captures: Captures,
    //,
    KernelFunc: def(
        KernelContext[filter, required_resources, captures]
    ) thin -> None,
    WorldComponents: ComponentTypeList,
    WorldResources: ResourceTypeList,
    selected: Bool,
](
    mut world: World[WorldComponents, WorldResources],
    ranges: List[EntityRange],
    host_captures: CaptureAccessor[captures],
) raises:
    """Packs matching rows, runs a device kernel, and publishes its outputs.

    Parameters:
        filter: Component access declarations and matching constraints.
        required_resources: Resources available to the kernel.
        captures: Named captures available to the kernel.
        KernelFunc: Thin kernel to launch.
        WorldComponents: Component types declared by the world.
        WorldResources: Resource types declared by the world.
        selected: Whether to restrict execution to the supplied ranges.

    Args:
        world: World whose rows and resources the kernel uses.
        ranges: Exact batch ranges. Whole-world execution discovers its own.
        host_captures: Host binding for each declared capture.

    Raises:
        Error: If device storage is unavailable or resource preparation,
            transfer, synchronization, or finalization fails.

    Constraints:
        Accessed components must be trivially copyable and deletable.
    """
    comptime assert constrain_device_safe_components[
        *filter._include.ComponentTypes
    ](), (
        "Device execution requires every accessed component type to be"
        " trivially copyable and trivially deletable for raw byte transfer."
    )
    if not world._device_storage:
        raise Error(
            "ExecutionBackend.DEVICE requires a working device context."
        )

    var matched_ranges = List[EntityRange](capacity=0)
    var length = 0
    comptime if selected:
        comptime bitmask_filter = filter.get_bitmask_filter[
            *World[WorldComponents, WorldResources].component_types
        ]()
        for rows in ranges:
            ref archetype = world.storage._archetypes.unsafe_get(
                rows.archetype_index
            )
            if rows.row_count > 0 and bitmask_filter.matches(
                archetype.get_mask()
            ):
                matched_ranges.append(rows)
                length += rows.row_count
    else:
        comptime include_mask = filter.get_include_mask[
            *World[WorldComponents, WorldResources].component_types
        ]()
        comptime exclude_mask = filter.get_exclude_mask[
            *World[WorldComponents, WorldResources].component_types
        ]()
        var matching_archetypes = world.storage._get_archetype_iterator(
            include_mask, exclude_mask
        )
        for index in matching_archetypes._archetype_indices[]:
            var count = len(world.storage._archetypes.unsafe_get(index))
            if count > 0:
                matched_ranges.append(EntityRange(index, 0, count))
                length += count

    # No component columns exist for an unmatched filter. Validate
    # resources without allocating or launching any device work.
    var resource_binding = _ResourceInvocation[
        required_resources, origin_of(world.resources._table)
    ](world.resources._table)
    resource_binding.validate_device(world._device_storage[]._device_context)
    if length == 0:
        resource_binding.complete_without_launch()
        resource_binding.release()
        world._last_device_upload = _TransferStats()
        return

    # Reuse the world's device storage across calls instead of
    # discarding it: `DeviceComponentStorage.copy_from_host`
    # already grows each column lazily as needed, so replacing
    # the whole storage here on every call threw away every
    # column already resident on the device (forcing a full
    # reallocation and re-upload every time) for no benefit.
    # This also makes `device_storage` a genuine reference for
    # the rest of this branch, rather than one that is
    # immediately invalidated by the reassignment that used to
    # follow it.
    ref device_storage = world._device_storage[]

    var frame = _TransferFrame(device_storage._device_context)
    var device_captures = DeviceCaptureStorage[captures]()
    try:
        device_captures.prepare(
            device_storage._device_context, host_captures, frame
        )
        var capture_pointers = HostKernelContext[
            filter, required_resources, captures
        ].CaptureBuffers(uninitialized=True)
        comptime for i in range(len(captures)):
            capture_pointers[i] = rebind[
                DevicePointer[mut=True, DType.uint8, MutUntrackedOrigin]
            ](device_captures._buffers[i].unsafe_value().device_ptr())
        var resource_pointers = resource_binding.bind_device(
            device_storage._device_context, frame
        )
        var column_records = _stage_device_columns[filter](
            world, matched_ranges, length, frame
        )
        # Staging takes `world` mutably, which invalidates `device_storage`;
        # borrow the storage again for the launch and readback below.
        ref staged_storage = world._device_storage[]
        var kernel_columns = HostKernelContext[
            filter, required_resources, captures
        ].Columns(uninitialized=True)
        comptime for i in range(len(filter)):
            comptime T = filter._include.ComponentTypes[i]
            kernel_columns[i] = staged_storage.get_device_ptr[T]()
        var grid_dim = gpu_grid_dim(length, staged_storage._max_grid_dim)
        var kernel_context = HostKernelContext[
            filter, required_resources, captures
        ](
            kernel_columns^,
            resource_pointers^,
            capture_pointers=capture_pointers^,
            length=Int32(length),
            thread_count=Int32(grid_dim * BLOCK_SIZE),
        )
        staged_storage._device_context.enqueue_function[KernelFunc](
            kernel_context, grid_dim=grid_dim, block_dim=BLOCK_SIZE
        )

        comptime if len(filter._written):
            if (
                world.storage._row_layout_enabled
                and not world.storage._row_layout_full
            ):
                for rows in matched_ranges:
                    world.storage._mark_row_layout_range[filter](
                        rows.archetype_index, rows.first_row, rows.row_count
                    )
        comptime for i in range(len(filter)):
            comptime T = filter._include.ComponentTypes[i]
            comptime if filter.writes[T]:
                var offset = 0
                for rows in matched_ranges:
                    ref archetype = world.storage._archetypes.unsafe_get(
                        rows.archetype_index
                    )
                    staged_storage.stage_to_host[T](
                        frame,
                        archetype._storage.get_component_ptr[T]().unsafe_offset(
                            rows.first_row
                        ),
                        offset=offset,
                        length=rows.row_count,
                    )
                    offset += rows.row_count
        resource_binding.download(frame)
        device_captures.copy_back(host_captures, frame)
        staged_storage.synchronize()
        frame.publish()
        resource_binding.commit_device()
        _commit_device_columns[filter](world, column_records^)
        # Outputs are published; adapter failures keep them.
        resource_binding.finalize()
    except error:
        _drain_failed_device(
            world.resources._table,
            world._device_storage[]._device_context,
            error^,
            world._execution_unusable,
        )
    finally:
        resource_binding.release()
        world._last_device_upload = frame.uploaded.copy()
