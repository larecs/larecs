# COMPILE-PASS

from larecs.sync import SyncView


def main():
    """Binds the type without constructing a value."""
    var value: SyncView[False, String, MutUntrackedOrigin]
