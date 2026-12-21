#!/usr/bin/env bash
# Common helpers for the future-chaos benchmark runners.
#
# Source this file from each run.sh, then call fc_parse_args and use the
# helper functions. Each caller must set:
#   FC_BM_REPO_DIR      - path to the source checkout
#   FC_BM_REPRO_ROOT    - path where worktrees are created (outside the
#                         future-chaos workspace)
#   FC_BM_BROKEN_REV
#   FC_BM_FIXED_REV
#   FC_BM_SCAFFOLD_PATCH
#   FC_BM_ANSWER_DIR    - optional; needed for --validate
#
# The caller may also set FC_BM_KEEP_WORKTREES and FC_BM_TIMEOUT_SECONDS.
set -euo pipefail

FC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../future-chaos" && pwd)"
if [[ ! -f "$FC_ROOT/Cargo.toml" ]]; then
    echo "Could not locate future-chaos crate at $FC_ROOT" >&2
    echo "Please clone future-chaos as a sibling of this repo." >&2
    exit 2
fi
export GIT_CONFIG_SYSTEM=/dev/null
export GIT_CONFIG_GLOBAL=/dev/null

FC_BM_RUNS=5
FC_BM_MODE=scaffold
FC_BM_AGENT_DIR=""
FC_BM_KEEP_WORKTREES=false
FC_BM_TIMEOUT_SECONDS=""

fc_parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --runs) FC_BM_RUNS="$2"; shift 2 ;;
            --scaffold) FC_BM_MODE=scaffold; shift ;;
            --validate) FC_BM_MODE=validate; shift ;;
            --agent-test)
                FC_BM_MODE=agent-test
                FC_BM_AGENT_DIR="$(cd "$2" && pwd)"
                shift 2 ;;
            --keep) FC_BM_KEEP_WORKTREES=true; shift ;;
            *) echo "unknown argument: $1" >&2; exit 2 ;;
        esac
    done
}

fc_setup_worktree() {
    local name="$1" rev="$2"
    local dir="$FC_BM_REPRO_ROOT/$name"
    git -C "$FC_BM_REPO_DIR" worktree prune >/dev/null 2>&1 || true
    mkdir -p "$FC_BM_REPRO_ROOT"
    if [[ -d "$dir" ]]; then
        # Recycle an existing worktree: remove the old checkout and create a
        # fresh one at the requested revision so stale patches or test files
        # from earlier runs cannot contaminate the results.
        git -C "$FC_BM_REPO_DIR" worktree remove --force "$dir" >/dev/null 2>&1 || true
    fi
    git -C "$FC_BM_REPO_DIR" worktree add --detach "$dir" "$rev" >/dev/null
    echo "$dir"
}

fc_apply_patch() {
    local worktree="$1" patch="$2"
    local tmp
    tmp=$(mktemp)
    sed "s|@FUTURE_CHAOS_DIR@|$FC_ROOT|g" "$patch" > "$tmp"
    git -C "$worktree" apply --whitespace=nowarn "$tmp" || {
        echo "patch failed: $patch" >&2
        rm -f "$tmp"
        return 1
    }
    rm -f "$tmp"
}

fc_scaffold_worktree() {
    local worktree="$1"
    local pkg_dir="${FC_BM_SCAFFOLD_PACKAGE_DIR:-.}"
    if ! grep -q 'future-chaos' "$worktree/$pkg_dir/Cargo.toml"; then
        (cd "$worktree/$pkg_dir" && cargo add future-chaos --path "$FC_ROOT" --optional --quiet)
    fi
}

fc_run_command() {
    local dir="$1"; shift
    if [[ -n "$FC_BM_TIMEOUT_SECONDS" ]]; then
        (cd "$dir" && timeout "$FC_BM_TIMEOUT_SECONDS" "$@") >/dev/null 2>&1
    else
        (cd "$dir" && "$@") >/dev/null 2>&1
    fi
}

fc_run_cell() {
    local runs="$1" dir="$2"; shift 2
    local failures=0 i
    for ((i = 0; i < runs; i++)); do
        if ! fc_run_command "$dir" "$@"; then
            failures=$((failures + 1))
        fi
    done
    echo "$failures"
}


fc_run_test_file() {
    local test_file="$1"
    local broken_dir="$FC_BM_REPRO_ROOT/broken"
    local fixed_dir="$FC_BM_REPRO_ROOT/fixed"
    local line label cmd dir failures

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" || "$line" =~ ^# ]] && continue
        label="${line%%:*}"
        cmd="${line#*: }"
        case "$label" in
            broken*) dir="$broken_dir" ;;
            fixed*)  dir="$fixed_dir" ;;
            *) echo "unknown test label '$label' in test file" >&2; return 1 ;;
        esac
        failures=$(fc_run_cell "$FC_BM_RUNS" "$dir" bash -c "$cmd")
        echo "  $label: $failures/$FC_BM_RUNS failed"
    done < "$test_file"
}

fc_cleanup() {
    if [[ "$FC_BM_KEEP_WORKTREES" != true ]]; then
        for dir in "$FC_BM_REPRO_ROOT"/{broken,fixed}; do
            if [[ -d "$dir" ]]; then
                git -C "$FC_BM_REPO_DIR" worktree remove --force "$dir" >/dev/null 2>&1 || true
            fi
        done
        rmdir "$FC_BM_REPRO_ROOT" 2>/dev/null || true
    fi
}
