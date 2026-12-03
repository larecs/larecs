# Development reference

Read the [design index](design/README.md) before changing ECS semantics and the
[benchmark guide](src/guide/benchmarks.md#benchmark-methodology) before changing
performance-sensitive code or benchmark checks.

## Coding standards

- Use snake_case for functions/variables, PascalCase for types
- Always use `def` for functions
- Prefer `var` for mutable, immutable by default
- Use `mut` parameters for mutation, not return modified values
- Include comprehensive type hints with Mojo's progressive typing
- Use `comptime` for compile-time constants, `@always_inline` for critical paths
- Leverage SIMD types `SIMD[type, width]` for vectorization
- Apply traits: `Copyable`, `ImplicitlyCopyable`, `Movable`, `Writable`, `Deinitable`, `RegisterPassable`, `TriviallyRegisterPassable` appropriately
- Use manual memory management with `Allocation[T]` ONLY when needed
- Every function needs a docstrings including a description of all parameters, raises and returns.
  Use this example as a template:

    ````mojo
      def <function_name>[<parameters>](<arguments>) raises? -> <return type>:
          """<short description>

          <long description>(optional)

          Parameters:
              <parameter name>: <description for one parameter>

          Args:
              <argument name>: <description for one argument>

          Raises:
              <description when and what Exceptions can be raised>

          Returns:
              <description what gets returned>

          Constraints:
              <description of one comptime constraint (indicated by `comptime assert`)>

          Examples:
            <Include ONLY on end user facing API which isn't easily understable!>
          ```mojo
         <example mojo code here>
          ```
         """
    ````
    - Skip sections that are empty. So for example if a function returns nothing don't specify a `Returns: ...`.

- Reference Mojo docs via the `mojo-syntax` skill

### Error Handling & Safety

- Follow borrow checker principles for memory safety
- Prefer stack allocation and RAII patterns
- Use `debug_warn()` utility for debug messages
- Use `debug_assert()` for critical checks when they introduce no performance overhead

### Performance Focus

- This is a performance-critical ECS library
- Memory layout and cache efficiency are crucial
- Always consider vectorization opportunities
- Update benchmarks when making performance changes

## Mojo compile tests

Group each test's variants in a named directory under `test/compile/`.
Give each variant its own `.mojo` file with a `main()` that instantiates
the code under test and expectation comments at the top.

- `# COMPILE-PASS` requires a successful build.
- `# COMPILE-FAIL: <diagnostic text>` requires a compiler failure with that
  literal substring in an error or note. Repeat the marker to require
  several diagnostics. Use messages specific to the contract and include
  a compile-pass case for the allowed form.

Run all cases with `pixi run compile-tests`, or pass fixture files or
directories to run a subset. The task builds marked compile fixtures
with the locked Mogo Tester version without linking or executing them.
Set `MOGO_TESTER_BIN` to use another build.

The lifetime fixtures in `test/compile/lifetimes/` build and run with
`# MOJO_BUILD_ARGS: -DASSERT=none`. A fixture that expects an abort declares
`# RUN-FAIL: <diagnostic text>` and `# RUN-SIGNAL: any`; it passes only when
the program terminates by signal and prints that text.

The resource cache cases in `test/compile/resource/cache_sample/` select a GPU
target per platform with `# MOJO_BUILD_ARGS[<triple glob>]:` headers so they
compile on CPU-only hosts.

## Toolchain troubleshooting

<a id="metal-debug-info"></a>

### GPU tests must not be compiled with `-g` (Apple Metal compiler crash)

Compiling a GPU kernel that uses `KernelContext`'s `for entity in context`
iteration (`EntityAccessorIterator`, which lowers to `raise StopIteration()`-
driven control flow) with debug info (`-g`) reliably crashes Apple's Metal
shader compiler on-device:

```
At max/mojo/max/gpu/host/_device_context_extras.mojo:168:17: Failed to create
compute pipeline state (GPU machine code generation): Compilation failed due
to an interrupted connection: XPC_ERROR_CONNECTION_INTERRUPTED. This error
occurred after multiple retries.
```

This is not flaky driver noise -- it's deterministic and reproducible in
isolation. `log show`/crash reports (`~/Library/Logs/DiagnosticReports/
MTLCompilerService-*.ips`) show `MTLCompilerService` SIGABRT-ing every time,
inside Apple's proprietary AGX LLVM backend:

```
llvm::report_fatal_error
  -> llvm::AGX::AGXCompilePlan::execute
  -> AGCLLVMCtx::compile
  -> MTLCompilerObject::backendCompileModule
  -> MTLCompilerService::messageHandler
```

The trigger is specifically `-g`: the exact same kernel, built with the exact
same `mojo build` invocation minus `-g`, compiles and runs correctly. It is
independent of resource access, of whether the kernel reads or writes
components, and of component count/type -- confirmed by bisecting several
minimal repros. `system_sketch.mojo` (built via plain `mojo run`/`mojo
build`, no `-g`) uses this exact iteration pattern and works; every test in
`test/` that used it failed until this was understood, because
`test/run_tests.sh` used to build every test with `-g` unconditionally.

**Fix**: any test that launches a GPU kernel must opt out of debug info via
the `# SKIP_DEBUG` marker mogo-tester (>=2.3.0) supports -- see
`test/run_tests.sh`'s header comment. This is a workaround, not a real fix:
the underlying bug lives in Apple's Metal compiler, not in Mojo or larecs,
and there is nothing to change in this codebase to avoid it beyond not
compiling GPU kernels with `-g`.

Host tests start with `# MOJO_BUILD_ARGS: -g1` instead. Line tables keep file
and line numbers in AddressSanitizer reports and compile in less than half the
time of full debug info. Start new host test files with the same header.

<a id="macos-sdk-linking"></a>

### macOS 27 SDK breaks linking (`libSystem.tbd ... unknown architecture`)

The macOS 27 SDK's `.tbd` stubs list the new `arm64e.x1` architecture, which
the conda-forge `ld64` used by `mojo build` cannot parse:

```
ld: warning: ignoring file .../MacOSX.sdk/usr/lib/libSystem.tbd, malformed file
.../libSystem.tbd:4:20: error: unknown architecture
Undefined symbols for architecture arm64: "_write", "_strlen", ...
```

**Fix**: `scripts/activate_macos_sdk.sh` runs as a pixi activation script on
osx-arm64. If the default SDK is affected and `SDKROOT` is unset, it exports
`SDKROOT` pointing at the newest installed SDK without `arm64e.x1` (e.g.
`MacOSX26.sdk`). This needs an older SDK to be installed; it can be removed
once conda-forge ships an `ld64` that understands the new stubs.
