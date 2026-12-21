# Async bug zoo worklist

This is a living list of async Rust projects and bug classes worth adding to
the benchmark corpus. Each entry includes the project, how to obtain a broken
revision, the bug class, and the likely instrumented boundary.

The goal is to evaluate whether an agent using this skill can find known
fixed async bugs without prior knowledge of them. Start with the lease-client
corpus in `lease-client-benchmark-corpus.md`; expand into these targets once the
skill is stable.

## Selection criteria

A good benchmark candidate:

- Has a clear broken/fixed revision pair.
- The bug is observable from a consumer test (public behavior, resource
  cleanup, or deadline).
- Future-chaos can plausibly perturb the relevant poll boundary, **or** the
  agent can build a small async shim at the same boundary.
- The test compiles without needing external services or credentials.

## Candidate projects

### Tokio

Tokio itself has a long history of race fixes in its runtime, sync primitives,
and channels. Many fixes are in `tokio::sync`, `tokio::runtime`, and the
`mpsc`/`oneshot` channels.

**Why include it.** The sync primitives are where futurelocks and cancellation
leaks live. Bugs here are authoritative and the tests are self-contained.

**Candidate bug classes.**
- `mpsc`/`oneshot` races where a sender is dropped after `send()` returns but
  before the value is observed (e.g., `e4a0871`).
- `Mutex` or `RwLock` lock ordering under cancellation.
- `select!` macro waker interactions.
- `Semaphore` close/acquire races (e.g., `d47b174`).

**How to find candidate commits.** In a Tokio checkout, search:

```sh
git log --all --grep="race\|hang\|deadlock\|cancel\|waker\|leak" --oneline
```

Look for commits with regression tests but be aware that runtime internals may
require `cfg(tokio_unstable)` or `loom`/`miri` rather than future-chaos.

**Feasibility.** Mixed. Some Tokio bugs are in the scheduler itself and need
`loom` or custom task injection; future-chaos cannot perturb those. Others are
in async primitives and can be exercised by instrumented consumer tests.

### futures-rs

The `futures` crate provides `FuturesUnordered`, `Shared`, `JoinAll`, and many
combinators. Several real bugs involve `FuturesUnordered` waker ordering and
`Shared` cancellation.

**Candidate bug classes.**
- `FuturesUnordered` losing a wake after a future is replaced.
- `Shared` not propagating panics or cancellations correctly.
- `select!` combinator waker races.

**How to find candidate commits.**

```sh
git log --all --grep="race\|hang\|waker\|cancel" --oneline
```

**Feasibility.** Good for combinators; instrument the async function that
uses the combinator and watch for missing wakeups or leaked state.

### async-std

A smaller-ecosystem alternative executor with historical async bugs. Useful
for cross-executor validation.

**Candidate bug classes.**
- Task spawning/join race conditions.
- Stream combinators and cancellation.

**Feasibility.** Moderate; project maintenance has slowed, so recent bug fixes
are sparse.

### tower

**Candidate bug classes.**
- **Ready-cache cancellation observation** (`tower@22b6fc7` → `edd922d`).
  `ReadyCache` missed cancellation because `tokio`'s cooperative scheduling
  budget made the oneshot look pending. The existing regression test fails at
  130 pending services; `ExtraYields` can consume the budget and expose the
  bug with fewer services. A scaffold runner is at `benchmarks/tower/run.sh`.
- **`call_all` hang when stream pending** (`tower@??` → `cc9e5be`). The
  combinator entered a busy loop when the input stream returned `Pending`;
  instrumenting `call_all` with `ExtraYields` reproduces it.

**Feasibility.** Good; tower has a `tower-test` mock backend and a test
harness for `ready_cache` and `call_all`.

### flume

Flume provides multi-producer/multi-consumer channels with async support.

**Candidate bug classes.**
- **Async disconnect race** (`flume@ad3f450` → `5a17b3b`). A sender sends a
  value and is dropped between `recv_sync` and `is_disconnected`, causing the
  receiver to return `Disconnected` and lose the message. Poll-boundary chaos
  alone may not slow the receiver *between* those two synchronous calls; an
  agent may need a small shim or to instrument `recv_async` and the channel
  close path together. A scaffold runner is at `benchmarks/flume/run.sh`.
- **Unbounded memory usage in `RecvFut::poll_inner`** (`flume@??` →
  `50f67b9`). A cancellation leak in the async receive path.

**Feasibility.** Moderate; some races are intra-poll and need shims, but the
channel API is small and self-contained.

### hyper / reqwest

These crates sit at the boundary of async runtime and network I/O. Historical
bugs include connection pool hangs, retry races, and cancellation leaks.

**Candidate bug classes.**
- Connection pool exhaustion under cancellation.
- Retry after a request body was partially consumed.
- `SendRequest`/`Connection` races when the task is dropped.

**How to find candidate commits.** Look for commits labeled `fix(pool)`,
`fix(h2)`, or `fix(retry)`.

**Feasibility.** Good if the project has a `Mock` or in-memory IO backend
available; tests against real network calls are too slow and flaky for a
benchmark.

### rustls-tokio / async-tls / tokio-rustls

TLS handshakes are a classic source of missing timeouts and cancellation leaks.

**Candidate bug classes.**
- Handshake future cancelled mid-handshake leaving the session half-open.
- No deadline on TLS accept/connect.

**Feasibility.** Good if the crate exposes test-only memory backends.

### deadpool / bb8 / r2d2-async

Connection pools are rich hunting grounds for futurelocks, timeout bugs, and
cancellation leaks.

**Candidate bug classes.**
- Permits leaked after a checkout future is dropped.
- Pool exhaustion because a returned connection is not checked back in on error.
- Race between `get()` and pool shutdown.
- **Cancellation leak on drop/re-get** — a dropped connection queues a notify
  that spawns too many replacements on the next `get()`
  (`bb8`: `8210b0e` → `f02f40f`, bug class E).
  A harness is available at `benchmarks/bb8/run.sh`.
- **Bad connection drop starves waiters** — dropping a broken connection fails to
  wake waiters (`bb8`: `474c52d` → `cd5c510`, bug class I/C).
  A harness is available at `benchmarks/bb8/run-notify.sh`.
- **Bad connection drop starves waiters** — dropping a broken connection fails to
  wake waiters (`bb8`: `474c52d` → `cd5c510`, bug class I/C).

**How to instrument.** Wrap the checkout/return path with `ExtraYields` or
`StallAfterPolls`. Use `pool.state()` as an oracle.

**Feasibility.** Excellent; pools have clear invariants and can use mock
backends.

### async-channel / flume / tokio mpsc

Channels are the canonical source of lost-notification cancellation bugs.

**Candidate bug classes.**
- A parked sender/receiver is dropped and the wake is lost
  (`async-channel`: `0a53108` → `736bc72`, bug class I).
  A harness is available at `benchmarks/async-channel/run.sh`.
- Close races waking blocked waiters.

**Feasibility.** Excellent; tests are self-contained and need only an executor.

### async-lock

Mutex, RwLock, and Semaphore from the smol ecosystem. The RwLock upgrade path
has had cancellation bugs.

**Candidate bug classes.**
- **RwLock upgrade cancellation** — dropping an `upgrade()` future leaves the
  lock state corrupted so later writers hang
  (`async-lock`: `0b71083` → `90b1a30`, bug class C/E).
  A harness is available at `benchmarks/async-lock/run.sh`.

**Feasibility.** Good; state is inspectable via timeout tests.

### concurrent-queue

The smol-rs `concurrent-queue` crate is a low-level MPMC queue.

**Candidate bug classes.**
- **Drop-in-place vs. copy-then-drop** (`concurrent-queue@??` → `9de877f`).
  The old `Drop` impl read the value out of the slot and dropped the copy,
  leaving the original value leaked. A deterministic test with a Drop-counting
  type exposes it; `CanPanic` could also be used if the leak interacts with
  unwinding.

**Feasibility.** Good for deterministic regression tests; the queue is small
and has no external dependencies.

### dashmap

DashMap is a concurrent async-friendly HashMap. Although the map itself is
synchronous, it has had panic-safety bugs that can be reached from async
callers.

**Candidate bug classes.**
- **`map_in_place` abort during unwinding** (`dashmap@??` → `5514533`). The
  `AbortOnPanic` guard was not forgotten after the closure returned, so if the
  calling thread was already panicking the guard's drop aborted the process.
  `CanPanic` on an async future that reaches `map_in_place` during unwinding
  can expose the issue.

**Feasibility.** Moderate; requires constructing a scenario where a
 destructor calls `map_in_place` while unwinding.

### actix-net

Lower-level async networking primitives used by Actix.

**Candidate bug classes.**
- **Local-waker reentrant drop unsafety** (`actix-net@??` → `d3e975f`). A
  custom waker whose destructor called back into `LocalWaker` caused UB/leaks.
  `CanPanic` or a custom drop shim can reproduce it.

**Feasibility.** Moderate; the `local-waker` crate is small but the bug is in
waker drop ordering rather than a simple poll-boundary race.

### tower-http

Middleware and services built on tower.

**Candidate bug classes.**
- **Non-resetting body timeouts** (`tower-http@??` → `68cd6d8`). `DeadlineBody`
  was added because the previous timeout reset on every body chunk, so a slow
  stream never timed out. `NeverPoll` or `WithholdResult` on the body stream
  can expose missing/resetting timeouts.

**Feasibility.** Good if the middleware can be driven by an in-memory body
stream.

### sqlx

Database drivers with async interfaces. Historical bugs include connection
handling, transaction cleanup, and stream cancellation.

**Candidate bug classes.**
- Transaction `BEGIN`/`COMMIT` races.
- Stream drop not releasing the connection.
- Pool checkout hanging when the pool is shutting down.

**Feasibility.** Mixed; often needs a database or sqlx’s test harness.

### tonic / grpc-rs

Async gRPC stacks. Good for deadline and cancellation-propagation bugs.

**Candidate bug classes.**
- Streaming RPC cancellation not propagated.
- Timeout handling on bidirectional streams.

**Feasibility.** Requires in-memory transport or mock server.

### h2

HTTP/2 framing and stream state. Missed wakeups in trailers and flow-control
count leaks appear in the history.

**Candidate bug classes.**
- Missed wakeups when `poll_trailers` returns `Pending` without storing a
  waker (`4549c4f`).
- Flow-control capacity leaks on cancellation.

**Feasibility.** Moderate; the test harness uses mock streams, which is fine,
but some fixes are deep in stream state and may not be reproduced by
poll-boundary chaos alone.

## Methodology for adding a new case

1. Clone the target repo at the fixed revision and identify the regression
   test added by the fix commit.
2. Check out the parent revision (or a known-broken tag) and reproduce the
   failure manually. If the regression test exists only at the fixed revision,
   backport it as a patch for the broken worktree.
3. Ask: does the bug depend on poll scheduling? If yes, instrument the
   function where the await boundary matters. If it depends on hidden retries,
   build an async shim at the boundary.
4. Translate the regression test into a future-chaos test and create a
   broken/fixed patch pair.
5. Add a row to the corpus with:
   - project,
   - broken and fixed refs,
   - bug class from `bug-classes.md`,
   - recommended policy or shim,
   - manual reproduction notes,
   - a scoring key (detected / false positive / deterministic / requires-shim).

## Prioritization

For an initial benchmark, prioritize in this order:

1. Lease-client (`benchmarks/lease-client/run.sh`).
2. `bb8` connection-leak (`benchmarks/bb8/run.sh`) and bad-connection-notify
   (`benchmarks/bb8/run-notify.sh`).
3. `async-channel` forgotten blocked waiter (`benchmarks/async-channel/run.sh`).
4. `async-lock` RwLock upgrade cancellation (`benchmarks/async-lock/run.sh`).
5. `futures-rs` (`FuturesUnordered`, `Shared`).
6. hyper / reqwest with mock IO.
7. **Tokio semaphore close-acquire race** — currently requires `loom`/tokio's
   internal test harness; poll-boundary chaos alone is unlikely to reproduce
   the exact atomic race. Keep as a stretch goal.
8. **h2 `poll_trailers` missed wakeup** — requires the h2 mock test harness;
   feasible but more complex than the four harnessed cases above.

Don't exclude an issue just because it needs an async shim. Keep a separate
"requires runtime-internal state" out-of-scope list for bugs that cannot be
observed from any public async boundary.
