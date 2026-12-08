"""Check threaded eligibility and unconditional world lifetime diagnostics."""

from pathlib import Path
import subprocess
import tempfile

PRELUDE = """from std.utils import StaticTuple
from larecs import ExecutionBackend, World, SystemContext, KernelContext, Filter, Resources, Captures, ReadCapture, read_capture, mut_capture, ThreadedExecutionConfig, BufferResource, DevicePassableResource, ResourceAdapter, ResourceAccess, ResourceDeviceCache, ResourceType, PlainValue
from larecs.resource import _validate_resource_spec

@fieldwise_init
struct CounterView(TrivialRegisterPassable):
    var value: Pointer[Int32, ImmUntrackedOrigin]

@fieldwise_init
struct CounterFill(TrivialRegisterPassable):
    var value: Pointer[Int32, MutUntrackedOrigin]

@fieldwise_init
struct Counter(DevicePassableResource):
    comptime Adapter = CounterAdapter
    var value: Int32

struct CounterAdapter(ResourceAdapter):
    comptime Source = Counter
    comptime View[mutable: Bool] = CounterFill if mutable else CounterView
    comptime supports_mutation = True
    @staticmethod
    def validate(source: Self.Source) raises:
        pass
    @staticmethod
    def bind_host(source: Self.Source) raises -> Self.View[False]:
        raise Error("unused")
    @staticmethod
    def prepare_device(source: Self.Source, mut cache: ResourceDeviceCache) raises -> Self.View[False]:
        raise Error("unused")

@fieldwise_init
struct Owner(Copyable, Movable):
    var data: List[Int32]

@fieldwise_init
struct Indirect(Copyable, Movable):
    var pointer: Pointer[Int32, ImmUntrackedOrigin]

@fieldwise_init
struct Undeclared(Copyable, Movable):
    var values: StaticTuple[Float32, 4]


@fieldwise_init
struct Nontrivial(ResourceType, PlainValue):
    \"\"\"A numeric resource with a custom copy initializer.\"\"\"

    var value: Int32

    def __init__(out self, *, copy: Self):
        \"\"\"Copy the value with the user-defined adjustment.

        Args:
            copy: Source resource.
        \"\"\"
        self.value = copy.value + 1
"""


def thin_program(component="Int32", resources="Resources()", captures="Captures()", options="backend=ExecutionBackend.HOST_THREADED", selected=False, binding=None):
    """Build a forbidden public invocation, including its fallback path.

    Args:
        component: Accessed component type.
        resources: Resource access declarations.
        captures: Explicit capture declarations.
        options: Engine selection parameters.
        selected: Use an empty exact selection.
        binding: Optional binding expression overriding the declared-capture default.

    Returns:
        Source text for the complete program.
    """
    target = "selection" if selected else "context"
    extra = "    var selection = context._empty_selection()\n" if selected else ""
    if binding is None:
        binding = "read_capture(value)" if captures != "Captures()" else ""
    return (
        f"def kernel(rows: KernelContext[Filter().read_write[{component}](), {resources}, {captures}]):\n    pass\n"
        f"def main() raises:\n    var world = World[{component}]()\n"
        "    var context = SystemContext(world)\n    var value = Int32(1)\n"
        + extra + f"    {target}.run[kernel, {options}]({binding})\n"
    )


CASES = {
    "declared_nontrivial_threaded_resource": (
        thin_program(resources="Resources.read[Nontrivial]()"),
        "Threaded resources require pointer-free plain values or DevicePassableResource adapters",
    ),
    "declared_nontrivial_device_resource": (
        "def main():\n    _validate_resource_spec[Resources.read[Nontrivial](), True]()\n",
        "Device resources require pointer-free trivial plain values or DevicePassableResource",
    ),
    "owning_component": (thin_program(component="Owner"), "Threaded components require pointer-free trivial plain values"),
    "pointer_component": (thin_program(component="Indirect"), "Threaded components require pointer-free trivial plain values"),
    "undeclared_array_component": (thin_program(component="Undeclared"), "Threaded components require pointer-free trivial plain values"),
    "owning_read_resource": (thin_program(resources="Resources.read[Owner]()"), "Threaded resources require pointer-free plain values or DevicePassableResource adapters"),
    "mutable_resource": (thin_program(resources="Resources.read_write[Int32]()"), "Threaded resources require explicit read access"),
    "read_write_resource": (thin_program(resources="Resources.read_write[Int32]()"), "Threaded resources require explicit read access"),
    "write_resource": (thin_program(resources="Resources.write[Int32]()"), "Threaded resources require explicit read access"),
    "read_capture": (thin_program(captures="Captures[ReadCapture[Int32]]()"), "Threaded execution does not support captures"),
    "legacy_threaded_flag": (thin_program(options="threaded=True"), "threaded"),
    "selected_component": (thin_program(component="Owner", selected=True), "Threaded components require pointer-free trivial plain values"),
    "selected_resource": (thin_program(resources="Resources.read_write[Int32]()", selected=True), "Threaded resources require explicit read access"),
    "read_only_adapter_write": (thin_program(resources="Resources.write[BufferResource[DType.int32]]()"), "DevicePassableResource mutable access requires Adapter.supports_mutation"),
    "sequential_adapter": (thin_program(resources="Resources.read_write[Counter]()"), "Device or threaded mutable adapted access requires Adapter.supports_concurrent_mutation"),
    "selected_sequential_adapter": (thin_program(resources="Resources.write[Counter]()", selected=True), "Device or threaded mutable adapted access requires Adapter.supports_concurrent_mutation"),
    "selected_legacy_flag": (thin_program(options="threaded=True", selected=True), "threaded"),
}

for selected in (False, True):
    for access in ("read", "mut"):
        CASES[f"stray_{access}_binding_{selected}"] = (
            thin_program(selected=selected, binding=f"{access}_capture(value)"),
            "Threaded execution does not support captures",
        )
    target = "selection" if selected else "context"
    extra = "    var selection = context._empty_selection()\n" if selected else ""
    CASES[f"closure_{selected}"] = (
        "def main() raises:\n    var world = World[Int32]()\n    var context = SystemContext(world)\n"
        "    var calls = 0\n    def kernel(rows: KernelContext[Filter().read_write[Int32]()]) {mut calls}:\n        calls += 1\n"
        + extra + f"    {target}.run[backend=ExecutionBackend.HOST_THREADED](kernel)\n",
        "Value-taking kernel callables require ExecutionBackend.HOST",
    )

# A live tracked context must prevent moving its owner before its last use.
CASES["move_borrowed_world"] = (
    "def kernel(rows: KernelContext[Filter().read_write[Int32]()]):\n    pass\n"
    "def main() raises:\n    var world = World[Int32]()\n    var context = SystemContext(world)\n"
    "    var moved = world^\n    context.run[kernel, backend=ExecutionBackend.HOST_THREADED]()\n",
    "use of uninitialized value 'world'",
)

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

def plain(rows: KernelContext[Filter().read_write[Int32]()]):
    pass

def kernel(rows: KernelContext[Filter().read_write[Int32](), Resources.read[Probe]()]):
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
    """Require precise compile failures and unconditional lifetime enforcement.

    Raises:
        RuntimeError: If a program violates the expected public contract.
    """
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="larecs-threaded-contracts-") as directory:
        temporary = Path(directory)
        for name, (program, diagnostic) in CASES.items():
            source = temporary / f"{name}.mojo"
            source.write_text(PRELUDE + "\n" + program)
            result = build(source, temporary / name, root)
            if result.returncode == 0 or diagnostic not in result.stdout + result.stderr:
                raise RuntimeError(f"{name}: expected {diagnostic!r}\n{result.stdout}{result.stderr}")
            print(f"PASS: threaded contract {name}", flush=True)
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
