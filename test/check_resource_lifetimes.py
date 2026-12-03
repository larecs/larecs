"""Verify that leased resource storage rejects copying and destruction."""

from pathlib import Path
import subprocess
import tempfile


PRELUDE = """from larecs.resource import ResourceStorage, Resources, _ResourceInvocation

@fieldwise_init
struct Plain(Copyable):
    var value: Int32
"""


RUNTIME_CASES = {
    "copy": ("var copied = escaped[].copy()", "Cannot copy leased or unusable resources"),
    "destroy": ("escaped[] = ResourceStorage()", "Cannot destroy leased resources"),
}


def main():
    """Require unconditional lifetime violations to report the intended abort."""
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="larecs-resource-lifetimes-") as directory:
        temporary = Path(directory)
        for name, (action, diagnostic) in RUNTIME_CASES.items():
            source = temporary / f"live_{name}.mojo"
            source.write_text(
                PRELUDE + "\n"
                "def main() raises:\n    var resources = ResourceStorage()\n    resources.add(Plain(1))\n"
                "    var escaped = Pointer[ResourceStorage, MutUntrackedOrigin](unsafe_from_address=Int(Pointer(to=resources)))\n"
                "    var binding = _ResourceInvocation[Resources().read[Plain](), origin_of(resources)](resources)\n"
                "    " + action + "\n    binding.release()\n"
            )
            binary = temporary / f"live_{name}"
            subprocess.run(["mojo", "build", "-DASSERT=none", "-I", str(root / "src"), str(source), "-o", str(binary)],
                           check=True, text=True, capture_output=True, timeout=60)
            result = subprocess.run([str(binary)], text=True, capture_output=True, timeout=30)
            if result.returncode == 0 or diagnostic not in result.stdout + result.stderr:
                raise RuntimeError(f"live_{name}: expected abort {diagnostic!r}\n{result.stdout}{result.stderr}")
            print(f"PASS: resource lifetime guard {name} (assertions disabled)")


if __name__ == "__main__":
    main()
