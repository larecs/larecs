# COMPILE-PASS

from larecs.experimental import (
    Captures,
    ReadCapture,
    MutCapture,
    read_capture,
    mut_capture,
)


def main() raises:
    """Imports every capture name from the experimental module."""
    comptime captures = Captures[ReadCapture[Int32], MutCapture[Int32]]()
    var read = Int32(1)
    var written = Int32(2)
    _ = read_capture(read)
    _ = mut_capture(written)
    _ = captures
