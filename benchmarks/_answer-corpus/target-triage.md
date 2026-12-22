# Targeted triage: tokio, hyper, reqwest, axum, actix, deadpool

This is a focused pass over the repos the user asked about. For each project
we list concrete fix commits that look suitable for the
`future-chaos-testing` benchmark, with the broken commit, the bug class, the
upstream regression test, and a feasibility note.

Out of scope for this list:
- memory-safety / UB fixes (e.g., `actix-net@d3e975f` local-waker reentrant drop),
- runtime-internal races that only reproduce under `loom`/`miri`,
- pure protocol / HTTP-semantic fixes with no async scheduling angle,
- performance-only changes without an observable consumer failure.

## Legend

| Class | Meaning |
|---|---|
| C | cancellation leak / lost notification |
| I | lost wake-up |
| T | missing / wrong timeout |
| S | scheduling-sensitive race (coop budget, poll order) |
| F | futurelock |
| L | resource leak |

---

## Tokio

Tokio has many recent fixes in `tokio::sync`, `tokio::time`, and
`tokio-stream`. The most promising ones are self-contained and already have
regression tests.

| # | Class | Broken → Fixed | Test (added by fix) | Feasibility |
|---|---|---|---|---|
| T.1 | T/C | `c0187b1` → `7450325` | `drained_remainder_cancels_timeout` | **Excellent** — verified: test passes on fixed, fails on broken when backported. |
| T.2 | I (deadlock) | `11d1ca0^` → `11d1ca0` | `cancel_descendant_waker_can_access_ancestor` | **Excellent** — deterministic reentrant waker deadlock in `tokio-util::CancellationToken`. |
| T.3 | C | `6d868d9^` → `6d868d9` | `run_until_cancelled_test` extension | **Excellent** — `run_until_cancelled` polls the future even when token already cancelled. |
| T.4 | L | `e4a0871^` → `e4a0871` | `drops_tx_task_on_sender_drop`, `drops_tx_task_on_send` | **Good** — oneshot `Sender::closed` waker kept alive until receiver dropped; clear resource leak. |
| T.5 | I (deadlock) | `6303e18^` → `6303e18` | (in `tokio/tests/sync_broadcast.rs`) | **Good** — `broadcast::Receiver::drop` notifies while holding mutex; custom waker can deadlock. |
| T.6 | I (deadlock) | `3536cd6^` → `3536cd6` | (in `tokio/tests/sync_semaphore.rs`) | **Moderate** — `Semaphore::close` wakes waiters under lock; needs a waker that calls back into the semaphore. |
| T.7 | C/L | `d47b174^` → `d47b174` | `tokio/src/sync/tests/loom_semaphore_batch.rs` | **Moderate** — close races a batch acquire; regression test is a `loom` test, would need translation. |

### Verified case: T.1 `tokio-stream` `into_remainder` timer leak

```text
broken: c0187b1b035d88c25f42d1fc3e60011791ad8196
fixed:  74503254025eff290b41596b725deeb808bbea95
test:   drained_remainder_cancels_timeout
run:    cargo test -p tokio-stream --test chunks_timeout drained_remainder_cancels_timeout --features full
result: passes on fixed, fails on broken with backported test
```

The bug: `ChunksTimeout::into_remainder` took the buffered items but did not
cancel the deadline timer, so the adapter stayed registered with the time
driver and woke spuriously later.

---

## Reqwest

Reqwest fixes are mostly timeout / pool bugs and are easy to drive from the
public API.

| # | Class | Broken → Fixed | Test (added by fix) | Feasibility |
|---|---|---|---|---|
| R.1 | T | `9fec3d4^` → `9fec3d4` | `read_timeout_ignores_time_between_reads` | **Excellent** — `ReadTimeoutBody` reset the timer after a frame finished, so pause between reads counted against the next read. |
| R.2 | C/L | `baf9712^` → `baf9712` | `close_connection_after_idle_timeout` | **Excellent** — pool idle cleanup task was never enabled because `pool_timer` was not passed to `hyper_util`; connections stayed open. |
| R.3 | T | `d73d961^` → `d73d961` | (blocking client timeout) | **Good** — blocking client did not use request timeout for response body. |
| R.4 | T | `1abc4fc^` → `1abc4fc` | (wasm timeout classification) | **Moderate** — WASM-specific timeout detection; less general. |

### Recommended first addition: R.1

`read_timeout_ignores_time_between_reads` is small, deterministic, and uses
only `reqwest::Client::builder().read_timeout(...)` plus a tiny local HTTP
server. It does not need `future-chaos`; it is a missing-timeout bug.

---

## Hyper

Hyper has several cancellation / shutdown races. The H/2 pipe-task fix is the
most self-contained.

| # | Class | Broken → Fixed | Test (added by fix) | Feasibility |
|---|---|---|---|---|
| H.1 | C | `5b17a69^` → `5b17a69` | `h2_pipe_task_cancelled_on_response_future_drop` | **Excellent** — dropping the response future did not reset the H/2 send stream, leaking flow-control capacity. Test uses a mock h2 server. |
| H.2 | C/A | `97fff93^` → `97fff93` | `client_close_drains_pending_requests_on_reset/eof/without_shutdown` | **Moderate** — HTTP/1 dispatcher closed the callback channel before all in-flight sends published their result. Test is long but in-memory. |
| H.3 | C | `e70e536^` → `e70e536` | (in `tests/server.rs`) | **Moderate** — `OnUpgrade` future was not cancelled when the response rejected. Needs HTTP/1 upgrade plumbing. |
| H.4 | S/C | `5634b91^` → `5634b91` | **none** | **Moderate/Hard** — concurrent connection shutdown race; no regression test, would need to write one. |
| H.5 | protocol | `47c725c^` → `47c725c` | `tests/h1_ready_in_flight.rs` | **Low** — readiness state machine in HTTP/1 connection pool; more protocol than async scheduling. |

### Recommended first addition: H.1

The regression test is already in `tests/client.rs`, uses `h2` server builder
with `initial_window_size(0)`, times out the client request, and asserts the
server sees `RST_STREAM`. It separates broken/fixed cleanly.

---

## Axum

Axum's recent history is mostly features and docs. One cancellation-related
change stood out, but it is more of a refactor than a clear bug fix with a
regression test.

| # | Class | Broken → Fixed | Test | Feasibility |
|---|---|---|---|---|
| X.1 | C/refactor | `9d0c417^` → `9d0c417` | none added | **Low** — switches `axum::serve` to per-connection cancellation tokens. No observable failure / regression test. |

Verdict: **skip axum for now** unless we can find an older issue with a
reproducible hang.

---

## Actix-web

Actix-web has several timeout enforcement fixes in H/2 and keep-alive
handling. The H/2 first-head timeout is the cleanest.

| # | Class | Broken → Fixed | Test (added by fix) | Feasibility |
|---|---|---|---|---|
| AW.1 | T | `0837ff2^` → `0837ff2` | `actix-http/tests/test_h2_timer.rs` | **Excellent** — request timeout was not enforced before the first H/2 request head arrived. |
| AW.2 | T | `a2511fe^` → `a2511fe` | same file | **Good** — timeout not enforced while peeking for h2c upgrade. |
| AW.3 | T | `dbc3c3e^`/`b6fbada^` → `dbc3c3e`/`b6fbada` | (security fix, no public regression test details) | **Moderate** — keep-alive partial-head timeout; may need a crafted request. |
| AW.4 | T/feature | `1137706^` → `1137706` | — | **Low** — adds response body idle timeout; feature, not a bug fix. |

### Recommended first addition: AW.1

The fix adds `first_head_timer` to the H/2 dispatcher and a test that stalls
the client after the TLS handshake. It needs an H/2 connection but no
external service.

---

## Actix-net

Two graceful-shutdown / worker-availability fixes are in scope. They are
lower-level but observable through the public server API.

| # | Class | Broken → Fixed | Test (added by fix) | Feasibility |
|---|---|---|---|---|
| AN.1 | I/C | `84a7b2d^` → `84a7b2d` | (in `actix-server/tests/server.rs`) | **Good** — graceful shutdown did not wake when the last connection closed, relying on a 1 s poll interval. |
| AN.2 | race | `f22be1d^` → `f22be1d` | (unit test in `actix-server/src/worker.rs`) | **Moderate** — accept thread incremented the connection count *after* sending it to the worker, causing availability races. |
| AN.3 | UB | `d3e975f^` → `d3e975f` | — | **Out of scope** — reentrant waker drop unsafety. |

### Recommendation

AN.1 is the better benchmark case: it has a clear observable behavior
(shutdown delayed / not delayed), and the fix removes a polling interval.

---

## Actix-extras

| # | Class | Broken → Fixed | Test | Feasibility |
|---|---|---|---|---|
| AE.1 | C | `590b18a4^` → `590b18a4` | none added | **Moderate/Low** — cancels pending automatic PONG frames on websocket session shutdown. No regression test in the commit. |

Verdict: **skip unless we write our own oracle test**.

---

## Deadpool

Deadpool's recent history is mostly features and the statement-cache
coalescing change. None of the recent fixes are clear async scheduling/timeout
bugs with simple regression tests.

| # | Class | Broken → Fixed | Test | Feasibility |
|---|---|---|---|---|
| D.1 | perf/race | `85d3405^` → `85d3405` | unit tests in `deadpool-postgres/src/statement_cache.rs` | **Low** — avoids redundant `PREPARE`s; not a failure, more of a performance/behavior optimization. |

Verdict: **skip deadpool** for this pass unless we dig much further back in
history.

---

## Recommended shortlist to add next

1. **tokio-stream T.1** (`c0187b1` → `7450325`) — timer cancellation leak.
2. **tokio-util T.2** (`11d1ca0^` → `11d1ca0`) — `CancellationToken` reentrant waker deadlock.
3. **tokio-util T.3** (`6d868d9^` → `6d868d9`) — `run_until_cancelled` polls after cancellation.
4. **tokio T.4** (`e4a0871^` → `e4a0871`) — oneshot `closed()` waker leak.
5. **reqwest R.1** (`9fec3d4^` → `9fec3d4`) — `read_timeout` counts inter-read pause.
6. **reqwest R.2** (`baf9712^` → `baf9712`) — pool idle cleanup disabled.
7. **hyper H.1** (`5b17a69^` → `5b17a69`) — H/2 pipe task not cancelled on response drop.
8. **actix-web AW.1** (`0837ff2^` → `0837ff2`) — H/2 first-head timeout missing.
9. **actix-net AN.1** (`84a7b2d^` → `84a7b2d`) — graceful shutdown wake on last connection close.

That would grow the real-world corpus from 13 to roughly 22 cases, with good
coverage of tokio primitives, HTTP clients, and servers.

## Implementation status

All of the recommended cases above have been implemented and validated:

| Case | Runner | Status |
|---|---|---|
| T.1 tokio-stream timer leak | `benchmarks/tokio-stream/run.sh` | validated |
| T.2 tokio-util cancel-token deadlock | `benchmarks/tokio-util-cancel-token/run.sh` | validated |
| T.3 tokio-util run-until-cancelled | `benchmarks/tokio-util-run-until-cancelled/run.sh` | validated |
| T.4 tokio oneshot waker leak | `benchmarks/tokio-oneshot-waker/run.sh` | validated |
| R.1 reqwest read-timeout pause | `benchmarks/reqwest-read-timeout/run.sh` | validated |
| R.2 reqwest pool idle cleanup | `benchmarks/reqwest-pool-idle/run.sh` | validated |
| H.1 hyper h2 cancel | `benchmarks/hyper-h2-cancel/run.sh` | validated |
| AW.1 actix-http h2 timeout | `benchmarks/actix-http-h2-timeout/run.sh` | validated |
| AN.1 actix-server shutdown wake | `benchmarks/actix-server-shutdown/run.sh` | validated |

The real-world corpus now covers tokio primitives, HTTP clients, and servers
in addition to the original lease-client / ecosystem cases.
