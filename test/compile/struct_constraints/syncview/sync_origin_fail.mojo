# COMPILE-FAIL: 'SyncView' declared here
# COMPILE-FAIL: constraint declared here

from larecs.sync import SyncView


def main():
    """Binds the type without constructing a value."""
    var value: SyncView[True, String, ImmUntrackedOrigin]
