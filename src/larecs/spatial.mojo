"""Grid and Morton-key helpers for spatial row layout policies."""

from std.math import floor, isfinite


def grid_cell(position: Float64, cell_size: Float64) raises -> Int:
    """Maps a finite coordinate to a signed 21-bit cell using floor.

    Args:
        position: Coordinate relative to the application's grid origin.
        cell_size: Finite, strictly positive cell width.

    Raises:
        Error: If either input is invalid or the cell is outside
            -1048576 through 1048575 (inclusive). Coordinates are never clamped
            or wrapped.

    Returns:
        The cell coordinate, including floor-based negative coordinates.
    """
    if not isfinite(position) or not isfinite(cell_size) or cell_size <= 0:
        raise Error(
            "Grid coordinates require finite inputs and positive cell size"
        )
    var cell = floor(position / cell_size)
    if not isfinite(cell) or cell < -1048576 or cell >= 1048576:
        raise Error("Grid cell is outside the signed 21-bit coordinate range")
    return Int(cell)


def morton_key_3d(x: Int, y: Int, z: Int = 0) raises -> UInt64:
    """Encodes signed 21-bit cells in a collision-free 63-bit Morton key.

    Each axis is biased by 1048576, then interleaved x/y/z from low bits
    upward. Use z=0 for a planar grid. Key adjacency does not imply spatial
    neighborhood; exact neighbor queries need a separate spatial index.

    Args:
        x: X cell in -1048576 through 1048575 (inclusive).
        y: Y cell in -1048576 through 1048575 (inclusive).
        z: Z cell in -1048576 through 1048575 (inclusive), defaulting to zero.

    Raises:
        Error: If any coordinate is outside the supported range.

    Returns:
        An injective key ordered by the biased Morton encoding.
    """
    if (
        x < -1048576
        or x >= 1048576
        or y < -1048576
        or y >= 1048576
        or z < -1048576
        or z >= 1048576
    ):
        raise Error("Morton cell is outside the signed 21-bit coordinate range")
    var bx = UInt64(x + 1048576)
    var by = UInt64(y + 1048576)
    var bz = UInt64(z + 1048576)
    var key = UInt64(0)
    for bit in range(21):
        key |= ((bx >> UInt64(bit)) & 1) << UInt64(3 * bit)
        key |= ((by >> UInt64(bit)) & 1) << UInt64(3 * bit + 1)
        key |= ((bz >> UInt64(bit)) & 1) << UInt64(3 * bit + 2)
    return key
