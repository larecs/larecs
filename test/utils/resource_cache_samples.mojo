"""Shared sample types and upload check for resource-cache compile fixtures."""

from larecs import ResourceDeviceCache
from std.memory import (
    is_trivially_copyable,
    is_trivially_deletable,
    is_trivially_movable,
)


@fieldwise_init
struct PlainSample(ImplicitlyCopyable):
    """Pointer-free sample used as the positive control."""

    var x: Float32
    var y: Float32


@fieldwise_init
struct SampleWithCopy(Copyable):
    var value: Int32

    def __init__(out self, *, copy: Self):
        """Copies the sample with an adjustment.

        Args:
            copy: Source sample.
        """
        self.value = copy.value + 1


@fieldwise_init
struct SampleWithDestructor(Copyable):
    var value: Int32

    def __deinit__(deinit self):
        """Prints the sample value at destruction."""
        print(self.value)


def check_sample[Sample: Copyable & Deinitable]() raises:
    """Instantiates the cache's upload constraint for a sample type.

    Parameters:
        Sample: Element type of the uploaded span.

    Raises:
        Error: If device context creation or upload fails.
    """
    from max.gpu.host import DeviceContext

    comptime assert not is_trivially_copyable[SampleWithCopy]()
    comptime assert is_trivially_movable[SampleWithCopy]()
    comptime assert is_trivially_deletable[SampleWithCopy]()
    comptime assert is_trivially_copyable[SampleWithDestructor]()
    comptime assert is_trivially_movable[SampleWithDestructor]()
    comptime assert not is_trivially_deletable[SampleWithDestructor]()

    var cache = ResourceDeviceCache(DeviceContext())
    var samples = List[Sample]()
    _ = cache.upload(0, Span(samples))
