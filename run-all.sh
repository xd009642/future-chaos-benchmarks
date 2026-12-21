#!/usr/bin/env bash
# Run every validation benchmark in the future-chaos-testing benchmark corpus.
# Usage:
#   ./run-all.sh [--runs N]
set -euo pipefail

RUNS=2

while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs) RUNS="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

fail=0

echo "================================"
echo "Future-chaos benchmark validation run"
echo "runs per cell: $RUNS"
echo "================================"
echo

for suite in \
    "benchmarks/lease-client/run.sh --validate --runs $RUNS all" \
    "benchmarks/bb8/run.sh --validate --runs $RUNS" \
    "benchmarks/bb8/run-notify.sh --validate --runs $RUNS" \
    "benchmarks/async-channel/run.sh --validate --runs $RUNS" \
    "benchmarks/async-lock/run.sh --validate --runs $RUNS" \
    "benchmarks/tower/run.sh --validate --runs $RUNS"
do
    echo "==> running: $suite"
    if $suite; then
        echo "    OK"
    else
        echo "    FAILED"
        fail=$((fail + 1))
    fi
    echo
done

# Scaffold-only suites can be built but don't have answer tests yet.
for suite in \
    "benchmarks/flume/run.sh --scaffold"
do
    echo "==> scaffolding: $suite"
    if $suite; then
        echo "    OK"
    else
        echo "    FAILED"
        fail=$((fail + 1))
    fi
    echo
done

echo "================================"
if [[ $fail -eq 0 ]]; then
    echo "All suites passed."
else
    echo "$fail suite(s) failed."
    exit 1
fi
