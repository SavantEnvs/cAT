#!/usr/bin/env bash
#
# mayhem/build.sh — build cAT's fuzz harness + the upstream ctest suite.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image
# (ghcr.io/mayhemheroes/base) already exports the build contract: CC, CXX, LIB_FUZZING_ENGINE,
# SANITIZER_FLAGS (ASan+UBSan halting), DEBUG_FLAGS (-g -gdwarf-3), STANDALONE_FUZZ_MAIN, SRC.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# NB: SANITIZER_FLAGS uses `=` (no colon) on purpose — an explicit EMPTY value
# (`--build-arg SANITIZER_FLAGS=`) is honored and builds with NO sanitizers.
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# 1) Fuzz build: compile the library source (src/cat.c) TOGETHER with the harness, both under
#    $SANITIZER_FLAGS + $DEBUG_FLAGS, so the fuzzed parser code itself is instrumented.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE \
    -I"$SRC/src" "$SRC/mayhem/fuzz_parse.c" "$SRC/src/cat.c" \
    -o /mayhem/fuzz_parse

# 2) Standalone (non-fuzzer) run-once reproducer for the same harness.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS \
    -I"$SRC/src" "$STANDALONE_FUZZ_MAIN" "$SRC/mayhem/fuzz_parse.c" "$SRC/src/cat.c" \
    -o /mayhem/fuzz_parse-standalone

# 3) Test suite: the upstream cmake project builds libcat + all 30 test_* executables and
#    registers them with ctest. Build with the project's NORMAL flags (clean, unsanitized)
#    in a separate tree; mayhem/test.sh only RUNS ctest there.
rm -rf "$SRC/build-tests"
cmake -B "$SRC/build-tests" -S "$SRC" \
      -DCMAKE_C_COMPILER="$CC" \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_FLAGS="$COVERAGE_FLAGS"
cmake --build "$SRC/build-tests" -j"$MAYHEM_JOBS"
