#!/usr/bin/env bash
#
# mayhem/test.sh — RUN cAT's own upstream test suite (the 30 ctest-registered test_*
# executables that mayhem/build.sh built into $SRC/build-tests). Each upstream test
# asserts parser behavior/output with assert() (golden ack/run strings), so a neutered
# exit(0) library fails the suite. Emits a CTRF report; exits non-zero iff failed>0.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Do NOT build here — build.sh produced the runners. Fail loudly if they're missing.
if [ ! -f "$SRC/build-tests/CTestTestfile.cmake" ]; then
  echo "FATAL: $SRC/build-tests missing — mayhem/build.sh did not build the test suite" >&2
  emit_ctrf "cmake-ctest" 0 1 0
  exit 1
fi

out="$(cd "$SRC/build-tests" && ctest --output-on-failure -j"$MAYHEM_JOBS" 2>&1)"
status=$?
echo "$out"

# ctest summary line: "100% tests passed, 0 tests failed out of 30"
total="$(echo "$out" | sed -n 's/.*tests failed out of \([0-9][0-9]*\).*/\1/p' | tail -1)"
failed="$(echo "$out" | sed -n 's/.*, \([0-9][0-9]*\) tests failed out of.*/\1/p' | tail -1)"
if [ -z "$total" ] || [ -z "$failed" ]; then
  echo "FATAL: could not parse ctest summary" >&2
  emit_ctrf "cmake-ctest" 0 1 0
  exit 1
fi
passed=$(( total - failed ))
[ "$status" -ne 0 ] && [ "$failed" -eq 0 ] && failed=1 && passed=$(( total - 1 ))

# Known-answer probe through a dynamically-linked example binary: feed a fixed AT dialog to
# `basic` and require the exact computed output (parsed vars echoed back + acks). Upstream's
# test_* binaries signal failure only via assert/abort exit codes; this KAT asserts an actual
# OUTPUT value, so a neutered libcat (exit-0 no-op) cannot pass. Unconditional: missing
# binary => FAIL.
kat_expected='
OK
some printing at (2,4) with text "test"

OK
Bye!'
kat_actual="$(printf 'AT+PRINT=2,4,"test"\nAT+PRINT\nAT#QUIT\n' | "$SRC/build-tests/bin/basic" 2>/dev/null)"
if [ "$kat_actual" = "$kat_expected" ]; then
  passed=$(( passed + 1 ))
else
  echo "KAT FAILED: basic example did not produce the expected parsed output" >&2
  failed=$(( failed + 1 ))
fi

emit_ctrf "cmake-ctest" "$passed" "$failed" 0
