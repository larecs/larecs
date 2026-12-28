"""Prototype of typed archetype columns with independent Mojo tuple origins.

Run with Mojo 1.3.0.dev2026120205 and its matching MAX runtime:
    pixi exec -c https://conda.modular.com/max-nightly -c conda-forge --spec 'max-core==26.8.0.dev2026120205' -- mojo run prototypes/component_table_tuple_origins.mojo

Each slot owns an optional typed list. The runtime mask of an archetype
corresponds to which slots contain a list.
"""

from max.gpu.host import DeviceBuffer, DeviceContext
from std.builtin.variadics import TypeList
from std.memory import unsafe_memcpy
from std.sys import has_accelerator, size_of
from std.testing import assert_equal, assert_raises

comptime ComponentType = Copyable & Deinitable


trait DeviceComponent(Copyable, Deinitable, TrivialRegisterPassable):
    """Declares that a component contains no pointers and can be copied as bytes.
    """

    pass


@fieldwise_init
struct _DeviceColumn[T: DeviceComponent](Movable):
    """Owns a device snapshot of one typed component column.

    Parameters:
        T: The component type stored in the buffer.
    """

    var _context: DeviceContext[]
    var _rows: Int
    var _buffer: Optional[DeviceBuffer[DType.uint8]]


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

    def copy_to_device[
        T: DeviceComponent
    ](self, context: DeviceContext[]) raises -> _DeviceColumn[T]:
        """Uploads an active column and waits for the transfer.

        Parameters:
            T: The registered component type to upload.

        Args:
            context: The context that owns and transfers the device buffer.

        Returns:
            A typed device snapshot of the column's rows.

        Raises:
            Error: The column is inactive or the device operation failed.
        """
        var column = self.get_component_span[T]()
        var bytes = len(column) * size_of[T]()
        if bytes == 0:
            return _DeviceColumn[T](context, len(column), None)

        var staging = context.enqueue_create_host_buffer[DType.uint8](bytes)
        unsafe_memcpy(
            dest=staging.unsafe_ptr(),
            src=column.unsafe_ptr().unsafe_bitcast[UInt8](),
            count=bytes,
        )
        var buffer = context.enqueue_create_buffer[DType.uint8](bytes)
        context.enqueue_copy(buffer, staging)
        context.synchronize()
        return _DeviceColumn[T](context, len(column), Optional(buffer^))

    def copy_from_device[
        T: DeviceComponent
    ](mut self, source: _DeviceColumn[T]) raises:
        """Downloads a snapshot into an active column of the same size.

        Parameters:
            T: The registered component type to download.

        Args:
            source: The snapshot to copy into the host column.

        Raises:
            Error: The column is inactive, the row counts differ, or the
                device operation failed.
        """
        var column = self.get_component_span[T]()
        if len(column) != source._rows:
            raise Error("Device and host column row counts differ")

        var bytes = len(column) * size_of[T]()
        if bytes == 0:
            return

        var staging = source._context.enqueue_create_host_buffer[DType.uint8](
            bytes
        )
        source._context.enqueue_copy(staging, source._buffer.value())
        source._context.synchronize()
        unsafe_memcpy(
            dest=column.unsafe_ptr().unsafe_bitcast[UInt8](),
            src=staging.unsafe_ptr(),
            count=bytes,
        )


@fieldwise_init
struct Position(DeviceComponent):
    var x: Int


@fieldwise_init
struct Velocity(DeviceComponent):
    var dx: Int32


def advance(mut position: Position, mut velocity: Velocity):
    """Moves a position and accelerates its velocity.

    Args:
        position: The position to advance.
        velocity: The velocity to apply and increment.
    """
    position.x += Int(velocity.dx)
    velocity.dx += 1


def main() raises:
    """Checks disjoint column access and round-trips columns through device memory.

    Raises:
        Error: An assertion failed or a device operation failed.
    """
    var table = _ComponentTable[Position, String, Velocity](
        (
            Optional(List[Position](length=2, fill=Position(10))),
            Optional[List[String]](None),
            Optional(List[Velocity](length=2, fill=Velocity(3))),
        )
    )
    var positions = table.get_component_span[Position]()
    var velocities = table.get_component_span[Velocity]()
    advance(positions[0], velocities[0])
    assert_equal(positions[0].x, 13)
    assert_equal(velocities[0].dx, 4)

    with assert_raises():
        _ = table.get_component_span[String]()

    comptime if has_accelerator():
        var context = DeviceContext()
        var device_positions = table.copy_to_device[Position](context)
        var device_velocities = table.copy_to_device[Velocity](context)

        table.get_component_span[Position]()[0].x = -1
        table.get_component_span[Position]()[1].x = -1
        table.get_component_span[Velocity]()[0].dx = -2
        table.get_component_span[Velocity]()[1].dx = -2
        table.copy_from_device(device_positions)
        assert_equal(table.get_component_span[Position]()[0].x, 13)
        assert_equal(table.get_component_span[Position]()[1].x, 10)
        assert_equal(table.get_component_span[Velocity]()[0].dx, -2)
        table.copy_from_device(device_velocities)
        assert_equal(table.get_component_span[Velocity]()[0].dx, 4)
        assert_equal(table.get_component_span[Velocity]()[1].dx, 3)

        var empty = _ComponentTable[Position]((Optional(List[Position]()),))
        with assert_raises():
            empty.copy_from_device(device_positions)
        var empty_snapshot = empty.copy_to_device[Position](context)
        empty.copy_from_device(empty_snapshot)

        var inactive = _ComponentTable[Position]((Optional[List[Position]](),))
        with assert_raises():
            _ = inactive.copy_to_device[Position](context)
        with assert_raises():
            inactive.copy_from_device(device_positions)
    else:
        print("Device round trip skipped because no accelerator is available.")
