"""Per-type origins for type-erased storage.

Larecs stores components and resources in type-erased memory, so the borrow
checker cannot tell which type a reference belongs to. `DisjointOrigins`
supplies one zero-sized slot per type in a tuple. Mojo gives each tuple element
its own origin, so references branded with different slots may be borrowed
mutably together, while two mutable borrows of one slot are rejected.

References use the slot's interior origin, so a `mut self` call on the value
that owns the slots invalidates them. Mojo 1.3 does not check an immutable
borrow against a mutable borrow of the same slot.
"""

from std.builtin.variadics import TypeList


struct _OriginSlot(Copyable, Defaultable, Deinitable, Movable):
    """Zero-sized tuple element whose origin brands one type's references."""

    def __init__(out self):
        """Creates the slot."""
        pass


comptime _SlotTrait = Copyable & Defaultable & Deinitable
"""Requirements of the tuple elements, so the tuple is copyable and default
constructible."""


struct DisjointOrigins[count: Int](Copyable, Defaultable, Deinitable, Movable):
    """Zero-sized origins, one per slot, that name disjoint storage regions.

    The owner keeps an instance as a field. References into the owner's
    type-erased storage are branded with `ValueOrigin`, derived from the
    origin of that field, so the borrow checker treats references of different
    types as disjoint and references of one type as aliasing.

    The owner maps each type to a slot, for example by its component ID.

    Parameters:
        count: The number of slots.
    """

    comptime _Slot[id: Int]: _SlotTrait = _OriginSlot
    comptime _Slots = TypeList.Tabulate[
        Trait=_SlotTrait, Self.count, Self._Slot[id=_]
    ]()

    comptime SlotOrigin[parent: Origin, id: Int] = origin_of(
        Pointer[Self, parent](unsafe_from_address=1)[]._slots[id]
    )
    """Origin of slot `id` in an instance whose origin is `parent`.

    Pass the origin of the `DisjointOrigins` field itself, or of a value that
    stands for it, such as a kernel context. Values that share `parent` share
    their slot origins.

    Accessor values whose type carries a mutable `parent` use this origin
    rather than `ValueOrigin`: passing such a value to any call counts as a
    possible mutation of `parent`, which would invalidate every interior
    reference obtained before the call.
    """

    comptime ValueOrigin[parent: Origin, id: Int] = Self.SlotOrigin[
        parent, id
    ]._get_owned_interior["value"]
    """Interior origin of the values branded with slot `id`.

    A `mut self` call on the owner of `parent` invalidates references with
    this origin. Use it for references returned by the owner's own `ref self`
    methods.
    """

    var _slots: Tuple[*Self._Slots]
    """One zero-sized slot per type."""

    def __init__(out self):
        """Creates the slots."""
        self._slots = Tuple[*Self._Slots]()
