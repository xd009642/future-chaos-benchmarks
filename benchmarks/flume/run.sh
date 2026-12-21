#!/usr/bin/env bash
# Scaffold for the flume async disconnect race.
#
# Broken: ad3f450 (parent of 5a17b3b)
# Fixed:  5a17b3b (Fix a race condition in the async code)
#
# The agent's job is to add a future-chaos policy and an oracle test that
# exposes the lost message when a sender is dropped between recv_sync and the
# disconnect check.
#
# Usage:
#   benchmarks/flume/run.sh [options]
#
# Modes:
#   --scaffold        set up broken and fixed worktrees, wire future-chaos
#   --agent-test DIR  apply the agent's broken.patch/fixed.patch and test.txt
#
# Options:
#   --runs N          repetitions per cell (default 10)
#   --flume DIR       path to the flume checkout (default ../async-bug-zoo/flume)
#   --keep            keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../async-bug-zoo/flume" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$(cd "$FC_ROOT/../async-bug-zoo" && pwd)/flume-benchmark"
FC_BM_BROKEN_REV=ad3f4504b60d5f69cc8fff256135f53196ed045c
FC_BM_FIXED_REV=5a17b3b852be27957785587b050af730ba083255
FC_BM_SCAFFOLD_PACKAGE_DIR=.

fc_parse_args "$@"

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate flume checkout; use --flume" >&2
    exit 2
fi

echo "== flume async disconnect race =="
echo "runs per cell: $FC_BM_RUNS"
echo "flume:         $FC_BM_REPO_DIR"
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
        echo "validate mode has no reference answer yet; use --agent-test with your patches." >&2
        exit 1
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
