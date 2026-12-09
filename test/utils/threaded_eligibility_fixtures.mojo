"""Shared types for threaded compile contracts.

Adapted resources for these contracts come from `resource_access_fixtures`.
"""

from std.utils import StaticTuple
from larecs import ResourceType, PlainValue


@fieldwise_init
struct Owner(Copyable, Movable):
    var data: List[Int32]


@fieldwise_init
struct Indirect(Copyable, Movable):
    var pointer: Pointer[Int32, ImmUntrackedOrigin]


@fieldwise_init
struct Undeclared(Copyable, Movable):
    var values: StaticTuple[Float32, 4]


@fieldwise_init
struct Nontrivial(PlainValue, ResourceType):
    """A numeric resource with a custom copy initializer."""

    var value: Int32

    def __init__(out self, *, copy: Self):
        """Copy the value with the user-defined adjustment.

        Args:
            copy: Source resource.
        """
        self.value = copy.value + 1
