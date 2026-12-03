"""Lifecycle counters for tests of non-trivial component storage."""

from std.memory import alloc, dealloc, Layout, Allocation
from std.testing import assert_equal

from tracy import Zone


@fieldwise_init
struct MemTestStruct[
    copy_origin: MutOrigin, move_origin: MutOrigin, del_origin: MutOrigin
](Copyable, Movable):
    """A value that records copy, move, and delete lifecycle operations.

    Parameters:
        copy_origin: The origin used for the copy counter pointer.
        move_origin: The origin used for the move counter pointer.
        del_origin: The origin used for the delete counter pointer.
    """

    var copy_counter: Pointer[Int, Self.copy_origin]
    """The counter incremented on copy initialization."""

    var move_counter: Pointer[Int, Self.move_origin]
    """The counter incremented on move initialization."""

    var del_counter: Pointer[Int, Self.del_origin]
    """The counter incremented on deletion."""

    def __init__(out self, *, deinit move: Self):
        """Move-initialize a lifecycle-counting test value.

        Args:
            move: The value whose counters are transferred into this value.

        The source value is consumed by this initializer.
        """
        with Zone(
            function_name=(
                "MemTestStruct.__init__(out self, *, deinit move: Self)"
            )
        ):
            self.move_counter = move.move_counter
            self.del_counter = move.del_counter
            self.copy_counter = move.copy_counter
            self.move_counter[] += 1

    def __init__(out self, *, copy: Self):
        """Copy-initialize a lifecycle-counting test value.

        Args:
            copy: The value whose counters are copied into this value.

        The new value shares the same lifecycle counters as the source value.
        """
        with Zone(
            function_name="MemTestStruct.__init__(out self, *, copy: Self)"
        ):
            self.move_counter = copy.move_counter
            self.del_counter = copy.del_counter
            self.copy_counter = copy.copy_counter
            self.copy_counter[] += 1

    def __deinit__(deinit self):
        """Destroy a lifecycle-counting test value.

        The delete counter is incremented in place.
        """
        with Zone(function_name="MemTestStruct.__deinit__(deinit self)"):
            self.del_counter[] += 1


comptime TrackedComponent = MemTestStruct[
    MutUnsafeAnyOrigin, MutUnsafeAnyOrigin, MutUnsafeAnyOrigin
]


struct LifecycleCounters(Movable):
    """Lifecycle operation counters for non-trivial component tests."""

    var _copy_counter: Allocation[Int]
    """The number of copy initializations."""

    var _move_counter: Allocation[Int]
    """The number of move initializations."""

    var _del_counter: Allocation[Int]
    """The number of destructor calls."""

    def __init__(out self):
        """Initializes copy, move, and delete counters to zero."""
        self._copy_counter = alloc(Layout[Int].single())
        self._move_counter = alloc(Layout[Int].single())
        self._del_counter = alloc(Layout[Int].single())
        self._copy_counter.unsafe_ptr().unsafe_write(0)
        self._move_counter.unsafe_ptr().unsafe_write(0)
        self._del_counter.unsafe_ptr().unsafe_write(0)

    def __deinit__(deinit self):
        """Destroys and frees the allocated lifecycle counters."""
        self._copy_counter.unsafe_ptr().unsafe_deinit_pointee()
        self._move_counter.unsafe_ptr().unsafe_deinit_pointee()
        self._del_counter.unsafe_ptr().unsafe_deinit_pointee()
        dealloc(self._copy_counter^)
        dealloc(self._move_counter^)
        dealloc(self._del_counter^)

    def del_counter(ref self) -> Int:
        """Returns the current delete counter value."""
        return self._del_counter.unsafe_ptr()[]

    def copy_counter(ref self) -> Int:
        """Returns the current copy counter value."""
        return self._copy_counter.unsafe_ptr()[]

    def move_counter(ref self) -> Int:
        """Returns the current move counter value."""
        return self._move_counter.unsafe_ptr()[]

    def component(ref self) -> TrackedComponent:
        """Creates a tracked component connected to these counters.

        Returns:
            A component whose copy, move, and destructor operations increment
            this counter set.
        """
        return TrackedComponent(
            self._copy_counter.unsafe_ptr()
            .as_unsafe_any_origin()
            .mut_cast[True](),
            self._move_counter.unsafe_ptr()
            .as_unsafe_any_origin()
            .mut_cast[True](),
            self._del_counter.unsafe_ptr()
            .as_unsafe_any_origin()
            .mut_cast[True](),
        )

    def assert_delta(
        ref self,
        base_copies: Int,
        base_moves: Int,
        base_dels: Int,
        expected_copies: Int,
        expected_moves: Int,
        expected_dels: Int,
    ) raises:
        """Asserts lifecycle counter deltas from a captured baseline.

        Args:
            base_copies: The copy counter baseline.
            base_moves: The move counter baseline.
            base_dels: The destructor counter baseline.
            expected_copies: The expected number of additional copies.
            expected_moves: The expected number of additional moves.
            expected_dels: The expected number of additional destructor calls.

        Raises:
            AssertionError: If any lifecycle delta differs from expectation.
        """
        assert_equal(self.copy_counter() - base_copies, expected_copies)
        assert_equal(self.move_counter() - base_moves, expected_moves)
        assert_equal(self.del_counter() - base_dels, expected_dels)


def test_copy_move_del[
    Container: Copyable & Deinitable,
    //,
    container_factory: def(
        var val: MemTestStruct[
            MutUnsafeAnyOrigin, MutUnsafeAnyOrigin, MutUnsafeAnyOrigin
        ]
    ) thin -> Container,
](*, init_moves: Int = 0, copy_moves: Int = 0, move_moves: Int = 0) raises:
    """Test the copy, move, and delete operations of a container.

    The tracked value uses `MutUntrackedOrigin` for its counters intentionally.
    This keeps the produced container type fixed across call sites. The purpose
    of this helper is to verify lifecycle behavior, not caller-origin
    propagation.

    Parameters:
        Container: The type of the container to test.
        container_factory: A function that creates a container from a MemTestStruct.

    Args:
        init_moves: The expected number of element move operations during initialization.
        copy_moves: The expected number of element move operations during copying.
        move_moves: The expected number of element move operations during moving.

    Raises:
        AssertionError: If any copy, move, or delete count differs from the expected value.
    """
    with Zone(
        function_name=(
            "component_lifecycle.test_copy_move_del[Container: Copyable &"
            " Deinitable, //, container_factory: def(var val:"
            " MemTestStruct[MutUnsafeAnyOrigin, MutUnsafeAnyOrigin,"
            " MutUnsafeAnyOrigin]) thin -> Container](*, init_moves: Int ="
            " 0, copy_moves: Int = 0, move_moves: Int = 0)"
        )
    ):
        var copy_counter = alloc(Layout[Int].single()).into_managed()
        var move_counter = alloc(Layout[Int].single()).into_managed()
        var del_counter = alloc(Layout[Int].single()).into_managed()
        copy_counter.unsafe_ptr().unsafe_write(0)
        move_counter.unsafe_ptr().unsafe_write(0)
        del_counter.unsafe_ptr().unsafe_write(0)

        var test_del_counter = 0
        var test_move_counter = init_moves
        var test_copy_counter = 0
        var container = container_factory(
            MemTestStruct(
                copy_counter.unsafe_ptr().as_unsafe_any_origin(),
                move_counter.unsafe_ptr().as_unsafe_any_origin(),
                del_counter.unsafe_ptr().as_unsafe_any_origin(),
            )
        )

        # Initialize
        assert_equal(del_counter.unsafe_ptr()[], test_del_counter)
        assert_equal(move_counter.unsafe_ptr()[], test_move_counter)
        assert_equal(copy_counter.unsafe_ptr()[], test_copy_counter)

        # Copy
        var container2 = container.copy()
        test_copy_counter += 1
        test_move_counter += copy_moves
        assert_equal(del_counter.unsafe_ptr()[], test_del_counter)
        assert_equal(move_counter.unsafe_ptr()[], test_move_counter)
        assert_equal(copy_counter.unsafe_ptr()[], test_copy_counter)

        # Delete
        _ = container2^
        test_del_counter += 1
        assert_equal(del_counter.unsafe_ptr()[], test_del_counter)
        assert_equal(move_counter.unsafe_ptr()[], test_move_counter)
        assert_equal(copy_counter.unsafe_ptr()[], test_copy_counter)

        # Move
        container2 = container^
        test_move_counter += move_moves
        assert_equal(del_counter.unsafe_ptr()[], test_del_counter)
        assert_equal(move_counter.unsafe_ptr()[], test_move_counter)
        assert_equal(copy_counter.unsafe_ptr()[], test_copy_counter)

        # Delete
        _ = container2^
        test_del_counter += 1
        assert_equal(del_counter.unsafe_ptr()[], test_del_counter)
        assert_equal(move_counter.unsafe_ptr()[], test_move_counter)
        assert_equal(copy_counter.unsafe_ptr()[], test_copy_counter)

        copy_counter.unsafe_ptr().unsafe_deinit_pointee()
        move_counter.unsafe_ptr().unsafe_deinit_pointee()
        del_counter.unsafe_ptr().unsafe_deinit_pointee()
