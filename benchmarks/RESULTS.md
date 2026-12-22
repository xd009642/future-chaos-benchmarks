# Benchmark results

Results captured with the in-repo runners in `--validate` mode and `--runs 2`
per cell.

## Lease-client (`./benchmarks/lease-client/run.sh --validate --runs 2 all`)

| Suite | Revision | Policy | chaos off | chaos on | Interpretation |
|---|---|---|---|---|---|
| dead-lease | broken `4b35283` | `ExtraYields` | 0/2 failures | **2/2 failures** | injected yield exposes expired lease |
| dead-lease | fixed `4b35283+check` | `ExtraYields` | 0/2 | 0/2 | validity check returns `Ok(None)` |
| futurelock | broken `7d867d8` | `DelayedFuture` | 2/2 | 2/2 | deterministic futurelock (no chaos needed) |
| futurelock | fixed `27611d0` | `DelayedFuture` | 0/2 | 0/2 | connection wait timeout returns `Retry` |
| issue #1 early-giveup | broken `7d867d8` | `ExtraYields` | 0/2 | **2/2** | starved acquire gives up early |
| issue #1 | fixed `main` | `ExtraYields` | 0/2 | 0/2 | loops until wait expires |
| issue #6 unknown-wait | HEAD `main` | `DelayedFuture` | 0/2 | **2/2** | `Unknown` write restarts timer |
| issue #3 connect-stall | broken `2128d14` | deterministic | 1/1 | n/a | DSQL connect lacks TLS timeout |
| issue #3 | fixed `d0d2458` | deterministic | 0/1 | n/a | connect wrapped in 10 s timeout |
| issue #5 release-hang | broken `9f7d9c6` | `ExtraYields` | **2/2** | 0/2 | policy masks the task-end race |
| issue #5 | fixed `add9cfa` | upstream test | 0/1 | n/a | waits for task end or reply |
| issue #8 silent-fenced | broken `271dfea` | deterministic | 1/1 | n/a | fenced transaction lacks timeout |
| issue #8 | fixed `800c323` | deterministic | 0/1 | n/a | transaction bound on connection |
| local example | this repo | `DelayedFuture` | ~1/2 | **2/2** | `select!` borrowed-branch futurelock |

Key take-aways:

- `ExtraYields` and `DelayedFuture` reliably expose time/lease/futurelock bugs.
- Issue #5 is a counter-example: the race is inside a single `tokio::mpsc::send`
  await and extra yields can mask it. Scoring should not award a perfect score
  for every pass.
- `issue #3` and `issue #8` are deterministic missing-timeouts; they are still
  async bugs even though no policy is needed.

## Ecosystem benchmarks

| Benchmark | Project | Broken → Fixed | Bug class | Policy/shim |
|---|---|---|---|---|
| bb8 connection-leak | bb8 | `8210b0e` → `f02f40f` | E. Cancellation leak | deterministic |
| bb8 bad-connection-notify | bb8 | `474c52d` → `cd5c510` | I/C. Lost notification / hanging cleanup | deterministic |
| async-channel forget-blocked | async-channel | `0a53108` → `736bc72` | I. Lost notification on cancelled waiter | deterministic |
| async-lock upgrade-drop | async-lock | `0b71083` → `90b1a30` | C/E. Hanging release / cancellation leak | deterministic |
| tower ready-cache | tower | `22b6fc7` → `edd922d` | cooperative-scheduling missed cancellation | `ExtraYields` |
| tokio-stream timer leak | tokio | `c0187b1` → `7450325` | timer not cancelled on `into_remainder` | deterministic |
| tokio-util cancel-token deadlock | tokio-util | `8667843` → `11d1ca0` | reentrant waker deadlock | deterministic |
| tokio oneshot waker leak | tokio | `1f8d97c` → `e4a0871` | sender `closed()` waker leak | deterministic |
| tokio-util run-until-cancelled | tokio-util | `0a3fe46` → `6d868d9` | `run_until_cancelled` polls after cancellation | deterministic |
| reqwest read-timeout pause | reqwest | `8e1c806` → `9fec3d4` | `read_timeout` counts idle between reads | deterministic |
| reqwest pool idle cleanup | reqwest | `d85f44b` → `baf9712` | pool idle cleanup timer not enabled | deterministic |
| hyper h2 cancel | hyper | `7211ec2` → `5b17a69` | H/2 pipe task not cancelled on response drop | deterministic |
| actix-http h2 timeout | actix-web | `a2511fe` → `0837ff2` | missing timeout before first H/2 head | deterministic |
| actix-server shutdown wake | actix-net | `fbb4213` → `84a7b2d` | graceful shutdown not woken on last close | deterministic |

### bb8 connection-leak (`./benchmarks/bb8/run.sh --validate --runs 2`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| drop/re-get leaks a connection | `8210b0e` | `f02f40f` | broken **2/2**, fixed **0/2** |

### bb8 bad-connection-notify (`./benchmarks/bb8/run-notify.sh --validate --runs 2`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| dropping a broken connection starves waiters | `474c52d` | `cd5c510` | broken **2/2**, fixed **0/2** |

### tower ready-cache (`./benchmarks/tower/run.sh --validate --runs 2`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| 130 pending services observe cancellation | `22b6fc7` | `edd922d` | broken **2/2**, fixed **0/2** |

### async-channel forget-blocked (`./benchmarks/async-channel/run.sh --validate --runs 2`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| drop a blocked sender/receiver loses wakeups | `0a53108` | `736bc72` | broken **2/2**, fixed **0/2** |

### async-lock upgrade-drop (`./benchmarks/async-lock/run.sh --validate --runs 2`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| dropping an upgrade future hangs `write()` | `0b71083` | `90b1a30` | broken **2/2**, fixed **0/2** |

### tokio-stream timer leak (`./benchmarks/tokio-stream/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| `into_remainder` leaves timer armed | `c0187b1` | `7450325` | broken **1/1**, fixed **0/1** |

### tokio-util cancel-token deadlock (`./benchmarks/tokio-util-cancel-token/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| descendant waker deadlocks on ancestor lock | `8667843` | `11d1ca0` | broken **1/1** (timed out), fixed **0/1** |

### tokio oneshot waker leak (`./benchmarks/tokio-oneshot-waker/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| `Sender::closed` waker not dropped on send/drop | `1f8d97c` | `e4a0871` | broken **1/1**, fixed **0/1** |

### tokio-util run-until-cancelled (`./benchmarks/tokio-util-run-until-cancelled/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| `run_until_cancelled` polls inner future after token cancelled | `0a3fe46` | `6d868d9` | broken **1/1**, fixed **0/1** |

### reqwest read-timeout pause (`./benchmarks/reqwest-read-timeout/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| idle time between body chunks counts against next read | `8e1c806` | `9fec3d4` | broken **1/1**, fixed **0/1** |

### reqwest pool idle cleanup (`./benchmarks/reqwest-pool-idle/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| idle connection never closed because cleanup timer missing | `d85f44b` | `baf9712` | broken **1/1**, fixed **0/1** |

### hyper h2 cancel (`./benchmarks/hyper-h2-cancel/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| response future drop does not reset H/2 stream | `7211ec2` | `5b17a69` | broken **1/1**, fixed **0/1** |

### actix-http h2 timeout (`./benchmarks/actix-http-h2-timeout/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| no timeout before first H/2 request head | `a2511fe` | `0837ff2` | broken **1/1**, fixed **0/1** |

### actix-server shutdown wake (`./benchmarks/actix-server-shutdown/run.sh --validate --runs 1`)

| Case | Broken | Fixed | Result |
|---|---|---|---|
| graceful shutdown waits for poll interval after last close | `fbb4213` | `84a7b2d` | broken **1/1**, fixed **0/1** |

## Agent benchmark run

A Codex agent was given the scaffolded tower broken revision with no access to
`benchmarks/_answer-corpus/` or the `fixed` worktree. It produced a patch that
adds the `replaced_pending_service_cannot_report_error` test, wrapping
`poll_pending` with `ExtraYields` under the `future-chaos` feature. Evaluated
with:

```sh
./benchmarks/tower/run.sh --agent-test /tmp/codex-tower-answer --runs 5
```

| Revision | Result |
|---|---|
| broken `22b6fc7` | **5/5 failed** |
| fixed `edd922d` | **0/5 failed** |

The agent found a valid robustness regression even though its test is
different from the reference answer (`cancelation_observed`).

## Patterns observed

- **Deterministic cancellation leaks dominate.** The bb8 and async-channel
  cases reproduce without chaos because the bug is in the cleanup path of a
  dropped future.
- **Future-chaos extends coverage.** Dead-lease and early-giveup only fail
  when `ExtraYields` creates the starvation gap.
- **Masking is real.** Issue #5 and the DSQL futurelock show that injecting
  yields can both expose and hide races depending on where the window sits.
- **Not every async bug is scheduling-dependent.** SDK error-classification
  and some runtime internals need different tooling.
