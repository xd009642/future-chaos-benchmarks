#!/usr/bin/env bash
# Benchmark async-channel's lost-notification-on-cancelled-waiter bug.
#
# Usage:
#   benchmarks/async-channel/run.sh [options]
#
# Modes:
#   --scaffold        set up broken and fixed worktrees, wire future-chaos
#   --validate        apply the evaluator answer patch and run the known test
#   --agent-test DIR  apply the agent's broken.patch/fixed.patch and test.txt
#
# Options:
#   --runs N            repetitions per cell (default 5)
#   --async-channel DIR path to the async-channel checkout
#   --keep              keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../async-bug-zoo/async-channel" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$(cd "$FC_ROOT/../async-bug-zoo" && pwd)/async-channel-benchmark"
FC_BM_BROKEN_REV=0a53108
FC_BM_FIXED_REV=736bc72
FC_BM_SCAFFOLD_PACKAGE_DIR=.
FC_BM_ANSWER_DIR="$SCRIPT_DIR/answer"

fc_parse_args "$@"

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate async-channel checkout; use --async-channel" >&2
    exit 2
fi

echo "== async-channel: dropping a blocked waiter loses notifications =="
echo "runs per cell: $FC_BM_RUNS"
echo "async-channel: $FC_BM_REPO_DIR"
echo "mode:          $FC_BM_MODE"
echo

fc_setup_worktree broken "$FC_BM_BROKEN_REV"
fc_setup_worktree fixed "$FC_BM_FIXED_REV"

case "$FC_BM_MODE" in
    scaffold)
        fc_scaffold_worktree "$FC_BM_REPRO_ROOT/broken"
        fc_scaffold_worktree "$FC_BM_REPRO_ROOT/fixed"
        echo "Scaffold applied:"
        echo "  broken: $FC_BM_REPRO_ROOT/broken"
        echo "  fixed:  $FC_BM_REPRO_ROOT/fixed"
        ;;
    validate)
        fc_apply_patch "$FC_BM_REPRO_ROOT/broken" "$FC_BM_ANSWER_DIR/broken.patch"
        fc_run_test_file "$FC_BM_ANSWER_DIR/test.txt"
        ;;
    agent-test)
        fc_scaffold_worktree "$FC_BM_REPRO_ROOT/broken"
        fc_scaffold_worktree "$FC_BM_REPRO_ROOT/fixed"
        if [[ ! -f "$FC_BM_AGENT_DIR/test.txt" ]]; then
            echo "agent test directory must contain test.txt with broken:/fixed: commands" >&2
            exit 2
        fi
        fc_apply_patch "$FC_BM_REPRO_ROOT/broken" "$FC_BM_AGENT_DIR/broken.patch"
        if [[ -f "$FC_BM_AGENT_DIR/fixed.patch" ]]; then
            fc_apply_patch "$FC_BM_REPRO_ROOT/fixed" "$FC_BM_AGENT_DIR/fixed.patch"
        fi
        fc_run_test_file "$FC_BM_AGENT_DIR/test.txt"
        ;;
    *)
        echo "unknown mode: $FC_BM_MODE" >&2
        exit 2
        ;;
esac

echo
echo "Worktrees are kept under $FC_BM_REPRO_ROOT for inspection."
