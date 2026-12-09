# COMPILE-FAIL: package 'larecs' does not contain 'Captures'

from larecs import Captures


def main() raises:
    """Imports captures from the root package, which no longer exports them."""
    _ = Captures[]()
