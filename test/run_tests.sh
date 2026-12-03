#!/usr/bin/env bash
# run_tests.sh — Build and run Mojo test files with AddressSanitizer enabled.
#
# Usage:
#   ./test/run_tests.sh test                # Run regular tests and all source fixtures
#   ./test/run_tests.sh <test_file.mojo>   # Run a single test file
#   ./test/run_tests.sh test/compile/lifetimes
#   ./test/run_tests.sh --no-precompile <test_file.mojo>
#   ./test/run_tests.sh --parallel auto <test_directory>
#
# Pass --skip-compile-fixtures to skip the fixtures selected automatically.
#
# `--parallel auto` compiles two files at a time on hosts with at least 12 GiB
# of memory and one at a time otherwise, because a single sanitizer build of a
# large host test can use about 4 GiB.
#
# Each test file is compiled with debug info, all assertions, and AddressSanitizer.
# `pixi run tests` selects Mogo Tester 3 through MOGO_TESTER_BIN, and it compiles
# with the active Larecs Mojo. Host tests request line tables through their
# `# MOJO_BUILD_ARGS: -g1` header, which keeps sanitizer reports' file and line
# numbers at a fraction of the compile time of full debug info.
# Without MOGO_TESTER_BIN, such as in package tests, `mogo-tester` comes from PATH.
# Test binaries run in a PTY to preserve ASAN's colored output while capturing
# it to check for ASAN error messages.
#
# Mogo Tester removes its temporary binaries after each run.
# The script fails if a regular test or fixture fails.
#
# To disable AddressSanitizer for a specific test file, add the following
# comment anywhere in that file:
#
#   # SKIP_ASAN
#
# To omit `-g` (debug info) for a specific test file, add:
#
#   # SKIP_DEBUG
#
# All tests that launch a GPU kernel should use `# SKIP_DEBUG`: compiling
# certain kernels with `-g` crashes Apple's Metal compiler on-device. See
# "Known issues" in AGENTS.md.
#
set -e

precompile_args=(--precompile src/larecs)
test_args=()
test_paths=()
fixture_paths=()
fixtures_only=false
skip_compile_fixtures=false
run_doctests=false
recursive=false
larecs_test_directory="$(cd "$(dirname "$0")" && pwd -P)"
compile_directory="$larecs_test_directory/compile"
has_sources=false
if [ -d "$larecs_test_directory/../src/larecs" ]; then
    has_sources=true
fi
: "$CONDA_PREFIX:=${PREFIX:-}"
: "${CONDA_PREFIX:?must be set (or PREFIX must be set)}"
mojo_build_args=(-g -DASSERT=all -Xlinker -L"${CONDA_PREFIX}/lib" -Xlinker -lmojotracy -DTRACY_ENABLED)

# Prints how many test files to compile at once for this host's memory.
memory_parallelism() {
    local memory_bytes=0
    if [ -r /proc/meminfo ]; then
        memory_bytes=$(( $(awk '/^MemTotal:/ { print $2 }' /proc/meminfo) * 1024 ))
    else
        memory_bytes=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
    fi
    if (( memory_bytes >= 12 * 1024 * 1024 * 1024 )); then
        echo 2
    else
        echo 1
    fi
}

add_test_path() {
    if "$fixtures_only"; then
        fixture_paths+=("$1")
        return
    fi

    local directory="$1"
    if [ ! -d "$directory" ]; then
        directory="$(dirname -- "$1")"
    fi
    if directory=$(cd -- "$directory" 2>/dev/null && pwd -P) &&
        [[ "$directory" == "$compile_directory" || "$directory" == "$compile_directory/"* ]]; then
        fixture_paths+=("$1")
    else
        test_paths+=("$1")
        test_args+=("$1")
    fi
}

run_compile_fixtures() {
    local path directory fixture header accelerator runner
    local fixture_status=0
    local host_fixtures=() device_fixtures=() abort_fixtures=() files=()
    local build_args=(
        --mojo-build-arg -I --mojo-build-arg "$larecs_test_directory/../src"
        --mojo-build-arg -I --mojo-build-arg "$larecs_test_directory"
    )

    for path in "$@"; do
        if [ -d "$path" ]; then
            path=$(cd -- "$path" && pwd -P) || return
            while IFS= read -r -d '' fixture; do
                files+=("$fixture")
            done < <(find "$path" -type f -name '*.mojo' -print0)
        else
            directory=$(cd -- "$(dirname -- "$path")" && pwd -P) || return
            files+=("$directory/${path##*/}")
        fi
    done
    if (( ${#files[@]} == 0 )); then
        echo "No .mojo fixtures found" >&2
        return 1
    fi

    for fixture in "${files[@]}"; do
        case "$fixture" in
            "$compile_directory"/resource/cache_sample/*)
                device_fixtures+=("$fixture")
                ;;
            "$compile_directory"/lifetimes/*)
                IFS= read -r header < "$fixture" || return
                if [[ "$header" == '# EXPECT-ABORT:'* ]]; then
                    abort_fixtures+=("$fixture")
                else
                    host_fixtures+=("$fixture")
                fi
                ;;
            *) host_fixtures+=("$fixture") ;;
        esac
    done

    runner=${MOGO_TESTER_BIN:-"$larecs_test_directory/../.pixi/envs/test-runner/bin/mogo-tester"}
    if (( ${#host_fixtures[@]} > 0 )); then
        "$runner" "${build_args[@]}" "${host_fixtures[@]}" || fixture_status=$?
    fi
    if (( ${#device_fixtures[@]} > 0 )); then
        # DeviceContext needs an explicit target on hosts without a GPU.
        accelerator=sm_80
        if [ "$(uname -s)" = Darwin ]; then
            accelerator=apple-m1
        fi
        "$runner" "${build_args[@]}" --mojo-build-arg --target-accelerator \
            --mojo-build-arg "$accelerator" "${device_fixtures[@]}" || fixture_status=$?
    fi
    if (( ${#abort_fixtures[@]} > 0 )); then
        python "$larecs_test_directory/utils/check_expected_aborts.py" "${abort_fixtures[@]}" || fixture_status=$?
    fi
    return "$fixture_status"
}

args=("$@")
for (( i = 0; i < ${#args[@]}; i++ )); do
    arg="${args[i]}"
    case "$arg" in
        --no-precompile)
            precompile_args=()
            ;;
        --fixtures-only)
            fixtures_only=true
            ;;
        --skip-compile-fixtures|--skip-compile-contracts)
            skip_compile_fixtures=true
            ;;
        --parallel|--mojo-build-arg|--mojo-build-args|--precompile|--doctests|--exclude)
            if [ "$arg" = --doctests ]; then
                run_doctests=true
            fi
            if [ "$arg" = --parallel ] && [ "${args[i + 1]:-}" = auto ]; then
                parallelism="$(memory_parallelism)"
                echo "Compiling ${parallelism} test file(s) at a time for this host's memory."
                test_args+=(--parallel "$parallelism")
                i=$(( i + 1 ))
            else
                test_args+=("$arg")
                if (( i + 1 < ${#args[@]} )); then
                    i=$(( i + 1 ))
                    test_args+=("${args[i]}")
                fi
            fi
            ;;
        --doctests=*)
            run_doctests=true
            test_args+=("$arg")
            ;;
        --recursive|--recursive=true)
            recursive=true
            test_args+=("$arg")
            ;;
        --recursive=false)
            recursive=false
            test_args+=("$arg")
            ;;
        --help|-h)
            if "$fixtures_only"; then
                echo "Usage: pixi run compile-tests [FIXTURE ...]"
                echo "Pass .mojo files or directories. With no paths, run all fixtures under test/compile."
                exit 0
            fi
            test_args+=("$arg")
            ;;
        --)
            test_args+=("$arg")
            for (( i += 1; i < ${#args[@]}; i++ )); do
                add_test_path "${args[i]}"
            done
            ;;
        -*)
            test_args+=("$arg")
            ;;
        *)
            add_test_path "$arg"
            ;;
    esac
done

if "$fixtures_only"; then
    if (( ${#fixture_paths[@]} == 0 )); then
        fixture_paths=("$compile_directory")
    fi
    run_compile_fixtures "${fixture_paths[@]}"
    exit
fi

# CI runs the fixtures in a separate step. Package tests use the installed
# library and run the lifetime probes against it.
run_full_suite=false
run_spatial_performance=false
run_cpu_capacity_tests=false
automatic_fixtures=()
runtime_excludes=()
for test_path in "${test_paths[@]}"; do
    feature=""
    case "${test_path##*/}" in
        world_entity_iterator_test.mojo) feature=iteration ;;
        execution_backend_test.mojo) feature=execution_backend ;;
        synchronization_test.mojo) feature=synchronization ;;
        resource_adapter_test.mojo)
            feature=resource_access
            automatic_fixtures+=("$compile_directory/lifetimes/resource")
            ;;
        threaded_execution_test.mojo)
            feature=threaded
            run_cpu_capacity_tests=true
            automatic_fixtures+=("$compile_directory/lifetimes/threaded")
            ;;
    esac
    if "$has_sources" && [ -n "$feature" ]; then
        automatic_fixtures+=("$compile_directory/$feature")
    fi
    if [ -d "$test_path" ] && \
        [ "$(cd "$test_path" && pwd -P)" = "$larecs_test_directory" ]; then
        run_full_suite=true
        # The comparison needs the source tree and Git history.
        if (( ${#precompile_args[@]} > 0 )); then
            run_spatial_performance=true
        fi
        run_cpu_capacity_tests=true
        if "$recursive"; then
            runtime_excludes+=(
                --exclude "${test_path%/}/compile/**"
                --exclude "${test_path%/}/utils/**"
            )
        fi
    fi
done

if ! "$skip_compile_fixtures"; then
    if "$run_full_suite"; then
        if "$has_sources"; then
            fixture_paths=("$compile_directory")
        else
            fixture_paths+=("$compile_directory/lifetimes")
        fi
    else
        fixture_paths+=("${automatic_fixtures[@]}")
    fi
fi

if "$run_cpu_capacity_tests"; then
    python -m unittest discover -s "$larecs_test_directory" -p threaded_cpu_capacity_test.py
fi

status=0
if "$run_doctests" || (( ${#test_paths[@]} > 0 || ${#fixture_paths[@]} == 0 )); then
    "${MOGO_TESTER_BIN:-mogo-tester}" "${precompile_args[@]}" --asan --mojo-build-args="${mojo_build_args[*]}" \
        "${runtime_excludes[@]}" "${test_args[@]}" || status=$?
fi

# This bounded CPU benchmark runs on both existing PR test runners. Focused
# file runs omit it; the full benchmark suite remains an optional manual task.
if "$run_spatial_performance" && (( status == 0 )); then
    python -m unittest discover -s "$larecs_test_directory" -p spatial_performance_test.py &&
        python "$larecs_test_directory/../scripts/check_spatial_performance.py" || status=$?
fi
if (( ${#fixture_paths[@]} > 0 )); then
    run_compile_fixtures "${fixture_paths[@]}" || status=$?
fi
exit "$status"
