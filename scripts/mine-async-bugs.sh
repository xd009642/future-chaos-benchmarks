#!/usr/bin/env bash
# Mine a cloned async Rust repo for candidate future-chaos benchmark commits.
# Example:
#   scripts/mine-async-bugs.sh ../async-bug-zoo/async-channel
set -euo pipefail

repo="${1:-}"
if [[ -z "$repo" ]]; then
    echo "usage: $0 <path-to-cloned-repo>" >&2
    exit 2
fi

cd "$repo"

echo "=== Candidate fix commits ==="
git log --all --oneline \
    --grep="hang\|deadlock\|race\|waker\|cancel\|leak\|futurelock\|starvation\|timeout\|fix(sync)\|fix(mpsc)\|fix(mutex)\|fix(rwlock)\|fix(select)\|fix(oneshot)\|fix(util)\|fix(pool)" \
    | head -60

echo
echo "=== Recent commits touching async public surfaces ==="
git log --all --oneline -- 'src/**/*.rs' 'tests/**/*.rs' | head -30
