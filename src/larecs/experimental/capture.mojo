"""Explicit bindings of host-local values for synchronous host/device kernels."""

from std.builtin.variadics import TypeList
from std.traits import is_trivially_copyable, is_trivially_deinitable
from std.sys import size_of
from max.gpu.host import DeviceContext, DeviceBuffer
from ..resource_adapter import _TransferFrame


# RAW-MLIR[capture-name-equality]: `#kgen.param.identical<a, b>` compares
# two compile-time strings while the kernel body is parsed. Capture names are
# carried as `!kgen.string`, the raw string inside `StringLiteral`.
# Why not Mojo: the type of `capture.get[name]()` must be known to parse the
# kernel body. Mojo 1.3 does not call functions such as string equality there
# and leaves the equality of two differently parameterized `StringLiteral`
# types unresolved. A trait member or reducer parameter that accepts any name
# cannot be typed as `StringLiteral`, because each name is its own type.
# Reevaluate: on every Mojo upgrade. Replace this when
# `StringLiteral[a]() == StringLiteral[b]()` resolves while parsing, or when
# compile-time strings get a single value type usable as a parameter.
comptime _same_name[
    a: __mlir_type.`!kgen.string`, b: __mlir_type.`!kgen.string`
] = Bool(
    __mlir_attr[`#kgen.param.identical<`, a, `, `, b, `> : !kgen.scalar<bool>`]
)
"""Whether two capture name strings are equal."""


trait CaptureSpec:
    """Describes a capture's name, value type, and access convention."""

    # RAW-MLIR[capture-spec-name-string]: see RAW-MLIR[capture-name-equality].
    comptime name_value: __mlir_type.`!kgen.string`
    """The compile-time string of the capture's name, `name.value`."""
    comptime ValueType: Copyable
    """The type of the captured value."""
    comptime writable: Bool
    """Whether the kernel may write the captured value."""


struct ReadCapture[name: StringLiteral, T: Copyable](CaptureSpec):
    """Declares a read-only capture.

    Parameters:
        name: The name the kernel and the call site use for this capture.
        T: The captured value type.
    """

    comptime name_value = Self.name.value
    """The compile-time string of `name`."""
    comptime ValueType = Self.T
    """The type of the captured value, `T`."""
    comptime writable = False
    """False: the kernel reads the value only."""


struct MutCapture[name: StringLiteral, T: Copyable](CaptureSpec):
    """Declares a mutable capture copied back after device execution.

    Parameters:
        name: The name the kernel and the call site use for this capture.
        T: The captured value type.
    """

    comptime name_value = Self.name.value
    """The compile-time string of `name`."""
    comptime ValueType = Self.T
    """The type of the captured value, `T`."""
    comptime writable = True
    """True: the kernel may write the value."""


@fieldwise_init
struct Captures[*Specs: CaptureSpec](Sized):
    """Capture declarations; names are unique and value types may repeat.

    Declaration order has no effect on which value a name reads.

    Parameters:
        Specs: ReadCapture or MutCapture declarations.

    Constraints:
        Every declared name must be unique. A repeated name is reported when the
        kernel runs or its body needs the type of that name.
    """

    def __len__(self) -> Int:
        """Returns the number of declared captures.

        Returns:
            The capture count.
        """
        return len(Self.Specs)


@fieldwise_init
struct UndeclaredCaptureName[name: StringLiteral](CaptureSpec, Copyable):
    """`name` does not refer to any declared capture.

    Declare it with a `ReadCapture` or `MutCapture` in the `captures` of the
    `KernelContext`, or access a declared name. The compiler reports this type
    in place of the missing declaration.

    Parameters:
        name: The name that has no declaration.
    """

    comptime name_value = Self.name.value
    """The compile-time string of `name`."""
    comptime ValueType = Self
    """The stand-in itself, so a type error spells out the name."""
    comptime writable = True
    """True, so a write reports the type instead of immutability."""


@fieldwise_init
struct DuplicateCaptureName[name: StringLiteral](CaptureSpec, Copyable):
    """`name` is declared twice; each capture needs a unique name.

    Rename one of the `ReadCapture` or `MutCapture` declarations in the
    `captures` of the `KernelContext`. The compiler reports this type in place
    of the ambiguous declaration.

    Parameters:
        name: The name that is declared more than once.
    """

    comptime name_value = Self.name.value
    """The compile-time string of `name`."""
    comptime ValueType = Self
    """The stand-in itself, so a type error spells out the name."""
    comptime writable = True
    """True, so a write reports the type instead of immutability."""


# RAW-MLIR[capture-name-count]: see RAW-MLIR[capture-name-equality].
comptime _count_name[
    name: __mlir_type.`!kgen.string`, Prev: Int, Spec: CaptureSpec
] = Prev + (1 if _same_name[Spec.name_value, name] else 0)
"""Reducer counting the declarations named `name`, starting at 0.

Parameters:
    name: The compile-time string of the name to count.
    Prev: The count so far.
    Spec: The next declaration.
"""


# RAW-MLIR[capture-name-slot-search]: see RAW-MLIR[capture-name-equality].
comptime _find_slot[
    name: __mlir_type.`!kgen.string`, Prev: Int, Spec: CaptureSpec
] = Prev if Prev >= 0 else (
    -Prev - 1 if _same_name[Spec.name_value, name] else Prev - 1
)
"""Reducer finding the slot of the first declaration named `name`.

Start the reduction at -1. A negative accumulator counts the declarations that
did not match; the first match replaces it by its slot. A negative result means
no declaration has the name.

Parameters:
    name: The compile-time string of the name to find.
    Prev: The reduction so far.
    Spec: The next declaration.
"""


trait CaptureBindingType(Copyable):
    """A host borrow retained throughout a synchronous kernel invocation."""

    # RAW-MLIR[capture-binding-name-string]:
    # see RAW-MLIR[capture-name-equality].
    comptime name_value: __mlir_type.`!kgen.string`
    """The compile-time string of the bound capture's name, `name.value`."""
    comptime ValueType: Copyable
    """The type of the bound value."""
    comptime writable: Bool
    """Whether the binding lends the value mutably."""

    def _address(self) -> Int:
        """Returns the borrowed address for internal transfer operations.

        Returns:
            The host value's address.
        """
        ...


@fieldwise_init
struct CaptureBinding[
    mut: Bool,
    //,
    name: StringLiteral,
    T: Copyable,
    origin: Origin[mut=mut],
](CaptureBindingType):
    """Borrows one host value until the binding's last use.

    Parameters:
        mut: Whether the binding permits mutation and copy-back.
        name: The name of the capture the value is bound to.
        T: The captured value type.
        origin: The borrowed host value's origin.
    """

    comptime name_value = Self.name.value
    """The compile-time string of `name`."""
    comptime ValueType = Self.T
    """The type of the bound value, `T`."""
    comptime writable = Self.mut
    """Whether the binding lends the value mutably, `mut`."""
    var _pointer: Pointer[Self.T, Self.origin]

    def _address(self) -> Int:
        """Returns the borrowed address for internal transfer operations.

        Returns:
            The host value's address.
        """
        return Int(self._pointer)


def read_capture[
    name: StringLiteral, T: Copyable, origin: ImmOrigin
](ref[origin] value: T) -> CaptureBinding[name, T, origin]:
    """Binds a host-local value for read-only kernel access.

    Parameters:
        name: The name of the capture declared by the kernel.
        T: The captured value type.
        origin: The inferred borrow origin of the host-local value.

    Args:
        value: The value to borrow and upload on device execution.

    Returns:
        A read-only binding borrowing value.
    """
    return {Pointer(to=value)}


def mut_capture[
    name: StringLiteral, T: Copyable, origin: MutOrigin
](ref[origin] value: T) -> CaptureBinding[name, T, origin]:
    """Binds a host-local value for kernel mutation and device copy-back.

    Parameters:
        name: The name of the capture declared by the kernel.
        T: The captured value type.
        origin: The inferred borrow origin of the host-local value.

    Args:
        value: The value to borrow, upload, and overwrite after device execution.

    Returns:
        A mutable binding borrowing value.
    """
    return {Pointer(to=value)}


trait _CaptureSlot(Copyable, Defaultable, Deinitable):
    """Operations on a capture pointer whose value type is not named.

    Generic code cannot name the element type of a tuple built from the
    declarations, so it reaches the pointers through this trait.
    """

    def point_to(mut self, address: Pointer[UInt8, MutUntrackedOrigin]):
        """Replaces the pointer.

        Args:
            address: The first byte of an initialized value of the slot's type.
        """
        ...

    def address(self) -> Pointer[UInt8, MutUntrackedOrigin]:
        """Returns the first byte of the captured value.

        Returns:
            The value's address, for raw transfers and typed access.
        """
        ...


struct _CapturePointer[T: Copyable](
    ImplicitlyCopyable, TrivialRegisterPassable, _CaptureSlot
):
    """Points to one captured value.

    Parameters:
        T: The captured value type.
    """

    var data: Pointer[Self.T, MutUntrackedOrigin]
    """The caller's local, or its uploaded copy in device memory."""

    @always_inline
    def __init__(out self):
        """Creates a dangling pointer, to be replaced before the first read."""
        self.data = Pointer[Self.T, MutUntrackedOrigin].unsafe_dangling()

    @always_inline
    def point_to(mut self, address: Pointer[UInt8, MutUntrackedOrigin]):
        """Replaces the pointer.

        Args:
            address: The first byte of an initialized value of type `T`.
        """
        self.data = address.unsafe_bitcast[Self.T]()

    @always_inline
    def address(self) -> Pointer[UInt8, MutUntrackedOrigin]:
        """Returns the first byte of the captured value.

        Returns:
            The value's address, for raw transfers and typed access.
        """
        return self.data.unsafe_bitcast[UInt8]()


@fieldwise_init
struct CaptureAccessor[captures: Captures](Movable):
    """Typed access to the local values bound for one kernel invocation.

    Holds one typed pointer per declared capture. The pointers are tuple
    elements, so Mojo gives each capture its own origin within an accessor.
    References returned by `get` borrow from these elements. An accessor
    cannot be copied, because references from two copies would not be
    recognized as aliasing.

    Parameters:
        captures: The capture declarations.
    """

    comptime _Pointer[i: Int]: _CaptureSlot = _CapturePointer[
        Self.captures.Specs[i].ValueType
    ]
    """The pointer type of the capture declared at a position."""

    comptime _Pointers = Tuple[
        *TypeList.Tabulate[
            Trait=_CaptureSlot, len(Self.captures), Self._Pointer[_]
        ]()
    ]
    """One typed pointer per declared capture, in declaration order."""

    var _pointers: Self._Pointers
    """The pointers that capture references borrow from."""

    comptime _slot[name: StringLiteral] = TypeList[
        Self.captures.Specs.values
    ]().reduce[-1, _find_slot[name.value, _, _]]
    """The slot of the declaration named `name`, negative if undeclared.

    Parameters:
        name: The name to find.
    """

    comptime _matches[name: StringLiteral] = TypeList[
        Self.captures.Specs.values
    ]().reduce[0, _count_name[name.value, _, _]]
    """The number of declarations named `name`.

    Parameters:
        name: The name to count.
    """

    comptime _StandIn[name: StringLiteral] = DuplicateCaptureName[
        name
    ] if Self._matches[name] > 1 else UndeclaredCaptureName[name]
    """The type reported for a name without exactly one declaration.

    Parameters:
        name: The undeclared or repeated name.
    """

    comptime _Spec[name: StringLiteral] = Self.captures.Specs[
        Self._slot[name]
    ] if Self._matches[name] == 1 else Self._StandIn[name]
    """The only declaration named `name`, or a stand-in naming the mistake.

    Parameters:
        name: The name to find.
    """

    comptime _CaptureOrigin[parent: Origin, name: StringLiteral] = type_of(
        Pointer[
            NoneType,
            origin_of(
                Pointer[Self, parent](unsafe_from_address=1)[]._pointers[
                    Self._slot[name]
                ]
            ),
        ](unsafe_from_address=1).unsafe_mut_cast[Self._Spec[name].writable]()
    ).origin
    """The origin of the pointer to capture `name` in an accessor whose origin
    is `parent`, mutable if the capture is declared mutable.

    Parameters:
        parent: The origin of the accessor.
        name: The name of a declared capture.
    """

    def get[
        name: StringLiteral
    ](self) -> ref[Self._CaptureOrigin[origin_of(self), name]] Self._Spec[
        name
    ].ValueType:
        """Borrows a capture by its declared name.

        Parameters:
            name: The name of a declared capture.

        Returns:
            An immutable or mutable reference according to the declaration.
            Its origin is specific to the capture, so different captures can
            be borrowed mutably together and one capture cannot be borrowed
            mutably twice. The reference must not escape the kernel invocation.

        Constraints:
            Name must identify exactly one declared capture.
        """
        comptime index = Self._slot[name]
        # Build the typed pointer before the asserts below: once they hold,
        # the compiler folds `_Spec[name]` to the declaration, which no longer
        # matches the unfolded `_Spec[name]` in the return type. Clamp the
        # index so an undeclared name reaches its assert instead of failing
        # the tuple's index constraint.
        var value = (
            self._pointers[index if index >= 0 else 0]
            .address()
            .unsafe_bitcast[Self._Spec[name].ValueType]()
            .unsafe_mut_cast[Self._Spec[name].writable]()
            .unsafe_origin_cast[Self._CaptureOrigin[origin_of(self), name]]()
        )
        comptime assert index >= 0, "Undeclared capture '" + name + "'"
        comptime assert Self._matches[name] == 1, (
            "Duplicate capture name '" + name + "'"
        )
        return value[]


# RAW-MLIR[capture-binding-index]: see RAW-MLIR[capture-name-equality].
def _binding_index[
    name: __mlir_type.`!kgen.string`, *Bindings: CaptureBindingType
]() -> Int:
    """Finds the binding of a capture name.

    Parameters:
        name: The compile-time string of the capture's name.
        Bindings: The supplied host binding types.

    Returns:
        The index of the binding for name, or -1 if none is supplied.
    """
    comptime for i in range(len(Bindings)):
        comptime if _same_name[Bindings[i].name_value, name]:
            return i
    return -1


def _bind_captures[
    captures: Captures, *Bindings: CaptureBindingType
](*bindings: *Bindings) -> CaptureAccessor[captures]:
    """Matches host bindings to declarations by name and builds an accessor.

    Parameters:
        captures: The kernel's declared captures.
        Bindings: The supplied host binding types.

    Args:
        bindings: Borrows of the host-local values, in any order.

    Returns:
        An accessor retaining the bindings' addresses for this invocation.

    Constraints:
        Declared names must be unique, each declared capture must have exactly
        one binding of the same name, and no other name may be bound. Value
        types and mutability must match the declarations.
    """
    comptime for i in range(len(captures)):
        comptime for j in range(i):
            comptime assert not _same_name[
                captures.Specs[i].name_value, captures.Specs[j].name_value
            ], (
                "Duplicate capture name '"
                + StringLiteral[captures.Specs[i].name_value]()
                + "'"
            )
    comptime for i in range(len(Bindings)):
        comptime assert (
            TypeList[captures.Specs.values]().reduce[
                -1, _find_slot[Bindings[i].name_value, _, _]
            ]
            >= 0
        ), (
            "Binding for undeclared capture '"
            + StringLiteral[Bindings[i].name_value]()
            + "'"
        )
        comptime for j in range(i):
            comptime assert not _same_name[
                Bindings[i].name_value, Bindings[j].name_value
            ], (
                "Capture '"
                + StringLiteral[Bindings[i].name_value]()
                + "' is bound more than once"
            )
    var pointers = CaptureAccessor[captures]._Pointers()
    comptime for i in range(len(captures)):
        comptime Spec = captures.Specs[i]
        comptime name = StringLiteral[Spec.name_value]()
        comptime j = _binding_index[Spec.name_value, *Bindings]()
        comptime assert j >= 0, "Capture '" + name + "' has no binding"
        comptime assert Bindings[j].ValueType == Spec.ValueType, (
            "Capture type mismatch for '" + name + "'"
        )
        comptime assert Bindings[j].writable == Spec.writable, (
            "Capture mutability mismatch for '" + name + "'"
        )
        pointers[i].point_to(
            Pointer[UInt8, MutUntrackedOrigin](
                unsafe_from_address=bindings[j]._address()
            )
        )
    return {pointers^}


struct DeviceCaptureStorage[captures: Captures]:
    """Owns uploaded capture values until execution and copy-back finish.

    Parameters:
        captures: The kernel's declared captures.
    """

    var _buffers: Array[Optional[DeviceBuffer[DType.uint8]], len(Self.captures)]

    def __init__(out self):
        """Creates empty capture ownership without queueing work."""
        self._buffers = {fill = None}

    def prepare(
        mut self,
        device: DeviceContext[],
        host: CaptureAccessor[Self.captures],
        mut frame: _TransferFrame,
    ) raises:
        """Uploads each bound host value into its own device allocation.

        Args:
            device: The device queue used for the kernel invocation.
            host: Addresses of the borrowed host-local values.
            frame: Native staging owner for synchronous execution.

        Raises:
            Error: If allocating or uploading a capture fails.

        Constraints:
            Device captures must be trivially copyable and trivially deletable.
            Values must not contain pointers to host-only memory.
        """
        comptime for i in range(len(Self.captures)):
            comptime T = Self.captures.Specs[i].ValueType
            comptime assert (
                is_trivially_copyable[T] and is_trivially_deinitable[T]
            ), (
                "Device captures require plain values without owned heap"
                " allocations"
            )
            self._buffers[i] = device.enqueue_create_buffer[DType.uint8](
                max(1, size_of[T]())
            )
            comptime if size_of[T]() > 0:
                frame.upload(
                    self._buffers[i].unsafe_value(),
                    host._pointers[i].address().unsafe_mut_cast[False](),
                )

    def copy_back(
        self, host: CaptureAccessor[Self.captures], mut frame: _TransferFrame
    ) raises:
        """Queues downloads of mutable captures to their original host locals.

        Args:
            host: Addresses retained by the invocation's host bindings.
            frame: Stages downloads for publication after synchronization.

        Raises:
            Error: If enqueueing a download fails.
        """
        comptime for i in range(len(Self.captures)):
            comptime if Self.captures.Specs[i].writable and size_of[
                Self.captures.Specs[i].ValueType
            ]() > 0:
                frame.download(
                    self._buffers[i].unsafe_value(), host._pointers[i].address()
                )
