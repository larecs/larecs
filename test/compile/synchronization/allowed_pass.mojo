# COMPILE-PASS

from larecs.sync import AtomicValue, Synchronized
from std.atomic import Ordering


def main():
    """Uses the permitted atomic orderings and guard access forms."""
    var atomic = AtomicValue[DType.int32](0)
    var writer = atomic.write_view()
    writer.store[Ordering.RELEASE](1)
    _ = writer.fetch_add[Ordering.ACQUIRE_RELEASE](1)
    var reader = atomic.read_view()
    _ = reader.load[Ordering.ACQUIRE]()
    var moved_atomic = atomic^
    _ = moved_atomic.read_view().load()

    var owner = Synchronized[UInt32](0)
    var write_guard = owner.write_view().try_write().take()
    write_guard.value() += 1
    write_guard^.release()
    var read_guard = owner.read_view().try_read().take()
    print(read_guard.value())
    read_guard^.release()
    var moved_owner = owner^
    _ = moved_owner.read_view().try_read()
