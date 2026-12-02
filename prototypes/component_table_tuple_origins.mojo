"""Prototype of typed archetype columns with independent Mojo tuple origins.

Run with Mojo 1.3.0.dev2026120205:
    pixi exec -c https://conda.modular.com/max-nightly -c conda-forge --spec 'mojo-compiler==1.3.0.dev2026120205' -- mojo run prototypes/component_table_tuple_origins.mojo

Each slot owns an optional typed list. The runtime mask of an archetype
corresponds to which slots contain a list.
"""

from std.builtin.variadics import TypeList
from std.testing import assert_equal, assert_raises

comptime ComponentType = Copyable & Deinitable


struct _ComponentTable[*ComponentTypes: ComponentType]:
    """Owns one tuple slot per registered component type.

    Parameters:
        ComponentTypes: The distinct component types registered in the world.
    """

    comptime _Column[id: Int]: ComponentType = Optional[
        List[Self.ComponentTypes[id]]
    ]
    comptime _ColumnTypes = TypeList.tabulate[
        Trait=ComponentType, Self.ComponentTypes.length, Self._Column[id=_]
    ]()
    comptime _Columns = Tuple[*Self._ColumnTypes]

    var _columns: Self._Columns

    def __init__(out self, var columns: Self._Columns):
        """Takes ownership of the archetype's populated columns.

        Args:
            columns: The columns in component ID order. Active columns must
                have equal lengths. Use None for each inactive component.
        """
        self._columns = columns^

    @staticmethod
    def _component_id[T: ComponentType]() -> Int:
        """Resolves a component type to its compile-time slot.

        Parameters:
            T: The registered component type to resolve.

        Returns:
            The type's slot index.

        Constraints:
            T must be registered exactly once.
        """
        comptime for i in range(Self.ComponentTypes.length):
            comptime if T == Self.ComponentTypes[i]:
                return i
        comptime assert Self.ComponentTypes.contains[
            T
        ](), "Unregistered component type"
        return -1

    def get_component_span[
        T: ComponentType,
        id: Int = Self._component_id[T](),
    ](ref self) raises -> Span[T, origin_of(self._columns[id])]:
        """Borrows a component column for the lifetime of its tuple slot.

        Parameters:
            T: The component type to access.
            id: The compiled slot index for T.

        Returns:
            A span over the column's rows.

        Raises:
            Error: The archetype does not contain T.

        Constraints:
            id must identify T.
        """
        comptime assert (
            T == Self.ComponentTypes[id]
        ), "Component ID must match T"
        # The assertion proves the type used to generate this slot.
        ref slot = Pointer(to=self._columns[id]).unsafe_bitcast[
            Optional[List[T]]
        ]()[]
        if not slot:
            raise Error("Inactive component column")
        ref column = slot.value()
        # The slot owns the list and its allocation. Track the outer slot
        # so that replacing the table invalidates the span.
        return Span(
            unsafe_ptr=column.unsafe_ptr().unsafe_origin_cast[
                origin_of(self._columns[id])
            ](),
            length=len(column),
        )


@fieldwise_init
struct Position(ComponentType):
    var x: Int


@fieldwise_init
struct Velocity(ComponentType):
    var dx: Int


def advance(mut position: Position, mut velocity: Velocity):
    """Moves a position and accelerates its velocity.

    Args:
        position: The position to advance.
        velocity: The velocity to apply and increment.
    """
    position.x += velocity.dx
    velocity.dx += 1


def main() raises:
    """Checks disjoint mutable component access and inactive column handling.

    Raises:
        Error: An assertion failed or an active column was missing.
    """
    var table = _ComponentTable[Position, String, Velocity](
        (
            Optional(List[Position](length=1, fill=Position(10))),
            Optional[List[String]](None),
            Optional(List[Velocity](length=1, fill=Velocity(3))),
        )
    )
    var positions = table.get_component_span[Position]()
    var velocities = table.get_component_span[Velocity]()
    advance(positions[0], velocities[0])
    assert_equal(positions[0].x, 13)
    assert_equal(velocities[0].dx, 4)

    with assert_raises():
        _ = table.get_component_span[String]()
