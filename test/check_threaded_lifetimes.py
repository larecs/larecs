"""Verify world lifetime guards during threaded execution."""

from pathlib import Path
import subprocess
import tempfile


RUNTIME_PRELUDE = """from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter, Resources, ThreadedExecutionConfig, DevicePassableResource, ResourceAdapter, ResourceDeviceCache
from std.testing import assert_equal, assert_false
comptime W = World[Int32]

@fieldwise_init
struct ProbeView(TrivialRegisterPassable):
    var active: Pointer[Bool, ImmUntrackedOrigin]

@fieldwise_init
struct Probe(DevicePassableResource):
    comptime Adapter = Adapter
    var world: Pointer[W, MutUntrackedOrigin]

struct Adapter(ResourceAdapter):
    comptime Source = Probe
    comptime View[mut: Bool] = ProbeView
    @staticmethod
    def validate(source: Self.Source) raises:
        pass
    @staticmethod
    def prepare_device(source: Self.Source, mut cache: ResourceDeviceCache) raises -> Self.View[False]:
        raise Error("host-only test")
    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
{action}
        return {Pointer[Bool, ImmUntrackedOrigin](unsafe_from_address=Int(Pointer(to=source.world[]._execution_active)))}

def plain(rows: KernelContext[Filter().include[Int32]()]):
    pass

def kernel(rows: KernelContext[Filter().include[Int32](), Resources().read[Probe]()]):
    for row in rows:
        row.get[Int32]() += Int32(1 if rows.resources.get[Probe]().active[] else 1000)

def main() raises:
    var world = W()
    var entity = world.storage.add_entity(Int32(1))
    _ = world.storage.add_entities(Int32(1), count=63)
    world.resources.add(Probe(Pointer[W, MutUntrackedOrigin](unsafe_from_address=Int(Pointer(to=world)))))
    var context = SystemContext(world, execution_config=ThreadedExecutionConfig(workers=4, min_parallel_rows=0))
{invoke}
"""

RUNTIME_CASES = {
    "copy": ("        var copied = source.world[].copy()", "Cannot copy an executing world"),
    "replace": ("        source.world[] = W()", "Cannot destroy an executing world"),
}


def build(source, binary, root):
    """Compile a contract program with runtime assertions disabled.

    Args:
        source: Mojo program path.
        binary: Output executable path.
        root: Repository root.

    Raises:
        OSError: If the compiler cannot be started.
        subprocess.TimeoutExpired: If compilation exceeds its bounded timeout.

    Returns:
        Completed compiler process with captured diagnostics.
    """
    return subprocess.run(
        ["mojo", "build", "-DASSERT=none", "-I", str(root / "src"), str(source), "-o", str(binary)],
        text=True, capture_output=True, timeout=90,
    )


def main():
    """Require unconditional world lifetime enforcement.

    Raises:
        RuntimeError: If a program violates the expected public contract.
    """
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="larecs-threaded-lifetimes-") as directory:
        temporary = Path(directory)
        runtime = dict(RUNTIME_CASES)
        runtime["nested"] = ("        var nested = SystemContext(source.world[])\n        nested.run[plain]()", None)
        runtime["structural"] = ("        _ = source.world[].storage.add_entity(Int32(99))", None)
        runtime["active_until_join"] = ("        pass", None)
        for name, (action, diagnostic) in runtime.items():
            invoke = "    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()\n"
            if name in ("nested", "structural"):
                invoke = (
                    "    var rejected = False\n    try:\n        context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()\n"
                    "    except:\n        rejected = True\n    assert_equal(rejected, True)\n"
                    "    assert_false(world._execution_active)\n    assert_false(world.storage.is_locked())\n"
                    "    assert_equal(world.storage.get[Int32](entity), 1)\n"
                )
            elif name == "active_until_join":
                invoke += "    assert_equal(world.storage.get[Int32](entity), 2)\n    assert_false(world._execution_active)\n"
            source = temporary / f"live_{name}.mojo"
            source.write_text(RUNTIME_PRELUDE.replace("{action}", action).replace("{invoke}", invoke))
            binary = temporary / f"live_{name}"
            result = build(source, binary, root)
            if result.returncode:
                raise RuntimeError(f"{name}: build failed\n{result.stdout}{result.stderr}")
            result = subprocess.run([str(binary)], text=True, capture_output=True, timeout=30)
            if diagnostic:
                if result.returncode == 0 or diagnostic not in result.stdout + result.stderr:
                    raise RuntimeError(f"{name}: expected abort {diagnostic!r}\n{result.stdout}{result.stderr}")
            elif result.returncode:
                raise RuntimeError(f"{name}: execution failed\n{result.stdout}{result.stderr}")
            print(f"PASS: threaded lifetime {name} (assertions disabled)", flush=True)


if __name__ == "__main__":
    main()
