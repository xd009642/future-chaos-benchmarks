#!/usr/bin/env bash
# Scaffold for the tower ready-cache cancellation-observation bug.
#
# Broken: 22b6fc7 (parent of edd922d)
# Fixed:  edd922d (ready-cache: Ensure cancelation can be observed)
#
# Modes:
#   --scaffold        set up broken and fixed worktrees, wire future-chaos
#   --validate        apply the evaluator answer patch and run the known test
#   --agent-test DIR  apply the agent's broken.patch/fixed.patch and test.txt
#
# Options:
#   --runs N          repetitions per cell (default 10)
#   --tower DIR       path to the tower checkout (default ../async-bug-zoo/tower)
#   --keep            keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../async-bug-zoo/tower" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$(cd "$FC_ROOT/../async-bug-zoo" && pwd)/tower-benchmark"
FC_BM_BROKEN_REV=22b6fc743bbf10a58cd26398ce3bd8e90a839e46
FC_BM_FIXED_REV=edd922d6d089f8a267e0427293bf09601323bb30
FC_BM_SCAFFOLD_PACKAGE_DIR=tower
FC_BM_ANSWER_DIR="$SCRIPT_DIR/answer"

fc_parse_args "$@"

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate tower checkout; use --tower" >&2
    exit 2
fi

echo "== tower ready-cache cancellation bug =="
echo "runs per cell: $FC_BM_RUNS"
echo "tower:         $FC_BM_REPO_DIR"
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
        echo "Build check with future-chaos enabled:"
        (cd "$FC_BM_REPRO_ROOT/broken" && cargo test -q -p tower --features full,future-chaos --no-run) >/dev/null 2>&1 && echo "  broken: ok" || echo "  broken: build failed"
        (cd "$FC_BM_REPRO_ROOT/fixed" && cargo test -q -p tower --features full,future-chaos --no-run) >/dev/null 2>&1 && echo "  fixed:  ok" || echo "  fixed:  build failed"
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
