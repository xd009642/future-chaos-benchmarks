#!/usr/bin/env bash
# Benchmark for hyper H/2 pipe task not cancelled on response future drop.
#
# Broken: 7211ec2 (parent of 5b17a69)
# Fixed:  5b17a69 (fix(http2): cancel sending client request body on response future drop)
#
# Modes:
#   --scaffold        set up broken and fixed worktrees
#   --validate        apply the evaluator answer patch and run the known test
#   --agent-test DIR  apply the agent's patches and test.txt
#
# Options:
#   --runs N          repetitions per cell (default 10)
#   --hyper DIR       path to the hyper checkout (default ../async-bug-zoo/hyper)
#   --keep            keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../async-bug-zoo/hyper" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$(cd "$FC_ROOT/../async-bug-zoo" && pwd)/hyper-h2-cancel-benchmark"
FC_BM_BROKEN_REV=7211ec25eff2ea6ee783817fee2a221d4eb2ed03
FC_BM_FIXED_REV=5b17a69ebcf969471c1a19b25ed2cb81299d1be6
FC_BM_SCAFFOLD_PACKAGE_DIR=.
FC_BM_ANSWER_DIR="$SCRIPT_DIR/answer"

fc_parse_args "$@"

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate hyper checkout; use --hyper" >&2
    exit 2
fi

echo "== hyper H/2 response-future drop cancellation bug =="
echo "runs per cell: $FC_BM_RUNS"
echo "hyper:         $FC_BM_REPO_DIR"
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
        (cd "$FC_BM_REPRO_ROOT/broken" && cargo test -q --features full --test client --no-run) >/dev/null 2>&1 && echo "  broken: ok" || echo "  broken: build failed"
        (cd "$FC_BM_REPRO_ROOT/fixed" && cargo test -q --features full --test client --no-run) >/dev/null 2>&1 && echo "  fixed:  ok" || echo "  fixed: build failed"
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
