#!/usr/bin/env bash
# Lease-client async-bug benchmark harness.
#
# Usage:
#   benchmarks/lease-client/run.sh [mode] [options] [case...]
#
# Cases:
#   dead-lease    starved acquire hands back an expired lease
#   futurelock    DSQL fenced write waits on its own connection
#   issue-1       acquire gives up long before wait runs out
#   issue-3       DSQL connect stalled after TCP never times out
#   issue-5       Lease::release hangs when the holder task ends mid-call
#   issue-6       an Unknown takeover write restarts the wait (open issue)
#   issue-8       a fenced call the server stops answering never returns
#   example       the local Tokio-mutex futurelock example
#   all           every case (default for validate)
#
# Modes:
#   --scaffold        set up broken/fixed worktrees and wire future-chaos
#   --validate        apply evaluator patches and run the known tests
#   --agent-test DIR  apply agent patches and run the agent's test.txt
#
# Options:
#   --runs N                repetitions per cell (default 10)
#   --lease-client DIR      path to the lease-client checkout
#   --keep                  keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../lease-client" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$FC_ROOT/../lease-client-benchmark"
FC_BM_SCAFFOLD_PACKAGE_DIR=crates/lock-client

CASES=()
ALL_CASES=(dead-lease futurelock issue-1 issue-3 issue-5 issue-6 issue-8 example)

while [[ $# -gt 0 ]]; do
    case "$1" in
        --runs) FC_BM_RUNS="$2"; shift 2 ;;
        --lease-client) FC_BM_REPO_DIR="$(cd "$2" && pwd)"; shift 2 ;;
        --scaffold) FC_BM_MODE=scaffold; shift ;;
        --validate) FC_BM_MODE=validate; shift ;;
        --agent-test)
            FC_BM_MODE=agent-test
            FC_BM_AGENT_DIR="$(cd "$2" && pwd)"
            shift 2 ;;
        --keep) FC_BM_KEEP_WORKTREES=true; shift ;;
        all) CASES+=("${ALL_CASES[@]}"); shift ;;
        dead-lease|futurelock|issue-1|issue-3|issue-5|issue-6|issue-8|example)
            CASES+=("$1"); shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate lease-client checkout; use --lease-client" >&2
    exit 2
fi

if [[ ${#CASES[@]} -eq 0 ]]; then
    if [[ "$FC_BM_MODE" == "validate" ]]; then
        CASES=("${ALL_CASES[@]}")
    else
        CASES=(dead-lease)
    fi
fi

HEAD_REV=$(git -C "$FC_BM_REPO_DIR" rev-parse HEAD)

declare -A BROKEN_REV=(
    [dead-lease]=4b352833ff02fcf2d4a1a7ef5b256092bf8a5091
    [futurelock]=7d867d8c455e9096c688a80b62c00fead8242211
    [issue-1]=7d867d8c455e9096c688a80b62c00fead8242211
    [issue-3]=2128d14cd6c5d11e4b037fd9ef4c4eb444ac951c
    [issue-5]=9f7d9c61e512190b649ff729caf86fd3c79b41bc
    [issue-6]=$HEAD_REV
    [issue-8]=271dfeaf73bd30fc5dda136df495cd1bdfa53578
)

declare -A FIXED_REV=(
    [dead-lease]=4b352833ff02fcf2d4a1a7ef5b256092bf8a5091
    [futurelock]=27611d05a29eb16050c7f7a46e7639769bcb9693
    [issue-1]=$HEAD_REV
    [issue-3]=d0d24589d4bead6eeed063020f2dd03067138ed1
    [issue-5]=add9cfa3db282da062dd7920ba3765f86ea311d4
    [issue-6]=$HEAD_REV
    [issue-8]=800c3237ff902673a1af6e3b7733bfa58a41533d
)

run_case() {
    local case="$1"
    local answer="$SCRIPT_DIR/answer/$case"
    local broken_dir fixed_dir

    # Use per-case worktree directories because each case checks out a
    # different revision.
    FC_BM_REPRO_ROOT="$FC_ROOT/../lease-client-benchmark-$case"

    echo "== $case =="

    if [[ "$case" == "example" ]]; then
        if [[ "$FC_BM_MODE" == "scaffold" ]]; then
            echo "  (example is in-tree; run with: cargo run -p futurelock [--features future-chaos])"
        elif [[ "$FC_BM_MODE" == "validate" ]]; then
            echo "  local Tokio-mutex futurelock example"
            for mode in "" "--features future-chaos"; do
                local detected=0
                for ((i = 0; i < FC_BM_RUNS; i++)); do
                    if (cd "$FC_ROOT" && cargo run -q -p futurelock $mode 2>/dev/null) | grep -q "Futurelock reproduced"; then
                        detected=$((detected + 1))
                    fi
                done
                local label="chaos disabled"
                [[ -n "$mode" ]] && label="chaos enabled"
                echo "  $label: $detected/$FC_BM_RUNS runs detected the futurelock"
            done
        fi
        return 0
    fi

    broken_dir=$(fc_setup_worktree broken "${BROKEN_REV[$case]}")
    fixed_dir=$(fc_setup_worktree fixed "${FIXED_REV[$case]}")

    if [[ "$FC_BM_MODE" == "scaffold" ]]; then
        fc_scaffold_worktree "$broken_dir"
        fc_scaffold_worktree "$fixed_dir"
        echo "  broken: $broken_dir"
        echo "  fixed:  $fixed_dir"
        return 0
    fi

    if [[ "$FC_BM_MODE" == "validate" ]]; then
        fc_apply_patch "$broken_dir" "$answer/broken.patch"
        if [[ -f "$answer/fixed.patch" ]]; then
            fc_apply_patch "$fixed_dir" "$answer/fixed.patch" || {
                echo "  (fixed.patch did not apply; assuming the fixed revision already contains the test/fix)"
            }
        fi
        fc_run_test_file "$answer/test.txt"
        return 0
    fi

    if [[ "$FC_BM_MODE" == "agent-test" ]]; then
        fc_scaffold_worktree "$broken_dir"
        fc_scaffold_worktree "$fixed_dir"
        if [[ ! -f "$FC_BM_AGENT_DIR/test.txt" ]]; then
            echo "agent test directory must contain test.txt with labeled commands" >&2
            exit 2
        fi
        fc_apply_patch "$broken_dir" "$FC_BM_AGENT_DIR/broken.patch"
        if [[ -f "$FC_BM_AGENT_DIR/fixed.patch" ]]; then
            fc_apply_patch "$fixed_dir" "$FC_BM_AGENT_DIR/fixed.patch"
        fi
        fc_run_test_file "$FC_BM_AGENT_DIR/test.txt"
        return 0
    fi
}

echo "lease-client async-bug benchmark"
echo "lease-client: $FC_BM_REPO_DIR"
echo "mode:       $FC_BM_MODE"
echo "runs:       $FC_BM_RUNS"
echo "cases:      ${CASES[*]}"
echo

for case in "${CASES[@]}"; do
    run_case "$case"
    echo
done

echo "Worktrees are kept under $FC_BM_REPRO_ROOT for inspection."
