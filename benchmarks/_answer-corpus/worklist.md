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
- Future-chaos can plausibly perturb the relevant poll boundary.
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
  before the value is observed.
- `Mutex` or `RwLock` lock ordering under cancellation.
- `select!` macro waker interactions.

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

### hyper / reqwest / tower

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

**How to instrument.** Wrap the checkout/return path with `ExtraYields` or
`StallAfterPolls`.

**Feasibility.** Excellent; pools have clear invariants and can use mock
backends.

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

## Methodology for adding a new case

1. Clone the target repo at the fixed revision and identify the regression
test added by the fix commit.
2. Check out the parent revision (or a known-broken tag) and reproduce the
failure manually.
3. Ask: does the bug depend on poll scheduling? If yes, instrument the
function where the await boundary matters.
4. Translate the regression test into a future-chaos test and create a
broken/fixed patch pair.
5. Add a row to the corpus with:
   - project,
   - broken and fixed refs,
   - bug class from `bug-classes.md`,
   - recommended policy,
   - manual reproduction notes,
   - a scoring key (detected / false positive / deterministic / out of scope).

## Prioritization

For an initial benchmark, prioritize in this order:

1. Lease-client (already instrumented and documented).
2. deadpool / bb8 (small API surface, strong invariants).
3. futures-rs (`FuturesUnordered`, `Shared`).
4. hyper / reqwest with mock IO.
5. Tokio primitives only after confirming future-chaos can perturb the
specific boundary.

Keep a separate "out of scope" list for bugs that are deterministic logic
errors, protocol-layer mistakes, or pure memory-safety issues, because
future-chaos is a scheduling-perturbation tool rather than a general bug finder.
