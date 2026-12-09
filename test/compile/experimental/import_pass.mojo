# COMPILE-PASS

from std.sys import size_of
from larecs.experimental import (
    CaptureBindingType,
    CaptureSpec,
    Captures,
    ReadCapture,
    MutCapture,
    read_capture,
    mut_capture,
)


def value_size_of_spec[Spec: CaptureSpec]() -> Int:
    """Reads a declaration's value type through the exported trait.

    Parameters:
        Spec: The capture declaration.

    Returns:
        The size of the declared value type.
    """
    return size_of[Spec.ValueType]()


def value_size_of_binding[Binding: CaptureBindingType](binding: Binding) -> Int:
    """Reads a binding's value type through the exported trait.

    Parameters:
        Binding: The capture binding type.

    Args:
        binding: The capture binding.

    Returns:
        The size of the bound value type.
    """
    return size_of[Binding.ValueType]()


def main() raises:
    """Imports every capture name from the experimental module."""
    comptime captures = Captures[
        ReadCapture["read", Int32], MutCapture["written", Int32]
    ]()
    var read = Int32(1)
    var written = Int32(2)
    _ = value_size_of_binding(read_capture["read"](read))
    _ = value_size_of_binding(mut_capture["written"](written))
    _ = value_size_of_spec[ReadCapture["read", Int32]]()
    _ = captures
