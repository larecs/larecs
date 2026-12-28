"""Shared fixtures and helpers for Larecs tests and benchmarks."""

from std.random import random

from tracy import Zone

from .component import ComponentManager, ComponentType
from .bitmask import BitMask
from .world import World
from .device_storage import DeviceComponentStorage
from .resource import ResourceStorage
from .resource_adapter import _TransferFrame


def is_mutable[
    mut: Bool, //, T: AnyType, origin: Origin[mut=mut]
](ref[origin] val: T) -> Bool:
    """Check if the value is mutable.

    Parameters:
        mut: Whether the value is mutable.
        T: The type of the value.
        origin: The origin of the value.

    Args:
        val: The value to check.

    Returns:
        True if the value has a mutable origin, False otherwise.
    """
    with Zone(
        function_name=(
            "test_utils.is_mutable[mut: Bool, //, T: AnyType, origin:"
            " Origin[mut=mut]](ref[origin] val: T) -> Bool"
        )
    ):
        return mut


def get_random_bitmask_list(
    count: Int,
    range_start: Int = 0,
    range_end: Int = 1000,
    out list: List[BitMask],
):
    """Creates a list of random bitmasks.

    Args:
        count: The number of bitmasks to create.
        range_start: The inclusive lower bound for the generated `Int`.
        range_end: The exclusive upper bound for the generated `Int`.

    Returns:
        The generated list of bitmasks.
        Result is undefined if either condition is violated:
            - `count` must be non-negative.
            - `range_start` must be non-negative.
            - `range_end` must be at most 2^64.
            - `range_start` must be less than `range_end`.
    """
    with Zone(
        function_name=(
            "test_utils.get_random_bitmask_list(count: Int, range_start: Int"
            " = 0, range_end: Int = 1000, out list: List[BitMask])"
        )
    ):
        debug_assert(range_start >= 0, "range_start must be non-negative")
        debug_assert(range_end <= 2**64, "range_end must be at most 2^64")
        debug_assert(
            range_start < range_end, "range_start must be less than range_end"
        )
        debug_assert(count >= 0, "count must be non-negative")

        list = List[BitMask]()
        list.reserve(count)
        for _ in range(count):
            var bytes = Array[Scalar[DType.int], BitMask.total_bytes // 4](
                uninitialized=True
            )
            random.randint(bytes.unsafe_ptr(), 4, range_start, range_end)
            list.append(
                BitMask(
                    bytes=bytes.unsafe_ptr().unsafe_bitcast[
                        BitMask.BytesType
                    ]()[]
                )
            )


@always_inline
def get_random_bitmask() -> BitMask:
    """Create a random bitmask.

    Returns:
        A bitmask with each bit set independently at random.
    """
    with Zone(function_name="test_utils.get_random_bitmask() -> BitMask"):
        var mask = BitMask()
        for i in range(BitMask.total_bits):
            if random.random_float64() < 0.5:
                mask.set[True](i)
        return mask


@fieldwise_init
struct Position(ComponentType & ImplicitlyCopyable):
    """A position component used by tests."""

    var x: Float64
    """The horizontal position coordinate."""

    var y: Float64
    """The vertical position coordinate."""


@fieldwise_init
struct Velocity(ComponentType & ImplicitlyCopyable):
    """A velocity component used by tests."""

    var dx: Float64
    """The horizontal velocity component."""

    var dy: Float64
    """The vertical velocity component."""


@fieldwise_init
struct LargerComponent(ComponentType & ImplicitlyCopyable):
    """A larger three-field component used by tests."""

    var x: Float64
    """The first component value."""

    var y: Float64
    """The second component value."""

    var z: Float64
    """The third component value."""


@fieldwise_init
struct FlexibleComponent[i: Int](ComponentType & ImplicitlyCopyable):
    """A parameterized component used to build larger test worlds.

    Parameters:
        i: The compile-time component variant index.
    """

    var x: Float64
    """The Float64 test value."""

    var y: Float32
    """The Float32 test value."""


comptime SmallWorld = World[
    LargerComponent,
    Position,
    Velocity,
    FlexibleComponent[0],
    FlexibleComponent[1],
    FlexibleComponent[2],
    FlexibleComponent[3],
    FlexibleComponent[4],
    FlexibleComponent[5],
    FlexibleComponent[6],
    FlexibleComponent[7],
    FlexibleComponent[8],
    FlexibleComponent[9],
    FlexibleComponent[10],
]
"""A compact world type used by most ECS tests."""

comptime FullWorld = World[
    LargerComponent,
    Position,
    Velocity,
    FlexibleComponent[0],
    FlexibleComponent[1],
    FlexibleComponent[2],
    FlexibleComponent[3],
    FlexibleComponent[4],
    FlexibleComponent[5],
    FlexibleComponent[6],
    FlexibleComponent[7],
    FlexibleComponent[8],
    FlexibleComponent[9],
    FlexibleComponent[10],
    FlexibleComponent[11],
    FlexibleComponent[12],
    FlexibleComponent[13],
    FlexibleComponent[14],
    FlexibleComponent[15],
    FlexibleComponent[16],
    FlexibleComponent[17],
    FlexibleComponent[18],
    FlexibleComponent[19],
    FlexibleComponent[20],
    FlexibleComponent[21],
    FlexibleComponent[22],
    FlexibleComponent[23],
    FlexibleComponent[24],
    FlexibleComponent[25],
    FlexibleComponent[26],
    FlexibleComponent[27],
    FlexibleComponent[28],
    FlexibleComponent[29],
    FlexibleComponent[30],
    FlexibleComponent[31],
    FlexibleComponent[32],
    FlexibleComponent[33],
    FlexibleComponent[34],
    FlexibleComponent[35],
    FlexibleComponent[36],
    FlexibleComponent[37],
    FlexibleComponent[38],
    FlexibleComponent[39],
    FlexibleComponent[40],
    FlexibleComponent[41],
    FlexibleComponent[42],
    FlexibleComponent[43],
    FlexibleComponent[44],
    FlexibleComponent[45],
    FlexibleComponent[46],
    FlexibleComponent[47],
    FlexibleComponent[48],
    FlexibleComponent[49],
    FlexibleComponent[50],
    FlexibleComponent[51],
    FlexibleComponent[52],
    FlexibleComponent[53],
    FlexibleComponent[54],
    FlexibleComponent[55],
    FlexibleComponent[56],
    FlexibleComponent[57],
    FlexibleComponent[58],
    FlexibleComponent[59],
    FlexibleComponent[60],
    FlexibleComponent[61],
    FlexibleComponent[62],
    FlexibleComponent[63],
    FlexibleComponent[64],
    FlexibleComponent[65],
    FlexibleComponent[66],
    FlexibleComponent[67],
    FlexibleComponent[68],
    FlexibleComponent[69],
    FlexibleComponent[70],
    FlexibleComponent[71],
    FlexibleComponent[72],
    FlexibleComponent[73],
    FlexibleComponent[74],
    FlexibleComponent[75],
    FlexibleComponent[76],
    FlexibleComponent[77],
    FlexibleComponent[78],
    FlexibleComponent[79],
    FlexibleComponent[80],
    FlexibleComponent[81],
    FlexibleComponent[82],
    FlexibleComponent[83],
    FlexibleComponent[84],
    FlexibleComponent[85],
    FlexibleComponent[86],
    FlexibleComponent[87],
    FlexibleComponent[88],
    FlexibleComponent[89],
    FlexibleComponent[90],
    FlexibleComponent[91],
    FlexibleComponent[92],
    FlexibleComponent[93],
    FlexibleComponent[94],
    FlexibleComponent[95],
    FlexibleComponent[96],
    FlexibleComponent[97],
    FlexibleComponent[98],
    FlexibleComponent[99],
    FlexibleComponent[100],
    FlexibleComponent[101],
    FlexibleComponent[102],
    FlexibleComponent[103],
    FlexibleComponent[104],
    FlexibleComponent[105],
    FlexibleComponent[106],
    FlexibleComponent[107],
    FlexibleComponent[108],
    FlexibleComponent[109],
    FlexibleComponent[110],
    FlexibleComponent[111],
    FlexibleComponent[112],
    FlexibleComponent[113],
    FlexibleComponent[114],
    FlexibleComponent[115],
    FlexibleComponent[116],
    FlexibleComponent[117],
    FlexibleComponent[118],
    FlexibleComponent[119],
    FlexibleComponent[120],
    FlexibleComponent[121],
    FlexibleComponent[122],
    FlexibleComponent[123],
    FlexibleComponent[124],
    FlexibleComponent[125],
    FlexibleComponent[126],
    FlexibleComponent[127],
    FlexibleComponent[128],
    FlexibleComponent[129],
    FlexibleComponent[130],
    FlexibleComponent[131],
    FlexibleComponent[132],
    FlexibleComponent[133],
    FlexibleComponent[134],
    FlexibleComponent[135],
    FlexibleComponent[136],
    FlexibleComponent[137],
    FlexibleComponent[138],
    FlexibleComponent[139],
    FlexibleComponent[140],
    FlexibleComponent[141],
    FlexibleComponent[142],
    FlexibleComponent[143],
    FlexibleComponent[144],
    FlexibleComponent[145],
    FlexibleComponent[146],
    FlexibleComponent[147],
    FlexibleComponent[148],
    FlexibleComponent[149],
    FlexibleComponent[150],
    FlexibleComponent[151],
    FlexibleComponent[152],
    FlexibleComponent[153],
    FlexibleComponent[154],
    FlexibleComponent[155],
    FlexibleComponent[156],
    FlexibleComponent[157],
    FlexibleComponent[158],
    FlexibleComponent[159],
    FlexibleComponent[160],
    FlexibleComponent[161],
    FlexibleComponent[162],
    FlexibleComponent[163],
    FlexibleComponent[164],
    FlexibleComponent[165],
    FlexibleComponent[166],
    FlexibleComponent[167],
    FlexibleComponent[168],
    FlexibleComponent[169],
    FlexibleComponent[170],
    FlexibleComponent[171],
    FlexibleComponent[172],
    FlexibleComponent[173],
    FlexibleComponent[174],
    FlexibleComponent[175],
    FlexibleComponent[176],
    FlexibleComponent[177],
    FlexibleComponent[178],
    FlexibleComponent[179],
    FlexibleComponent[180],
    FlexibleComponent[181],
    FlexibleComponent[182],
    FlexibleComponent[183],
    FlexibleComponent[184],
    FlexibleComponent[185],
    FlexibleComponent[186],
    FlexibleComponent[187],
    FlexibleComponent[188],
    FlexibleComponent[189],
    FlexibleComponent[190],
    FlexibleComponent[191],
    FlexibleComponent[192],
    FlexibleComponent[193],
    FlexibleComponent[194],
    FlexibleComponent[195],
    FlexibleComponent[196],
    FlexibleComponent[197],
    FlexibleComponent[198],
    FlexibleComponent[199],
    FlexibleComponent[200],
    FlexibleComponent[201],
    FlexibleComponent[202],
    FlexibleComponent[203],
    FlexibleComponent[204],
    FlexibleComponent[205],
    FlexibleComponent[206],
    FlexibleComponent[207],
    FlexibleComponent[208],
    FlexibleComponent[209],
    FlexibleComponent[210],
    FlexibleComponent[211],
    FlexibleComponent[212],
    FlexibleComponent[213],
    FlexibleComponent[214],
    FlexibleComponent[215],
    FlexibleComponent[216],
    FlexibleComponent[217],
    FlexibleComponent[218],
    FlexibleComponent[219],
    FlexibleComponent[220],
    FlexibleComponent[221],
    FlexibleComponent[222],
    FlexibleComponent[223],
    FlexibleComponent[224],
    FlexibleComponent[225],
    FlexibleComponent[226],
    FlexibleComponent[227],
    FlexibleComponent[228],
    FlexibleComponent[229],
    FlexibleComponent[230],
    FlexibleComponent[231],
    FlexibleComponent[232],
    FlexibleComponent[233],
    FlexibleComponent[234],
    FlexibleComponent[235],
    FlexibleComponent[236],
    FlexibleComponent[237],
    FlexibleComponent[238],
    FlexibleComponent[239],
    FlexibleComponent[240],
    FlexibleComponent[241],
    FlexibleComponent[242],
    FlexibleComponent[243],
    FlexibleComponent[244],
    FlexibleComponent[245],
    FlexibleComponent[246],
    FlexibleComponent[247],
    FlexibleComponent[248],
    FlexibleComponent[249],
    FlexibleComponent[250],
    FlexibleComponent[251],
    FlexibleComponent[252],
]
"""A large world type used to test many component registrations."""


def upload[
    T: ComponentType, *Ts: ComponentType
](
    mut storage: DeviceComponentStorage[*Ts],
    data: List[T],
    *,
    offset: Int = 0,
) raises:
    """Uploads rows through the staged transfer that device runs use.

    Parameters:
        T: The component type of the column.
        Ts: The component types of the storage.

    Args:
        storage: The storage to upload into.
        data: The rows to upload.
        offset: The first destination row.

    Raises:
        Error: If the upload is rejected or fails.
    """
    var frame = _TransferFrame(storage._device_context)
    storage.stage_from_host[T](frame, Span(data), offset=offset)


def download[
    T: ComponentType, *Ts: ComponentType
](storage: DeviceComponentStorage[*Ts], *, offset: Int = 0) raises -> List[T]:
    """Downloads the valid rows of a column from `offset` onward.

    Parameters:
        T: The component type of the column.
        Ts: The component types of the storage.

    Args:
        storage: The storage to download from.
        offset: The first row to download.

    Raises:
        Error: If the download is rejected or fails.

    Returns:
        The downloaded rows.
    """
    comptime id = ComponentManager[*Ts].get_id[T]()
    var data = List[T](unsafe_uninit_length=storage._lengths[id] - offset)
    var frame = _TransferFrame(storage._device_context)
    storage.stage_to_host[T](
        frame,
        data.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](),
        offset=offset,
    )
    storage.synchronize()
    frame.publish()
    return data^


def stage_download[
    T: ComponentType, *Ts: ComponentType
](
    storage: DeviceComponentStorage[*Ts],
    mut target: List[T],
    *,
    offset: Int = 0,
    length: Int = -1,
) raises:
    """Stages one download without publishing it, to check range validation.

    Parameters:
        T: The component type of the column.
        Ts: The component types of the storage.

    Args:
        storage: The storage to download from.
        target: The rows the download would be published to.
        offset: The first row to download.
        length: The row count, or -1 for the remaining column.

    Raises:
        Error: If the range is rejected or the transfer fails.
    """
    var frame = _TransferFrame(storage._device_context)
    storage.stage_to_host[T](
        frame,
        target.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](),
        offset=offset,
        length=length,
    )
    storage.synchronize()
