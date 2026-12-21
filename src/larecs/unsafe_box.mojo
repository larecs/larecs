"""Type-erased single-value storage.

Provides `UnsafeBox`, a box that can hold a value of a type not known at
compile time.
"""

from std.sys import size_of
from std.reflection import call_location
from std.memory import alloc, dealloc, Layout, ThinAllocation

from tracy import Zone


def _byte_layout[T: AnyType]() -> Layout[Byte, alignment=.of[T]()]:
    """Returns the byte layout of one boxed ``T``.

    `ThinAllocation` does not record the layout it was allocated with, so
    allocation and deallocation both derive it from ``T`` here.

    Parameters:
        T: The type of the element stored in the UnsafeBox.

    Returns:
        The layout of one ``T`` as bytes, keeping ``T``'s alignment.
    """
    return Layout[T].single().as_byte_layout()


def _destructor[T: Deinitable](var box_storage: UnsafeBox.data_type):
    """
    Destructor for the UnsafeBox.

    It destroys the pointee and frees the memory associated with the box.

    Parameters:
        T: The type of the element stored in the UnsafeBox.

    Args:
        box_storage: The UnsafeBox.data_type instance to be destroyed.
    """
    with Zone(
        function_name=(
            "unsafe_box._destructor[T: Deinitable](box_storage:"
            " UnsafeBox.data_type)"
        )
    ):
        debug_assert(
            box_storage is not None,
            "Attempting to destroy an empty UnsafeBox.",
        )

        box_storage.unsafe_value().unsafe_ptr().unsafe_bitcast[
            T
        ]().unsafe_deinit_pointee()

        box_storage^.deinit_with(
            lambda (var allocation: ThinAllocation[Byte]): dealloc(
                allocation^.unsafe_with_layout(_byte_layout[T]())
            )
        )


def _dummy_destructor(var box: UnsafeBox.data_type):
    """
    Destructor for UnsafeBox storage that holds no allocation.

    Args:
        box: The UnsafeBox.data_type instance to be destroyed.
             It must be `None`.
    """
    with Zone(
        function_name="unsafe_box._dummy_destructor(box: UnsafeBox.data_type)"
    ):
        box^.deinit_assert_empty()


def _copy_initializer[
    T: Copyable
](existing_box: UnsafeBox.data_type, out self_data: UnsafeBox.data_type):
    """
    Copy initializer for the data in the UnsafeBox.

    It creates a new pointer to the data and initializes it with the
    existing data.

    Parameters:
        T: The type of the element stored in the UnsafeBox.

    Args:
        existing_box: The UnsafeBox.data_type instance to be copied.

    Returns:
        A pointer to the newly allocated data.
    """

    with Zone(
        function_name=(
            "unsafe_box._copy_initializer[T: Copyable](existing_box:"
            " UnsafeBox.data_type)"
        )
    ):
        if existing_box is None:
            self_data = None
            return

        comptime if size_of[T]() == 0:
            self_data = None
        else:
            self_data = {alloc(_byte_layout[T]()).into_thin()}
            var self_data_ptr = (
                self_data.unsafe_value().unsafe_ptr().unsafe_bitcast[T]()
            )
            self_data_ptr.unsafe_write(
                copy=existing_box.unsafe_value()
                .unsafe_ptr()
                .unsafe_bitcast[T]()[]
            )


def _dummy_copy_initializer(
    existing_box: UnsafeBox.data_type,
) -> UnsafeBox.data_type:
    """
    No-op copy initializer for the data in the UnsafeBox.

    Returns a dummy pointer.

    Args:
        existing_box: The UnsafeBox instance to be copied.

    Returns:
        None
    """
    with Zone(
        function_name=(
            "unsafe_box._dummy_copy_initializer(existing_box:"
            " UnsafeBox.data_type)"
        )
    ):
        return None


struct UnsafeBox(Copyable, Movable):
    """
    A box that can hold a single value without knowing its type at compile time.

    This is useful for generic programming, where the type of the value
    is not known until runtime.

    Note: This is an unsafe feature. Retrieving the value from the box
    requires knowing the type of the value stored in the box. If the
    wrong type is used, it can lead to undefined behavior.
    """

    comptime data_type = Optional[ThinAllocation[Byte]]
    """The type of the data stored in the box."""

    comptime EltType = Copyable & Deinitable
    """Trait requirements for values that can be stored in the box."""

    var _data: Self.data_type
    """Pointer to the boxed allocation, or None for empty storage.

    Note: `None` does not necessarily mean the box is empty/uninitialized --
    a box holding a zero-sized value also has `_data = None`, since there is
    nothing to allocate for it. Use `_initialized` to distinguish the two.
    """

    var _destructor: def(var self: Self.data_type) thin
    """Type-erased destructor that destroys the value and frees the allocation."""

    var _copy_initializer: def(
        existing_box: Self.data_type
    ) thin -> Self.data_type
    """Type-erased copy initializer for the boxed allocation."""

    var _initialized: Bool
    """Whether the box currently holds a value.

    This is tracked separately from `_data`, because `_data` is `None` both
    for a box that was never given a value (the internal placeholder used
    transiently while swapping in a copy) and for a box validly holding a
    zero-sized value (which has no bytes to allocate).
    """

    def __init__[used_internally: Bool = False](out self):
        """
        Trivial constructor for the UnsafeBox used only internally.

        Parameters:
            used_internally: A flag indicating whether this constructor
                is used internally.

        Constraints:
            `used_internally` must be `True` to use this constructor.
        """
        with Zone(function_name="UnsafeBox.__init__[used_internally: Bool]()"):
            comptime assert (
                used_internally
            ), "This constructor is meant for internal use only."
            self._data = None
            self._destructor = _dummy_destructor
            self._copy_initializer = _dummy_copy_initializer
            self._initialized = False

    def __init__[T: Self.EltType](out self, var data: T):
        """
        Constructor for the UnsafeBox.

        Parameters:
            T: The type of the element stored in the UnsafeBox.

        Args:
            data: The value to be stored in the box.
        """

        with Zone(
            function_name="UnsafeBox.__init__[T: Self.EltType](var data: T)"
        ):
            comptime if size_of[T]() == 0:
                # There are no bytes to allocate. `data` is destroyed
                # automatically once this initializer returns (it is an
                # owned, unmoved local), so no further destructor call is
                # needed later: use the dummy destructor rather than
                # `_destructor[T]`, which assumes a live allocation in
                # `_data`.
                self._data = None
                self._destructor = _dummy_destructor
            else:
                self._data = {alloc(_byte_layout[T]()).into_thin()}
                self._data.unsafe_value().unsafe_ptr().unsafe_bitcast[
                    T
                ]().unsafe_write(data^)
                self._destructor = _destructor[T]

            self._copy_initializer = _copy_initializer[T]
            self._initialized = True

    def __init__(out self, *, deinit move: Self):
        """
        Move constructor for the UnsafeBox.

        Args:
            move: The UnsafeBox instance to be moved from.
        """
        with Zone(function_name="UnsafeBox.__init__(move: Self)"):
            self._data = move._data^
            self._destructor = move._destructor
            self._copy_initializer = move._copy_initializer
            self._initialized = move._initialized

    def __init__(out self, *, copy: Self):
        """
        Copy constructor for the UnsafeBox.

        Args:
            copy: The UnsafeBox instance to be copied from.
        """
        with Zone(function_name="UnsafeBox.__init__(copy: Self)"):
            self = Self.__init__[used_internally=True]()
            self._data^.deinit_assert_empty()
            self._data = copy._copy_initializer(copy._data)
            self._destructor = copy._destructor
            self._copy_initializer = copy._copy_initializer
            self._initialized = copy._initialized

    @always_inline
    def __deinit__(deinit self):
        """
        Destructor for the UnsafeBox.

        It destroys the data stored in the box and frees the memory
        associated with the box.
        """
        with Zone(function_name="UnsafeBox.__del__()"):
            debug_assert(
                self._initialized,
                "Attempting to destroy an empty UnsafeBox.",
            )
            self._destructor(self._data^)

    @always_inline
    def unsafe_get[T: Self.EltType](ref self) -> ref[self._data] T:
        """
        Returns a reference to the data stored in the box.

        Parameters:
            T: The type of the element stored in the UnsafeBox.

        Returns:
            A reference to the data stored in the box.
        """
        with Zone(function_name="UnsafeBox.unsafe_get[T: Self.EltType]()"):
            debug_assert(
                self._initialized,
                (
                    t"Attempting to get `{String(reflect[T].base_name())}` from"
                    t" an empty UnsafeBox."
                ),
            )

            comptime if size_of[T]() == 0:
                # No bytes were ever allocated for a zero-sized `T` --
                # `_data` legitimately stays `None` (see `_initialized`).
                # `self._data.unsafe_value()` would assert in that case, so
                # use the same well-aligned dangling pointer `alloc` returns
                # for zero-sized allocations (see `std.memory.alloc.alloc`)
                # instead: dereferencing it touches no bytes, since `T` is
                # zero-sized.
                comptime target_origin = origin_of(self._data)
                return (
                    Pointer[T, UntrackedOrigin[mut=target_origin.mut]]
                    .unsafe_dangling()
                    .unsafe_origin_cast[target_origin]()[]
                )
            else:
                return (
                    self._data.unsafe_value()
                    .unsafe_ptr()
                    .unsafe_bitcast[T]()
                    .unsafe_origin_cast[origin_of(self._data)]()[]
                )
