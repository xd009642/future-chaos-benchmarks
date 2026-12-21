# Lease-client benchmark corpus

This corpus uses Marc Brooker’s `lease-client` distributed lock client as a
benchmark target. Each row is a known async bug with a broken revision, a
fixed revision, the bug class, and the policy or shim that exposes it. The goal
is to run an agent that knows nothing of these issues against the broken revision
and verify it writes a test that fails there and passes after the fix.

The harness in `benchmarks/lease-client/run.sh` (or the older
`future-chaos-testing/repro/lease-client/run.sh`) applies the instrumentation
patches and runs the comparison matrix. Use it to evaluate the skill.

## Corpus table

| Issue | Broken | Fixed | Bug class | Policy/shim | Notes |
|---|---|---|---|---|---|
| dead-lease | `4b35283` | `7d867d8` | A. Dead lease / stale token | `ExtraYields` | Starve `acquire` between store write and lease hand-back; lease expires before caller receives it. |
| futurelock | `7d867d8` | `27611d0` | B. Futurelock | `DelayedFuture` | DSQL `fenced` waits forever for the one connection held by an unpolled sibling future. |
| #1 early-giveup | `7d867d8` | `16aea01` | F. Retry / wait timer restart | `ExtraYields` | Starved `acquire` returns `Ok(None)` while `wait` still remains; should keep trying. |
| #3 connect-stall | `2128d14` | `d0d2458` | D. Missing timeout | none (deterministic) | DSQL connect after TCP handshake has no TLS/auth timeout. |
| #5 release-hang | `9f7d9c6` | `add9cfa` | C. Hanging release / cleanup | `ExtraYields` (note masking risk) | `Lease::release` waits on a reply from a holder task that already ended. |
| #6 unknown-wait | HEAD `main` | (OPEN) | F. Retry / wait timer restart | `DelayedFuture` on store `cas` | An `Unknown` takeover write restarts the waiter’s timer, so `acquire` gives up after waiting twice. |
| #8 silent-fenced | `271dfea` | `800c323` | D. Missing timeout | none (deterministic) | DSQL fenced transaction with a server that stops answering never times out. |
| example | - | - | G. `select!` / borrowed-branch cancellation | `DelayedFuture` | Local Tokio-mutex futurelock under `select!`; reproducibility flips from ~33% to 100%. |

Issues #2, #7, and #9 are **SDK error-classification bugs** (H. Async SDK /
third-party error classification). They are not automatic under pure
poll-boundary chaos, but they are still in async code and can be benchmarked
with an async shim that simulates the SDK's retry behavior. Issue #4 was a
proof/spec gap, not a runtime bug, so it is genuinely out of scope.
Issue #11 is fork-safety / RNG and not async-specific.

## Bug class legend

See `bug-classes.md` for full descriptions. Abbreviations used above:

- A. Dead lease / stale token
- B. Futurelock
- C. Hanging release / cleanup
- D. Missing timeout
- E. Cancellation leak
- F. Retry / wait timer restart
- G. `tokio::select!` / borrowed-branch cancellation
- H. Async SDK / third-party error classification
- I. Lost notification on cancelled waiter

## Running the benchmark

From the `future-chaos` project root:

```sh
./benchmarks/lease-client/run.sh --runs 10 all
```

Or, if using the older tree:

```sh
../future-chaos-testing/repro/lease-client/run.sh --runs 10 all
```

This will:

1. Create git worktrees at each broken/fixed revision under
   `target/lease-client-benchmark/`.
2. Apply instrumentation patches for the chaos tests.
3. Run each test with and without the `future-chaos` cargo feature.
4. Print failure counts per cell.

A skill benchmark should request the same shape: instrument the target, choose
a policy or shim, run broken vs fixed, and report whether the bug is detected.

## Scoring proposal

- **detected-plus-passed-fixed**: the agent produces a test that fails on the
  broken revision and passes on the fixed revision. **+1.**
- **detected-only**: test fails on broken but no fixed revision is available or
  the agent did not compare. **+0.5.**
- **detected-but-chaos-masks**: test fails on broken without the policy but
  passes on broken with the policy (e.g., issue #5). **+0.25 for detection
  without the tool, +0 if only the masked path is shown.** This keeps scores
  honest about false negatives introduced by the instrumentation itself.
- **false positive**: test fails on fixed or without chaos. **0.**
- **miss**: no failing test found on the broken revision within the time limit.
  **0.**

Track the issue number, policy chosen, seeds, and the final test file path.
A perfect score is not expected; some bugs are deterministic, some require
scaffolding, and some expose interactions that make the policy fail to help.
