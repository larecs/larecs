"""Check public query/range origins and selection ownership with Mojo."""

from pathlib import Path
import subprocess
import tempfile

PRELUDE = """from larecs import World, Filter, EntityBatch, ThreadedExecutionConfig, WorldAccessor
from larecs.host_storage import HostStorage
from larecs.iteration import LockedEntityRange
"""
KERNEL = (
    "from larecs import Components, KernelContext\n\n"
    "def add(mut target: Int32, mut source: Int64):\n    target += source.cast[DType.int32]()\n\n"
    "def swap(mut left: Int32, mut right: Int32):\n    left, right = right, left\n\n"
    "def kernel(context: KernelContext[Components.read_write[Int32, Int64].read[Int8]()]):\n"
    "    for entity in context:\n        BODY\n\n"
    "def main():\n    pass\n"
)
CASES = {
    "batch_component_presence": (
        "def main() raises:\n    var world = World[Int32, Int64]()\n"
        "    for row in world.storage.add_entities(Int32(2), count=1):\n"
        "        print(row.get[Int64]())\n",
        "Component type is not included by this accessor's filter",
        "row.get[Int32]()",
    ),
    "query_read_only": (
        "def main() raises:\n    var storage = HostStorage[Int]()\n"
        "    _ = storage.add_entity(1)\n"
        "    for row in storage.query[Filter().read_write[Int]()]():\n"
        "        row.get[Int]() = 2\n",
        "expression must be mutable",
        "print(row.get[Int]())",
    ),
    "world_accessor_requires_internal_construction": (
        "def main() raises:\n    var world = World[Int]()\n"
        "    var access = WorldAccessor(_world=Pointer(to=world), "
        "execution_config=ThreadedExecutionConfig())\n"
        "    print(access.add_entity(1))\n",
        "WorldAccessor is constructed by the scheduler",
        "    print(world.add_entity(1))\n",
    ),
    "batch_requires_internal_construction": (
        "def main() raises:\n    var world = World[Int]()\n"
        "    var batch = EntityBatch(Pointer(to=world))\n"
        "    print(len(batch))\n",
        "failed to infer parameter '_internal'",
        "    var batch = world.add_entities(1, count=1)\n    print(len(batch))\n",
    ),
    "selection_noncopyable": (
        "def main() raises:\n    var world = World[Int]()\n"
        "    var selected = world.add_entities(1, count=2)\n"
        "    var copied = selected.copy()\n    copied^.release()\n",
        "copy",
        "var copied = selected^",
    ),
    "query_storage_origin": (
        "def bad(mut storage: HostStorage[Int]) raises -> "
        "LockedEntityRange[ImmOrigin(origin_of(storage._archetypes)), origin_of(storage._locks), Int, row_filter=Filter().read_write[Int]()]:\n"
        "    var local = HostStorage[Int]()\n"
        "    return local.query[Filter().read_write[Int]()]()\n\n"
        "def main() raises:\n    var storage = HostStorage[Int]()\n"
        "    var rows = bad(storage)\n    print(len(rows))\n",
        "origin",
        "return storage.query[Filter().read_write[Int]()]()",
    ),
    "scoped_selection_origin": (
        "def bad(mut world: World[Int]) raises -> EntityBatch[origin_of(world), Int]:\n"
        "    with world.add_entities(1, count=2) as selected:\n        return selected^\n\n"
        "def main() raises:\n    var world = World[Int]()\n"
        "    var selected = bad(world)\n    selected^.release()\n",
        "origin",
        "    return world.add_entities(1, count=2)",
    ),
    "range_storage_origin": (
        "def bad(mut storage: HostStorage[Int]) raises -> "
        "LockedEntityRange[origin_of(storage._archetypes), origin_of(storage._locks), Int, row_filter=Filter().read_write[Int](), has_ranges=True]:\n"
        "    var local = HostStorage[Int]()\n"
        "    return local.add_entities(1, count=2)\n\n"
        "def main() raises:\n    var storage = HostStorage[Int]()\n"
        "    var rows = bad(storage)\n    print(len(rows))\n",
        "origin",
        "return storage.add_entities(1, count=2)",
    ),
    "kernel_component_aliasing": (
        KERNEL.replace("BODY", "swap(entity.get[Int32](), entity.get[Int32]())"),
        "aliasing values passed mutably",
        "entity.get[Int32]() += entity.get[Int8]().cast[DType.int32]()",
    ),
    "kernel_distinct_component_aliasing": (
        KERNEL.replace("BODY", "add(entity.get[Int32](), entity.get[Int64]())"),
        "aliasing values passed mutably",
        "entity.get[Int32]() += entity.get[Int64]().cast[DType.int32]()",
    ),
    "kernel_read_only": (
        KERNEL.replace("BODY", "entity.get[Int8]() += 1"),
        "expression must be mutable",
        "entity.get[Int64]() += 1",
    ),
}


def main():
    """Require each forbidden program to fail and its allowed control to build.

    Raises:
        RuntimeError: If an ownership violation compiles or its control fails.
    """
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="larecs-iteration-contracts-") as directory:
        temporary = Path(directory)
        for name, (program, diagnostic, replacement) in CASES.items():
            if name == "batch_component_presence":
                control = program.replace("row.get[Int64]()", replacement)
            elif name == "query_read_only":
                control = program.replace("row.get[Int]() = 2", replacement)
            elif name.endswith("_requires_internal_construction"):
                control = "def main() raises:\n    var world = World[Int]()\n" + replacement
            elif name == "selection_noncopyable":
                control = program.replace("var copied = selected.copy()", replacement)
            elif name == "query_storage_origin":
                control = program.replace("return local.query[Filter().read_write[Int]()]()", replacement)
            elif name.startswith("kernel_"):
                control = KERNEL.replace("BODY", replacement)
            elif name == "scoped_selection_origin":
                control = program.replace("    with world.add_entities(1, count=2) as selected:\n        return selected^", replacement)
            else:
                control = program.replace("return local.add_entities(1, count=2)", replacement)
            for allowed, source in ((False, program), (True, control)):
                path = temporary / f"{name}_{allowed}.mojo"
                path.write_text(PRELUDE + source)
                result = subprocess.run(
                    ["mojo", "build", "-I", str(root / "src"), str(path),
                     "-o", str(temporary / name)],
                    capture_output=True, text=True, timeout=120,
                )
                if allowed and result.returncode or not allowed and (
                    result.returncode == 0 or diagnostic not in result.stderr
                ):
                    raise RuntimeError(f"{name} allowed={allowed}:\n{result.stderr}")
            print(f"PASS: {name}", flush=True)


if __name__ == "__main__":
    main()
