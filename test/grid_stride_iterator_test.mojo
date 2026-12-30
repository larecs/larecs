# SKIP_ASAN
# SKIP_DEBUG

# The test body lives entirely inside a `comptime if has_accelerator():` block;
# see the comment at the top of `gpu_device_storage_test.mojo` for why an early
# return is not equivalent on a target without accelerator support.

from std.sys import has_accelerator
from std.testing import assert_equal

from max.gpu import global_idx

from larecs import Components, ExecutionBackend, KernelContext, World
from larecs.gpu_launch import BLOCK_SIZE


comptime LENGTH = 4 * BLOCK_SIZE - 1
"""Several rows per thread, with a partial last stride."""


@fieldwise_init
struct Trace(Copyable, TrivialRegisterPassable):
    """Records which thread of a launch visited a row."""

    var owner: Int32
    var thread_count: Int32
    var visits: Int32


def trace_grid_stride(context: KernelContext[Components.read_write[Trace]()]):
    """Records the thread owner, launch size, and visit count of every row.

    Args:
        context: The rows assigned to the launch.
    """
    for row in context:
        ref trace = row.get[Trace]()
        trace.owner = Int32(global_idx.x)
        trace.thread_count = context.thread_count
        trace.visits += 1


def test_grid_stride_assigns_unique_rows() raises:
    """Verifies that every row is visited once by its expected thread.

    Raises:
        Error: If a row is skipped, repeated, or visited by another thread.
    """
    comptime if has_accelerator():
        var world = World[Trace]()
        for _ in world.storage.add_entities(Trace(-1, 0, 0), count=LENGTH):
            pass
        # One block, so that every thread strides over several rows.
        world._device_storage.value()._max_grid_dim = 1

        world.run[trace_grid_stride, backend=ExecutionBackend.DEVICE]()

        var row = 0
        for entity in world.storage.query[Components.read[Trace]()]():
            ref trace = entity.get[Trace]()
            assert_equal(trace.thread_count, BLOCK_SIZE)
            assert_equal(trace.owner, Int32(row % BLOCK_SIZE))
            assert_equal(trace.visits, 1)
            row += 1
        assert_equal(row, LENGTH)


def main() raises:
    """Runs the grid-stride iterator verification test."""
    test_grid_stride_assigns_unique_rows()
