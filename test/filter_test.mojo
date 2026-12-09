# MOJO_BUILD_ARGS: -g1

from std.testing import *

from larecs.bitmask import BitMask
from larecs.test_utils import *
from larecs import Components


def test_read_then_write_merges_to_read_write() raises:
    comptime Merged = Components.read[Position].write[Position]
    comptime Direct = Components.read_write[Position]

    assert_equal(len(Merged()), 1)
    assert_equal(len(Direct()), 1)
    assert_equal(Merged().index_of[Position](), Direct().index_of[Position]())
    assert_true(Merged.reads[Position])
    assert_true(Merged.writes[Position])
    assert_true(Direct.reads[Position])
    assert_true(Direct.writes[Position])


def test_write_then_read_merges_to_read_write() raises:
    comptime Merged = Components.write[Position].read[Position]
    assert_equal(len(Merged()), 1)
    assert_true(Merged.reads[Position])
    assert_true(Merged.writes[Position])


def test_read_write_then_read_keeps_single_column() raises:
    comptime Merged = Components.read_write[Position].read[Position]
    assert_equal(len(Merged()), 1)
    assert_true(Merged.reads[Position])
    assert_true(Merged.writes[Position])


def test_repeated_selector_is_idempotent() raises:
    comptime RW = Components.read_write[Position].read_write[Position]
    comptime R = Components.read[Position].read[Position]
    comptime W = Components.write[Position].write[Position]

    assert_equal(len(RW()), 1)
    assert_equal(len(R()), 1)
    assert_equal(len(W()), 1)
    assert_true(R.reads[Position])
    assert_false(R.writes[Position])
    assert_true(W.writes[Position])
    assert_false(W.reads[Position])


def test_same_type_twice_in_one_call_is_merged() raises:
    comptime RW = Components.read_write[Position, Position]
    comptime R = Components.read[Position, Velocity, Position]

    assert_equal(len(RW()), 1)
    assert_equal(len(R()), 2)
    assert_true(R.reads[Position])
    assert_true(R.reads[Velocity])


def test_distinct_types_keep_declaration_order() raises:
    comptime F = Components.read[Position].write[Velocity].read[Position]

    assert_equal(len(F()), 2)
    assert_equal(F().index_of[Position](), 0)
    assert_equal(F().index_of[Velocity](), 1)


def test_includes_and_excludes_are_predicates() raises:
    comptime F = Components.read[Position].exclude[Velocity]

    # `Position` sits at index 0, where an index would read as false.
    assert_true(F().includes[Position]())
    assert_false(F().includes[Velocity]())
    assert_true(F().excludes[Velocity]())
    assert_false(F().excludes[Position]())


def test_index_lookups_return_minus_one_when_absent() raises:
    comptime F = Components.read[Position].exclude[Velocity]

    assert_equal(F().index_of[Position](), 0)
    assert_equal(F().index_of[Velocity](), -1)
    assert_equal(F().excluded_index_of[Velocity](), 0)
    assert_equal(F().excluded_index_of[Position](), -1)


def test_repeated_exclude_runs_host_query() raises:
    var world = SmallWorld()
    var entity = world.storage.add_entity(Position(1, 2))
    _ = world.storage.add_entity(Position(3, 4), Velocity(5, 6))

    var count = 0
    for row in world.storage.query[
        Components.read[Position].exclude[Velocity].exclude[Velocity]()
    ]():
        count += 1
        assert_equal(row.get_entity(), entity)
    assert_equal(count, 1)


def test_is_excluding_covers_exclusions_and_exclusivity() raises:
    comptime Plain = Components.read[Position]

    assert_false(Plain.is_excluding)
    assert_true(Plain.exclude[Velocity].is_excluding)
    assert_true(Plain.exclusive.is_excluding)


def test_bitmask_filter_type_names_the_resolved_filter() raises:
    comptime Excluding = Components.read[Position].exclude[Velocity]

    var resolved: Excluding.BitMaskFilterType = Excluding().get_bitmask_filter[
        Position, Velocity
    ]()

    var position_only = BitMask(0)
    var both = BitMask(0, 1)
    assert_true(resolved.matches(position_only))
    assert_false(resolved.matches(both))


comptime positioned = Components.read[Position]()
comptime resting = positioned.exclude[Velocity]()
comptime exactly_positioned = positioned.exclusive()


def test_extending_a_named_filter_composes_selectors() raises:
    var world = SmallWorld()
    _ = world.storage.add_entity(Position(0, 0))
    _ = world.storage.add_entity(Position(0, 0), Velocity(1, 0))

    assert_equal(len(world.query[positioned]()), 2)
    assert_equal(len(world.query[resting]()), 1)
    assert_equal(len(world.query[exactly_positioned]()), 1)


def test_merged_filter_runs_host_query() raises:
    var world = SmallWorld()
    var entity = world.storage.add_entity(Position(1, 2))
    _ = world.storage.add_entity(Velocity(3, 4))

    var count = 0
    for row in world.storage.query[
        Components.read[Position].write[Position]()
    ]():
        count += 1
        assert_equal(row.get_entity(), entity)
        assert_equal(row.get[Position]().x, 1)
    assert_equal(count, 1)


comptime functions = __functions_in_module()


def main() raises:
    TestSuite.discover_tests[functions]().run()
