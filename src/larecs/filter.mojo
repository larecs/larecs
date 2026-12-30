"""Compile-time component inclusion/exclusion specs for queries.

Use `Components` to build a `Filter`. Larecs converts it to a
`BitMaskFilter` to match archetypes at runtime.
"""

from tracy import Zone

from .bitmask import BitMask
from .component import ComponentTypes, ComponentType, ComponentManager
from .static_optional import StaticOptional


comptime _seen_in[
    T: ComponentType, Prev: Bool, From: ComponentType
] = True if Prev else (True if From == T else False)
"""Reduces a component list to whether it contains ``T``, using builtin operations only."""

comptime _seen_before[
    T: ComponentType, Pos: Int, Prev: Bool, From: ComponentType, Idx: Int
] = True if Prev else (True if (Idx < Pos and From == T) else False)
"""Reduces a component list to whether ``T`` occurs before position ``Pos``."""

comptime _is_new_component[
    Base: ComponentTypes,
    Added: ComponentTypes,
    T: ComponentType,
    Idx: Int,
] = False if TypeList[Base.ComponentTypes.values]().reduce[
    False, _seen_in[T, _, _]
] else (
    False if TypeList[Added.ComponentTypes.values]().reduce_idx[
        False, _seen_before[T, Idx, _, _, _]
    ] else True
)
"""Whether ``T`` at ``Idx`` of ``Added`` is neither in ``Base`` nor an earlier repeat."""

comptime _merge_components[
    Base: ComponentTypes, Added: ComponentTypes
] = ComponentTypes[
    *TypeList._Concat[
        Base.ComponentTypes.values,
        TypeList[Added.ComponentTypes.values]
        .FilterIdx[_is_new_component[Base, Added, _, _]]
        .values,
    ]()
]()
"""Appends the types of ``Added`` missing from ``Base``, keeping each type once.

Only the include and exclude lists need unique entries, because they index
columns and masks. The read and written lists are only searched for
membership, and `EntityAccessor` needs them to fold with builtin operations
when the parser checks reference mutability, which this deduplication does not
do for several added types. They therefore concatenate and may repeat a type.
"""


struct Filter[
    _include: ComponentTypes = ComponentTypes[](),
    _exclude: ComponentTypes = ComponentTypes[](),
    _is_exclusive: Bool = False,
    _read: ComponentTypes = ComponentTypes[](),
    _written: ComponentTypes = ComponentTypes[](),
](Sized):
    """Compile-time component inclusion and exclusion spec used to build queries.

    Start from `Components`, chain selectors, and call `()` once on the final
    type, as in `Components.read_write[A].exclude[B]()`. Each selector returns
    a new filter type, so the chain is a type until `()` constructs the value
    that queries and kernels take. A filter that includes and excludes the same
    type, or that names a type the `World` does not register, fails to compile
    with a message naming the type.

    A named filter can be extended with further selectors, which leaves the
    original unchanged:

    ```mojo {doctest="filter_composition" global=true}
    from larecs import World, Components, ComponentTypes

    @fieldwise_init
    struct Position(Copyable, Movable):
        var x: Float64

    @fieldwise_init
    struct Velocity(Copyable, Movable):
        var dx: Float64

    comptime moving = Components.read_write[Position].read[Velocity]()
    comptime exactly_moving = moving.exclusive()

    comptime positioned = Components.read[Position]()
    comptime resting = positioned.exclude[Velocity]()

    def main() raises:
        var world = World[ComponentTypes[Position, Velocity]]()
        _ = world.storage.add_entity(Position(0))
        _ = world.storage.add_entity(Position(0), Velocity(1))

        print(len(world.query[positioned]()))  # 2
        print(len(world.query[resting]()))  # 1
        print(len(world.query[exactly_moving]()))  # 1
    ```

    The host query API matches entities by their component types. In kernels,
    `read_write` allows both access modes and `read` and `write` allow one
    direction each. Device execution transfers data in the declared directions.
    Selectors have union semantics: the included set is the union of every
    selected type, each appearing once, and a component's read and write
    access are the unions of the selectors that mention it. So
    `Components.read[A].write[A]()` equals `Components.read_write[A]()`, and
    repeating a selector or a type within one call leaves the filter unchanged.
    The read and written lists may still repeat a type, so two filters that
    grant the same access can be different types. Compare access with `reads`
    and `writes`, not the filter types.
    `EntityAccessor.get` and `EntityAccessor.set` enforce access at compile time.

    Parameters:
        _include: The component types that must be present.
        _exclude: The component types that must be absent.
        _is_exclusive: Whether only the included components may be present.
        _read: The included component types accessible for reading.
        _written: The included component types accessible for writing.

    The underscore parameters are set through the selectors (`read`, `write`,
    `read_write`, `exclude`, `exclusive`); passing them directly is not a
    supported way to construct a filter.
    """

    comptime is_excluding = len(Self._exclude) > 0 or Self._is_exclusive
    """Whether the filter rejects any component, through an exclusion list or exclusivity."""

    comptime BitMaskFilterType = BitMaskFilter[Self.is_excluding]
    """The runtime [.BitMaskFilter] type that this filter resolves to."""

    def __init__(out self):
        """Constructs the filter value.

        Constraints:
            No component type may be both included and excluded, since such a
            filter can never match an entity.
        """
        Self._assert_consistent()

    comptime read_write[*Ts: ComponentType] = Filter[
        _merge_components[Self._include, ComponentTypes[*Ts]()],
        Self._exclude,
        Self._is_exclusive,
        ComponentTypes[
            *TypeList._Concat[Self._read.ComponentTypes.values, Ts.values]()
        ](),
        ComponentTypes[
            *TypeList._Concat[Self._written.ComponentTypes.values, Ts.values]()
        ](),
    ]
    """Returns a Filter also including the given component types for both reading and writing.

    Types the filter already includes keep their place and gain both access modes.

    Parameters:
        Ts: The component types to include.
    """
    comptime read[*Ts: ComponentType] = Filter[
        _merge_components[Self._include, ComponentTypes[*Ts]()],
        Self._exclude,
        Self._is_exclusive,
        ComponentTypes[
            *TypeList._Concat[Self._read.ComponentTypes.values, Ts.values]()
        ](),
        Self._written,
    ]
    """Returns a Filter also including the given component types, accessible only for reading.

    `EntityAccessor.get` returns an immutable reference for these
    components; `EntityAccessor.set` is a compile error. `WorldAccessor.run`'s
    device path uploads these components before the kernel runs but does not
    download them afterward, since a read-only kernel cannot have changed
    them.

    Parameters:
        Ts: The component types to include for reading only.
    """
    comptime write[*Ts: ComponentType] = Filter[
        _merge_components[Self._include, ComponentTypes[*Ts]()],
        Self._exclude,
        Self._is_exclusive,
        Self._read,
        ComponentTypes[
            *TypeList._Concat[Self._written.ComponentTypes.values, Ts.values]()
        ](),
    ]
    """Returns a Filter also including the given component types, accessible only for writing.

    `EntityAccessor.set` overwrites these components; `EntityAccessor.get`
    is a compile error, since a write-only component's prior value is
    never uploaded to the kernel. `WorldAccessor.run`'s device path downloads
    these components after the kernel runs but does not upload them
    beforehand, since a write-only kernel never reads their prior value.

    Parameters:
        Ts: The component types to include for writing only.
    """
    comptime exclude[*Ts: ComponentType] = Filter[
        Self._include,
        _merge_components[Self._exclude, ComponentTypes[*Ts]()],
        Self._is_exclusive,
        Self._read,
        Self._written,
    ]
    """Returns a Filter also excluding the given component types.

    Parameters:
        Ts: The component types to exclude.
    """

    comptime exclusive = Filter[
        Self._include,
        ComponentTypes[](),
        True,
        Self._read,
        Self._written,
    ]
    """Matches only entities with exactly the included components.

    Clears earlier exclusions because every component outside the included set
    is already excluded.
    """

    def __len__(self) -> Int:
        """Returns the number of components included by the filter.

        Only included components count; excluded components do not.

        Returns:
            The number of included components.
        """
        with Zone(function_name="Filter.__len__()"):
            comptime include_length = len(self._include)
            return include_length

    def includes[T: ComponentType](self) -> Bool:
        """Returns whether the filter includes component ``T``.

        Parameters:
            T: The component type to search for.

        Returns:
            True when ``T`` is included.
        """
        with Zone(function_name="Filter.includes[T: ComponentType]()"):
            return self.index_of[T]() != -1

    def excludes[T: ComponentType](self) -> Bool:
        """Returns whether the filter's exclusion list names component ``T``.

        An exclusive filter keeps no exclusion list, so this is False for it.

        Parameters:
            T: The component type to search for.

        Returns:
            True when ``T`` was passed to `exclude`.
        """
        with Zone(function_name="Filter.excludes[T: ComponentType]()"):
            return self.excluded_index_of[T]() != -1

    def index_of[T: ComponentType](self) -> Int:
        """Returns the position of ``T`` among the included components.

        Parameters:
            T: The component type to search for.

        Returns:
            The index of ``T`` when it is included; otherwise ``-1``.
        """
        with Zone(function_name="Filter.index_of[T: ComponentType]()"):
            comptime for i in range(len(Self._include)):
                comptime if Self._include.ComponentTypes[i] == T:
                    return i
            return -1

    def excluded_index_of[T: ComponentType](self) -> Int:
        """Returns the position of ``T`` among the excluded components.

        Parameters:
            T: The component type to search for.

        Returns:
            The index of ``T`` when it is excluded; otherwise ``-1``.
        """
        with Zone(function_name="Filter.excluded_index_of[T: ComponentType]()"):
            comptime for i in range(len(Self._exclude)):
                comptime if Self._exclude.ComponentTypes[i] == T:
                    return i
            return -1

    comptime reads[T: ComponentType] = Self._read.ComponentTypes.contains[T]()
    """Returns whether this filter allows reading component ``T``.

    Parameters:
        T: The component type to check.

    Returns:
        True when ``T`` is accessible for reading, via `read` or
        `read_write`.
    """

    comptime writes[T: ComponentType] = Self._written.ComponentTypes.contains[
        T
    ]()
    """Returns whether this filter allows writing component ``T``.

    Parameters:
        T: The component type to check.

    Returns:
        True when ``T`` is accessible for writing, via `write` or
        `read_write`.
    """

    @staticmethod
    def _is_consistent() -> Bool:
        """Checks that no type is both included and excluded.

        Returns:
            True when the include and exclude lists are disjoint.
        """
        comptime for i in range(len(Self._include)):
            comptime if Self._exclude.ComponentTypes.contains[
                Self._include.ComponentTypes[i]
            ]():
                return False
        return True

    @staticmethod
    def _assert_consistent():
        """Fails at compile time naming a type that is included and excluded.

        Constraints:
            No component type may be both included and excluded.
        """
        comptime for i in range(len(Self._include)):
            comptime T = Self._include.ComponentTypes[i]
            comptime assert not Self._exclude.ComponentTypes.contains[
                T
            ](), String(
                "Filter both includes and excludes component type ",
                reflect[T].name(),
                (
                    ", so it can never match an entity. Remove it from the"
                    " include or the exclude selectors."
                ),
            )

    # Repeats `_assert_valid` as a Boolean so that the mask builders skip ID
    # lookups for invalid filters and the component manager's errors never fire first.
    @staticmethod
    def _is_valid[*ComponentTypes: ComponentType]() -> Bool:
        """Checks that the filter is consistent and the world registers its types.

        Parameters:
            ComponentTypes: The component types of the world.

        Returns:
            True when `_assert_valid` would not fail.
        """
        comptime if not Self._is_consistent():
            return False
        comptime for i in range(len(Self._include)):
            comptime if not ComponentManager[
                *ComponentTypes
            ].contains_components[Self._include.ComponentTypes[i]]():
                return False
        comptime for i in range(len(Self._exclude)):
            comptime if not ComponentManager[
                *ComponentTypes
            ].contains_components[Self._exclude.ComponentTypes[i]]():
                return False
        return True

    @staticmethod
    def _assert_valid[*ComponentTypes: ComponentType]():
        """Fails at compile time with a message naming the offending type.

        Parameters:
            ComponentTypes: The component types of the world.

        Constraints:
            No type may be both included and excluded, and the world must
            register every included and excluded type.
        """
        Self._assert_consistent()
        comptime for i in range(len(Self._include)):
            comptime T = Self._include.ComponentTypes[i]
            comptime assert ComponentManager[
                *ComponentTypes
            ].contains_components[T](), String(
                "Filter includes component type ",
                reflect[T].name(),
                (
                    ", which the world does not register; add it to"
                    " ComponentTypes[...]."
                ),
            )
        comptime for i in range(len(Self._exclude)):
            comptime T = Self._exclude.ComponentTypes[i]
            comptime assert ComponentManager[
                *ComponentTypes
            ].contains_components[T](), String(
                "Filter excludes component type ",
                reflect[T].name(),
                (
                    ", which the world does not register; add it to"
                    " ComponentTypes[...]."
                ),
            )

    def get_include_mask[*ComponentTypes: ComponentType](self) -> BitMask:
        """Returns the bitmask of the components this filter includes.

        Parameters:
            ComponentTypes: The component types to query against.

        Returns:
            The mask of the included components.
        """
        with Zone(
            function_name=(
                "Filter.get_include_mask[*ComponentTypes:"
                " ComponentType]() -> BitMask"
            )
        ):
            comptime if not Self._is_valid[*ComponentTypes]():
                Self._assert_valid[*ComponentTypes]()
                return BitMask()
            else:
                comptime component_manager = ComponentManager[*ComponentTypes]

                return BitMask(
                    component_manager.get_id_arr[
                        *Self._include.ComponentTypes
                    ]()
                )

    def get_exclude_mask[*ComponentTypes: ComponentType](self) -> BitMask:
        """Returns the bitmask of the components this filter excludes.

        Parameters:
            ComponentTypes: The component types to query against.

        Returns:
            The mask of the excluded components, or the inverse of the
            include mask when the filter is exclusive.
        """
        with Zone(
            function_name=(
                "Filter.get_exclude_mask[*ComponentTypes:"
                " ComponentType]() -> BitMask"
            )
        ):
            comptime if not Self._is_valid[*ComponentTypes]():
                Self._assert_valid[*ComponentTypes]()
                return BitMask()
            else:
                comptime component_manager = ComponentManager[*ComponentTypes]

                comptime if Self._is_exclusive:
                    return ~BitMask(
                        component_manager.get_id_arr[
                            *Self._include.ComponentTypes
                        ]()
                    )
                else:
                    return BitMask(
                        component_manager.get_id_arr[
                            *Self._exclude.ComponentTypes
                        ]()
                    )

    def get_bitmask_filter[
        *ComponentTypes: ComponentType
    ](self) -> Self.BitMaskFilterType:
        """Returns a BitMaskFilter for this filter.

        Parameters:
            ComponentTypes: The component types to query against.

        Returns:
            A BitMaskFilter with the appropriate include and exclude masks.
        """
        with Zone(
            function_name=(
                "Filter.get_bitmask_filter[*ComponentTypes: ComponentType]()"
                " -> Self.BitMaskFilterType"
            )
        ):
            comptime if Self.is_excluding:
                return rebind[Self.BitMaskFilterType](
                    BitMaskFilter[True](
                        include=self.get_include_mask[*ComponentTypes](),
                        exclude=self.get_exclude_mask[*ComponentTypes](),
                    )
                )
            else:
                return rebind[Self.BitMaskFilterType](
                    BitMaskFilter[False](
                        include=self.get_include_mask[*ComponentTypes](),
                    )
                )


comptime Components = Filter[]
"""The empty filter type. Chain selectors and call ``()`` on the final type.

See `Filter` for composition rules.
"""


struct BitMaskFilter[
    is_excluding: Bool = False,
](ImplicitlyCopyable):
    """
    A filter that stores which components are included and excluded with BitMask.

    Parameters:
        is_excluding: Whether the BitMaskFilter has excluded components.
    """

    var include_mask: BitMask
    """Component mask that matching archetypes must contain."""
    var exclude_mask: StaticOptional[BitMask, Self.is_excluding]
    """Optional component mask that matching archetypes must not contain."""

    comptime ExcludingBitMaskFilter = BitMaskFilter[is_excluding=True]
    """Query information type with an active exclusion mask."""

    def __init__(
        out self,
        include: BitMask,
        exclude: StaticOptional[BitMask, Self.is_excluding] = None,
    ):
        """
        Constructs a BitMaskFilter with the given include and exclude masks.

        Args:
            include: The mask of the components to include.
            exclude: The optional mask of the components to exclude.
        """
        with Zone(
            function_name=(
                "BitMaskFilter.__init__(include: BitMask, exclude:"
                " StaticOptional[BitMask, Self.is_excluding])"
            )
        ):
            self.include_mask = include

            comptime if Self.is_excluding:
                self.exclude_mask = exclude.copy()
            else:
                self.exclude_mask = None

    def __init__(out self, *, copy: Self):
        """
        Copy constructor.

        Args:
            copy: The query to copy.
        """
        with Zone(function_name="BitMaskFilter.__init__(*, copy: Self)"):
            self.include_mask = copy.include_mask
            self.exclude_mask = copy.exclude_mask.copy()

    @always_inline
    def exclude(
        deinit self,
        var mask: BitMask,
        out filter: Self.ExcludingBitMaskFilter,
    ):
        """
        Adds excluded components to the filter.

        Args:
            mask: The component mask to exclude.

        Returns:
            BitMaskFilter with an active exclusion mask.
        """
        with Zone(
            function_name=(
                "BitMaskFilter.exclude(var mask: BitMask, out filter:"
                " Self.ExcludingBitMaskFilter)"
            )
        ):
            comptime if Self.is_excluding:
                self.exclude_mask[] |= mask
                filter = Self.ExcludingBitMaskFilter(
                    self.include_mask, self.exclude_mask[]
                )
            else:
                filter = Self.ExcludingBitMaskFilter(self.include_mask, mask^)

    @always_inline
    def exclusive(deinit self, out filter: Self.ExcludingBitMaskFilter):
        """
        Makes the query information match exactly the included components.

        Returns:
            BitMaskFilter with an exclusion mask for all non-included components.
        """
        with Zone(
            function_name=(
                "BitMaskFilter.exclusive(out filter:"
                " Self.ExcludingBitMaskFilter)"
            )
        ):
            filter = Self.ExcludingBitMaskFilter(
                self.include_mask, ~self.include_mask
            )

    def matches(self, archetype_mask: BitMask, out is_valid: Bool):
        """
        Checks whether the given archetype mask matches the filter.

        Args:
            archetype_mask: The mask of the archetype to check.

        Returns:
            Whether the archetype matches the filter.
        """
        with Zone(
            function_name=(
                "BitMaskFilter.matches(archetype_mask: BitMask, out is_valid:"
                " Bool)"
            )
        ):
            is_valid = archetype_mask.contains(self.include_mask)

            comptime if Self.is_excluding:
                is_valid &= not archetype_mask.contains_any(self.exclude_mask[])
