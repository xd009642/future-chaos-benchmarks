#!/usr/bin/env bash
# Benchmark for actix-http missing H/2 first-request-head timeout.
#
# Broken: a2511fe (parent of 0837ff2)
# Fixed:  0837ff2 (fix(http): enforce timeout before first h2 request head)
#
# Modes:
#   --scaffold        set up broken and fixed worktrees
#   --validate        apply the evaluator answer patch and run the known test
#   --agent-test DIR  apply the agent's patches and test.txt
#
# Options:
#   --runs N          repetitions per cell (default 10)
#   --actix-web DIR   path to the actix-web checkout (default ../async-bug-zoo/actix-web)
#   --keep            keep the worktrees when done
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common.sh"

FC_BM_REPO_DIR="$(cd "$FC_ROOT/../async-bug-zoo/actix-web" 2>/dev/null && pwd || echo "")"
FC_BM_REPRO_ROOT="$(cd "$FC_ROOT/../async-bug-zoo" && pwd)/actix-http-h2-timeout-benchmark"
FC_BM_BROKEN_REV=a2511fe5f4baf9241d711ee95e4d31fa35475311
FC_BM_FIXED_REV=0837ff2f1de195a2f9f18f126265c540ad3e0659
FC_BM_SCAFFOLD_PACKAGE_DIR=actix-http
FC_BM_ANSWER_DIR="$SCRIPT_DIR/answer"
FC_BM_TIMEOUT_SECONDS=60

fc_parse_args "$@"

if [[ -z "$FC_BM_REPO_DIR" ]]; then
    echo "could not locate actix-web checkout; use --actix-web" >&2
    exit 2
fi

echo "== actix-http H/2 first-request-head timeout =="
echo "runs per cell: $FC_BM_RUNS"
echo "actix-web:     $FC_BM_REPO_DIR"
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
        (cd "$FC_BM_REPRO_ROOT/broken" && cargo test -q -p actix-http --features http2 --test test_h2_timer --no-run) >/dev/null 2>&1 && echo "  broken: ok" || echo "  broken: build failed"
        (cd "$FC_BM_REPRO_ROOT/fixed" && cargo test -q -p actix-http --features http2 --test test_h2_timer --no-run) >/dev/null 2>&1 && echo "  fixed:  ok" || echo "  fixed: build failed"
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
