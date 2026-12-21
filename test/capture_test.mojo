# SKIP_ASAN
# SKIP_DEBUG

from std.sys import has_accelerator
from max.gpu import global_idx
from std.sys.info import is_gpu
from std.testing import assert_equal, TestSuite
from larecs import (
    ResourceTypes,
    ComponentTypes,
    ExecutionBackend,
    World,
    WorldAccessor,
    Scheduler,
    System,
    KernelContext,
    Components,
    Resources,
    ResourceType,
)
from larecs.experimental import (
    Captures,
    ReadCapture,
    MutCapture,
    read_capture,
    mut_capture,
)


@fieldwise_init
struct CaptureBias(ResourceType):
    var value: Int32


comptime captures = Captures[
    ReadCapture["factor", Int32], MutCapture["processed", Int32]
]()


def scale_and_record(
    context: KernelContext[
        Components.read_write[Int32](),
        Resources.read_write[CaptureBias](),
        captures=captures,
    ]
):
    """Scales matching rows and updates the mutable capture from one thread.

    Args:
        context: Component rows and the bound local values.
    """
    var factor = (
        context.capture.get["factor"]()
        + context.resources.get[CaptureBias]().value
    )
    for entity in context:
        entity.get[Int32]() *= factor
    comptime if is_gpu():
        if global_idx.x != 0:
            return
    context.capture.get["processed"]() += context.length


def check_capture_round_trip[on_device: Bool]() raises:
    """Checks read-only and copy-back bindings of the same value type.

    Parameters:
        on_device: Whether to execute on the device.

    Raises:
        Error: If execution or an assertion fails.
    """
    var world = World[ComponentTypes[Int32], ResourceTypes[CaptureBias]]()
    world.resources.add(CaptureBias(0))
    var entity = world.storage.add_entity(Int32(4))
    var factor: Int32 = 3
    var result: Int32 = 7
    world.run[
        scale_and_record,
        backend=(
            ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
        ),
    ](read_capture["factor"](factor), mut_capture["processed"](result))
    assert_equal(factor, 3)
    assert_equal(world.storage.get[Int32](entity), 12)
    assert_equal(result, 8)


struct ScheduledCapture[backend: ExecutionBackend](System):
    """Runs the capture kernel with scheduler-owned world access."""

    def __init__(out self):
        """Creates the stateless capture system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Checks explicit bindings before and after the synchronous run.

        Args:
            context: Scheduler-provided world access.

        Raises:
            Error: If dispatch or a capture assertion fails.
        """
        var factor: Int32 = 3
        var processed: Int32 = 7
        context.run[scale_and_record, backend=Self.backend](
            read_capture["factor"](factor), mut_capture["processed"](processed)
        )
        assert_equal(factor, 3)
        assert_equal(processed, 8)


def check_scheduled_capture[backend: ExecutionBackend]() raises:
    """Checks component and capture copy-back through the scheduler.

    Parameters:
        backend: Host or device execution target for the scheduled kernel.

    Raises:
        Error: If setup, dispatch, or a copy-back assertion fails.
    """
    var world = World[ComponentTypes[Int32], ResourceTypes[CaptureBias]]()
    world.resources.add(CaptureBias(2))
    var entity = world.add_entity(Int32(4))
    var scheduler = Scheduler[
        ComponentTypes[Int32], ResourceTypes[CaptureBias]
    ](world^)
    scheduler.add_system(ScheduledCapture[backend]())
    scheduler.update()
    assert_equal(scheduler.world.storage.get[Int32](entity), 20)


def test_scheduled_capture_bindings() raises:
    """Checks scheduled bindings on the host and available accelerator.

    Raises:
        Error: If a scheduled capture test fails.
    """
    check_scheduled_capture[ExecutionBackend.HOST]()
    comptime if has_accelerator():
        check_scheduled_capture[ExecutionBackend.DEVICE]()


struct ScheduledClosureCapture(System):
    """Exercises lexical and explicit captures in a scheduled host closure."""

    def __init__(out self):
        """Creates the stateless capture system."""
        pass

    def update(mut self, mut context: WorldAccessor[...]) raises:
        """Checks copy-back before the scheduled update returns.

        Args:
            context: World access supplied by the scheduler.

        Raises:
            Error: If the kernel or an assertion fails.
        """
        var extra = Int32(5)
        var factor = Int32(3)
        var processed = Int32(7)

        def scale(
            kernel: KernelContext[
                Components.read_write[Int32](),
                Resources.read[CaptureBias](),
                captures=captures,
            ],
        ) {imm extra}:
            """Scales each row and increments the explicitly bound count.

            Args:
                kernel: Matching rows, declared resource, and capture bindings.
            """
            var multiplier = (
                extra
                + kernel.resources.get[CaptureBias]().value
                + kernel.capture.get["factor"]()
            )
            for entity in kernel:
                entity.get[Int32]() *= multiplier
                kernel.capture.get["processed"]() += 1

        context.run(
            scale,
            read_capture["factor"](factor),
            mut_capture["processed"](processed),
        )
        assert_equal(processed, 8)


def test_scheduled_closure_capture_bindings() raises:
    """Checks component writes and explicit copy-back through an accessor.

    Raises:
        Error: If scheduling, execution, or an assertion fails.
    """
    var world = World[ComponentTypes[Int32], ResourceTypes[CaptureBias]]()
    world.resources.add(CaptureBias(2))
    var entity = world.add_entity(Int32(4))
    var scheduler = Scheduler[
        ComponentTypes[Int32], ResourceTypes[CaptureBias]
    ](world^)
    scheduler.add_system(ScheduledClosureCapture())
    scheduler.update()
    assert_equal(scheduler.world.storage.get[Int32](entity), 40)


def test_cpu_capture_bindings() raises:
    """Checks bindings on the host.

    Raises:
        Error: If execution or an assertion fails.
    """
    check_capture_round_trip[False]()


def test_gpu_capture_bindings() raises:
    """Checks upload and copy-back on an available accelerator.

    Raises:
        Error: If execution or an assertion fails.
    """
    comptime if has_accelerator():
        check_capture_round_trip[True]()


def check_repeated_and_empty_bindings[on_device: Bool]() raises:
    """Checks repeated transfers, partial GPU blocks, and multiple archetypes.

    Parameters:
        on_device: Whether to execute on the device.

    Raises:
        Error: If execution or an assertion fails.
    """
    var world = World[
        ComponentTypes[Int32, Float32], ResourceTypes[CaptureBias]
    ]()
    world.resources.add(CaptureBias(1))
    var factor: Int32 = 2
    var processed: Int32 = 9
    world.run[
        scale_and_record,
        backend=(
            ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
        ),
    ](read_capture["factor"](factor), mut_capture["processed"](processed))
    assert_equal(processed, 9)
    for i in range(37):
        if i % 2:
            _ = world.storage.add_entity(Int32(i + 1))
        else:
            _ = world.storage.add_entity(Int32(i + 1), Float32(0))
    world.run[
        scale_and_record,
        backend=(
            ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
        ),
    ](read_capture["factor"](factor), mut_capture["processed"](processed))
    assert_equal(processed, 46)
    factor = 4
    world.run[
        scale_and_record,
        backend=(
            ExecutionBackend.DEVICE if on_device else ExecutionBackend.HOST
        ),
    ](read_capture["factor"](factor), mut_capture["processed"](processed))
    assert_equal(processed, 83)
    var total: Int32 = 0
    for entity in world.storage.query[Components.read_write[Int32]()]():
        total += entity.get[Int32]()
    assert_equal(total, 15 * (37 * 38 // 2))


def test_cpu_repeated_and_empty_bindings() raises:
    """Checks repeated and empty host invocations.

    Raises:
        Error: If execution or an assertion fails.
    """
    check_repeated_and_empty_bindings[False]()


def test_gpu_repeated_and_empty_bindings() raises:
    """Checks repeated and empty device invocations.

    Raises:
        Error: If execution or an assertion fails.
    """
    comptime if has_accelerator():
        check_repeated_and_empty_bindings[True]()


def update_struct_capture(
    context: KernelContext[
        Components.read_write[Int32](),
        captures=Captures[MutCapture["bias", CaptureBias]](),
    ]
):
    """Updates a plain struct capture from a single GPU thread.

    Args:
        context: The matching rows and mutable struct capture.
    """
    comptime if is_gpu():
        if global_idx.x != 0:
            return
    context.capture.get["bias"]().value += 5


def test_gpu_plain_struct_capture() raises:
    """Copies a struct without TrivialRegisterPassable conformance both ways.

    Raises:
        Error: If execution or an assertion fails.
    """
    comptime if not has_accelerator():
        return
    var world = World[ComponentTypes[Int32]]()
    _ = world.storage.add_entity(Int32(0))
    var value = CaptureBias(7)
    world.run[update_struct_capture, backend=ExecutionBackend.DEVICE](
        mut_capture["bias"](value)
    )
    assert_equal(value.value, 12)


comptime minuend_first = Captures[
    ReadCapture["minuend", Int32],
    ReadCapture["subtrahend", Int32],
    MutCapture["difference", Int32],
]()
comptime subtrahend_first = Captures[
    MutCapture["difference", Int32],
    ReadCapture["subtrahend", Int32],
    ReadCapture["minuend", Int32],
]()


def subtract_minuend_first(
    context: KernelContext[
        Components.read_write[Int32](), captures=minuend_first
    ]
):
    """Subtracts two captures of one type, declared minuend first.

    Args:
        context: The matching rows and the bound local values.
    """
    comptime if is_gpu():
        if global_idx.x != 0:
            return
    context.capture.get["difference"]() = (
        context.capture.get["minuend"]() - context.capture.get["subtrahend"]()
    )


def subtract_subtrahend_first(
    context: KernelContext[
        Components.read_write[Int32](), captures=subtrahend_first
    ]
):
    """Subtracts two captures of one type, declared subtrahend first.

    Args:
        context: The matching rows and the bound local values.
    """
    comptime if is_gpu():
        if global_idx.x != 0:
            return
    context.capture.get["difference"]() = (
        context.capture.get["minuend"]() - context.capture.get["subtrahend"]()
    )


def check_declaration_order[backend: ExecutionBackend]() raises:
    """Checks that neither declaration nor binding order selects a value.

    Parameters:
        backend: Host or device execution target.

    Raises:
        Error: If execution or an assertion fails.
    """
    var world = World[ComponentTypes[Int32]]()
    _ = world.storage.add_entity(Int32(0))
    var minuend: Int32 = 10
    var subtrahend: Int32 = 3
    var difference: Int32 = 0
    world.run[subtract_minuend_first, backend=backend](
        read_capture["minuend"](minuend),
        read_capture["subtrahend"](subtrahend),
        mut_capture["difference"](difference),
    )
    assert_equal(difference, 7)
    difference = 0
    world.run[subtract_subtrahend_first, backend=backend](
        read_capture["minuend"](minuend),
        read_capture["subtrahend"](subtrahend),
        mut_capture["difference"](difference),
    )
    assert_equal(difference, 7)
    difference = 0
    world.run[subtract_minuend_first, backend=backend](
        mut_capture["difference"](difference),
        read_capture["subtrahend"](subtrahend),
        read_capture["minuend"](minuend),
    )
    assert_equal(difference, 7)


def test_cpu_declaration_order() raises:
    """Checks name matching on the host.

    Raises:
        Error: If execution or an assertion fails.
    """
    check_declaration_order[ExecutionBackend.HOST]()


def test_gpu_declaration_order() raises:
    """Checks name matching on an available accelerator.

    Raises:
        Error: If execution or an assertion fails.
    """
    comptime if has_accelerator():
        check_declaration_order[ExecutionBackend.DEVICE]()


def main() raises:
    """Runs capture regression tests.

    Raises:
        Error: If a test fails.
    """
    TestSuite.discover_tests[__functions_in_module()]().run()
