# COMPILE-FAIL: no matching function in initialization

from larecs import RowLayoutMode


def main():
    """Attempts to construct a mode other than the two named values."""
    _ = RowLayoutMode(7)
