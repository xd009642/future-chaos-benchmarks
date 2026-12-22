#!/usr/bin/env bash
# Benchmark for reqwest pool idle cleanup not running.
#
# Broken: d85f44b (parent of baf9712)
# Fixed:  baf9712 (fix: pass pool_timer to hyper_util to enable the idle cleanup task)
#
# Modes:
#   --scaffold        set up broken and fixed worktrees
#   --validate        apply the evaluator answer patch and run the known test
#   --agent-test DIR  apply the agent's patches and test.txt
#
# Options:
#   --runs N          repetitions per cell (default 10)
#   --reqwest DIR     path to the reqwest checkout (default ../async-bug-zoo/reqwest)
#   --keep            keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../async-bug-zoo/reqwest" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$(cd "$FC_ROOT/../async-bug-zoo" && pwd)/reqwest-pool-idle-benchmark"
FC_BM_BROKEN_REV=d85f44b217f36f8bef065fe95877eab98c52c2e5
FC_BM_FIXED_REV=baf9712df1ebfc3a5ed8504e1ab3372baf94b0ac
FC_BM_SCAFFOLD_PACKAGE_DIR=.
FC_BM_ANSWER_DIR="$SCRIPT_DIR/answer"

fc_parse_args "$@"

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate reqwest checkout; use --reqwest" >&2
    exit 2
fi

echo "== reqwest pool idle cleanup bug =="
echo "runs per cell: $FC_BM_RUNS"
echo "reqwest:       $FC_BM_REPO_DIR"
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
        echo
        echo "Build check:"
        (cd "$FC_BM_REPRO_ROOT/broken" && cargo test -q --test client --no-run) >/dev/null 2>&1 && echo "  broken: ok" || echo "  broken: build failed"
        (cd "$FC_BM_REPRO_ROOT/fixed" && cargo test -q --test client --no-run) >/dev/null 2>&1 && echo "  fixed:  ok" || echo "  fixed: build failed"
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
