# `future-chaos-testing` benchmark corpus summary

This document describes the known async bugs that the
`future-chaos-benchmarks` harness uses to evaluate the
`future-chaos-testing` skill. For every case it lists:

- the real upstream bug (issue / commit),
- the future-chaos or deterministic test used in the benchmark,
- whether the bug is fixed upstream and what regression test the upstream
  project added, if any.

The corpus lives in the separate `future-chaos-benchmarks` repo so that the
skill itself cannot be poisoned with commit SHAs or answer patches.

## Bug-class shorthand

| Shorthand | Meaning |
|---|---|
| A | async cancellation / `select!` cancellation |
| C | cancellation leak / lost notification |
| E | early return / early give-up |
| F | futurelock (awaiting a future that will never be polled again) |
| I | lost wake-up / missing notification |
| S | scheduling-sensitive race (cooperative scheduling, poll ordering) |
| T | missing timeout |

## Corpus overview

| # | Project | Bug class | Broken → Fixed | Status | Upstream regression test |
|---|---|---|---|---|---|
| A.1 | lease-client | A/E | `4b35283` → `7d867d8` | fixed | modified existing `starved_acquire_never_yields_a_valid_lease_beside_a_new_holder` |
| A.2 | lease-client | F | `7d867d8` → `27611d0` | fixed | enabled `fenced_does_not_futurelock_behind_an_unpolled_fenced` |
| A.3 | lease-client | A/E | `7d867d8` → `16aea01` | fixed | `acquire_keeps_trying_after_a_slow_resolution` |
| A.4 | lease-client | T | `2128d14` → `d0d2458` | fixed | `a_connect_that_stalls_after_tcp_is_given_up` |
| A.5 | lease-client | C/A | `9f7d9c6` → `add9cfa` | fixed | `release_returns_when_the_lease_was_just_lost` |
| A.6 | lease-client | E | `main` (open issue #6) | **open** | none yet |
| A.7 | lease-client | T | `271dfea` → `800c323` | fixed | existing `dsql.rs` integration tests updated; no dedicated new test |
| B.1 | bb8 | C | `8210b0e` → `f02f40f` | fixed | `test_reuse_on_drop` |
| B.2 | bb8 | C/I | `474c52d` → `cd5c510` | fixed | `test_broken_connections_dont_starve_pool` |
| C.1 | async-channel | I | `0a53108` → `736bc72` | fixed | `forget_blocked_sender` / `forget_blocked_receiver` |
| D.1 | async-lock | C/F | `0b71083` → `90b1a30` | fixed | `cancellation` |
| E.1 | tower | S/C | `22b6fc7` → `edd922d` | fixed | `cancelation_observed` |
| F.1 | flume | C/I | `ad3f450` → `5a17b3b` | fixed | **none added** (fix references issue #120) |

## A note on benchmark tests vs. upstream regression tests

The benchmark tests are intentionally written to be **sensitive** to the bug
and **cheap to run** in an evaluation loop. They are not always the same as
the upstream regression tests. Where possible we reused the upstream test (bb8,
async-channel, async-lock, lease-client deterministic cases). Where the bug
only appears under scheduling perturbation, we added `future-chaos`
instrumentation and a new oracle test (lease-client dead-lease, issue-1,
issue-6, tower).

---

# Appendices

## A. lease-client

Project: `marcbrooker/lease-client`

### A.1 dead-lease — `acquire` returned a lease that was already dead

- **Issue / commit:** no separate issue; fixed in `7d867d8`
  (`acquire returns None, not a dead lease, when starved past the lease`).
- **Bug class:** A/E — async starvation leading to early/invalid return.
- **Future-chaos policy:** `ExtraYields` on `LockClient::acquire`, plus a
  test-only suspension point after the driver records the claim.

#### Benchmark test

`crates/lock-client/tests/chaos_dead_lease.rs`

```rust
#[tokio::test(start_paused = true)]
async fn starved_acquire_never_returns_a_dead_lease() {
    let client = LockClient::new(MemStore::new(), cfg())
        .unwrap()
        .with_tokio_clock();

    let fut = client.acquire(KEY, WAIT);
    tokio::pin!(fut);

    if let Poll::Ready(out) = poll_once(fut.as_mut()).await {
        let lease = out.unwrap().expect("uncontended acquire");
        assert!(lease.is_valid(), "a freshly acquired lease must be valid");
        return;
    }

    for _ in 0..16 {
        if client.store().get(KEY).is_some() {
            break;
        }
        assert!(poll_once(fut.as_mut()).await.is_pending());
    }
    let record = client.store().get(KEY).expect("claim recorded");
    assert_eq!(record.record.owner, client.owner());

    tokio::time::advance(LEASE * 2).await;
    let out = fut.await.unwrap();
    match out {
        None => {}
        Some(lease) => assert!(
            lease.is_valid(),
            "acquire returned a lease that expired while the caller was starved"
        ),
    }
}
```

#### Upstream regression test

The existing test in `crates/lock-client/tests/cancellation.rs` was tightened:

```rust
#[tokio::test(start_paused = true)]
async fn starved_acquire_never_yields_a_valid_lease_beside_a_new_holder() {
    // ... starve the acquire at every await point while another client
    // takes the lock, then assert that the starved acquire returns Ok(None).
    assert!(matches!(out, Ok(None)), ...);
}
```

Before the fix the test allowed both `Ok(None)` and `Ok(Some(dead_lease))`;
after the fix only `Ok(None)` is valid.

---

### A.2 futurelock — `DsqlStore::fenced` could wait forever on the one connection

- **Issue / commit:** no separate issue; fixed in `27611d0`
  (`DsqlStore::fenced bounds its wait for the connection`).
- **Bug class:** F — futurelock: a dropped/unpolled `fenced` call held the
  connection mutex, blocking every later `fenced` call with no timeout.
- **Future-chaos policy:** `ExtraYields` on `DsqlStore::with_conn`.

#### Benchmark test

The benchmark removes the `#[ignore]` from the test that was added in
`7d867d8` and instruments `with_conn` so that injected yields do not let the
first poll accidentally grab the mutex.

```rust
#[tokio::test]
async fn fenced_does_not_futurelock_behind_an_unpolled_fenced() {
    // ... set up a silent server and store with one connection ...
    let stuck = tokio::time::timeout(Duration::from_secs(5), async {
        let first = store.fenced(&guard, &[]);
        let mut first = std::pin::pin!(first);
        while store.conn.try_lock().is_ok() {
            std::future::poll_fn(|cx| {
                let _ = std::future::Future::poll(first.as_mut(), cx);
                std::task::Poll::Ready(())
            }).await;
        }
        store.fenced(&guard, &[]).await
    }).await;
    assert!(stuck.is_ok(), "second fenced call never got the connection");
}
```

#### Upstream regression test

Same test, but after `27611d0` the `#[ignore]` is removed and the store is
configured with `with_fenced_wait(Duration::from_secs(1))`. The assertion is
changed to expect `Retry` from the second `fenced` call rather than a
successful mutex acquisition.

---

### A.3 issue #1 — `acquire` gave up while `wait` still remained

- **Issue:** https://github.com/marcbrooker/lease-client/issues/1
- **Fix commit:** `16aea01`
  (`acquire: keep trying while wait remains when a resolved lease is already dead`).
- **Bug class:** A/E — cancellation/early give-up after a slow write
  resolution.
- **Future-chaos policy:** `ExtraYields` on `LockClient::acquire`, plus the
  same suspension point as A.1.

#### Benchmark test

`crates/lock-client/tests/chaos_early_giveup.rs`

```rust
#[tokio::test(start_paused = true)]
async fn starved_acquire_keeps_trying_while_wait_remains() {
    // ... same starvation setup as chaos_dead_lease.rs ...
    tokio::time::advance(LEASE * 2).await;
    let out = fut.await.unwrap();
    let Some(lease) = out else {
        panic!("acquire gave up with 40 s of `wait` remaining ...");
    };
    assert!(lease.is_valid(), "the retried acquire must yield a live lease");
}
```

#### Upstream regression test

`crates/lock-client/tests/driver.rs`:

```rust
#[tokio::test(start_paused = true)]
async fn acquire_keeps_trying_after_a_slow_resolution() {
    let store = SlowResolve {
        inner: MemStore::new(),
        wrote: Default::default(),
        heal: start + Duration::from_secs(10),
    };
    let client = LockClient::with_owner(store, cfg(), 1)
        .unwrap()
        .with_tokio_clock();
    let lease = client
        .acquire("k", Duration::from_secs(30))
        .await
        .unwrap()
        .expect("wait had not run out");
    assert_eq!(lease.fence(), 2);
    assert!(start.elapsed() < Duration::from_secs(30));
}
```

---

### A.4 issue #3 — DSQL connect stalled after the TCP handshake

- **Issue:** https://github.com/marcbrooker/lease-client/issues/3
- **Fix commit:** `d0d2458`
  (`DsqlStore: bound the whole connect by 10 s`).
- **Bug class:** T — missing timeout on TLS/startup/auth.

#### Benchmark test

The benchmark test is the same as the upstream reproducer.

`crates/lock-client/tests/dsql_connect_stall.rs`

```rust
#[tokio::test]
async fn a_connect_that_stalls_after_tcp_is_given_up() {
    // A server that accepts TCP and never answers TLS.
    let Ok(listener) = tokio::net::TcpListener::bind("127.0.0.1:5432").await else {
        eprintln!("skipped: 127.0.0.1:5432 is in use");
        return;
    };
    // ... spawn an accepting server ...
    let r = tokio::time::timeout(
        Duration::from_secs(20),
        store.fenced(&guard, &[])
    ).await;
    assert_eq!(accepted.load(SeqCst), 1);
    assert!(matches!(r, Ok(FencedOutcome::Retry(_))));
}
```

#### Upstream regression test

Identical — the file `dsql_connect_stall.rs` was added by the fix commit.

---

### A.5 issue #5 — `Lease::release` could hang if the lease was lost at call time

- **Issue:** https://github.com/marcbrooker/lease-client/issues/5
- **Fix commit:** `add9cfa`
  (`Lease::release: wait for the reply or the holder task's end`).
- **Bug class:** C/A — cancellation / lost notification.
- **Future-chaos policy:** `ExtraYields` on `Lease::release`.

#### Benchmark test

`crates/lock-client/tests/release_hang.rs`

```rust
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn release_returns_when_the_lease_was_just_lost() {
    let cfg = Config { lease: Duration::from_millis(12), ... };
    let client = Arc::new(LockClient::with_owner(Stolen(MemStore::new()), cfg, 1).unwrap());
    let returned = Arc::new(AtomicU32::new(0));
    // 16 tasks × 2_000 acquire/release cycles, releasing as soon as the
    // lease is observed lost. Each release is guarded by a 2 s timeout.
    // On the broken revision some release() calls hang indefinitely.
    ...
    while let Some(app) = apps.join_next().await {
        assert_eq!(app.unwrap(), None, "a release() was still pending after 2 s");
    }
}
```

#### Upstream regression test

The same test, `release_returns_when_the_lease_was_just_lost`, was added by
`add9cfa`.

---

### A.6 issue #6 — `Unknown` takeover write restarts the wait timer

- **Issue:** https://github.com/marcbrooker/lease-client/issues/6
- **Status:** **still open**
- **Bug class:** E — unexpected early give-up caused by restarting an
  observation timer.
- **Future-chaos policy:** `DelayedFuture` on the first `Store::cas` call so
  the write outlives `rpc_timeout` and returns `Unknown`.

#### Benchmark test

`crates/lock-client/tests/chaos_unknown_wait.rs`

```rust
#[tokio::test(start_paused = true)]
async fn an_unknown_takeover_write_does_not_restart_the_wait() {
    // Someone else holds the lock; their record goes stale one lease after t=0.
    store.inner.cas_now(KEY, None, StoredRecord { ... });
    // Wait just long enough to take over once; issue #6 makes acquire give up.
    let out = client.acquire(KEY, LEASE + LEASE / 2).await.unwrap();
    let Some(lease) = out else {
        panic!("acquire gave up: the Unknown takeover write restarted the wait");
    };
    assert!(lease.is_valid());
}
```

#### Upstream regression test

**None yet** — issue #6 is open. The benchmark test is the proposed
regression test for a future fix.

---

### A.7 issue #8 — fenced transaction had no timeout, holding the one connection

- **Issue:** https://github.com/marcbrooker/lease-client/issues/8
- **Fix commit:** `800c323`
  (`DsqlStore fenced: bound the transaction on the connection`).
- **Bug class:** T — missing timeout on a long-running async operation.

#### Benchmark test

`crates/lock-client/src/dsql.rs` fault-injection test added by the benchmark:

```rust
#[tokio::test]
async fn a_fenced_call_the_server_stops_answering_gives_the_connection_back() {
    // Scripted postgres server that stops answering after running the app's
    // statement; a relay keeps the connection open. A second request on the
    // store must be able to time out and force a reconnect.
    ...
    let read = tokio::time::timeout(Duration::from_secs(2), s.read("k")).await;
    assert!(
        fenced.is_finished() && matches!(read, Ok(Ok(None))),
        "7 s after the server went silent: fenced must have returned"
    );
}
```

#### Upstream regression test

No dedicated new test was added. `800c323` updated the existing integration
tests in `crates/lock-client/tests/dsql.rs` to use
`with_fenced_timeout(Duration::from_secs(60))` so that the long-running race
test does not spuriously fail under the new default timeout.

---

## B. bb8

Project: `diesel-rs/bb8`

### B.1 connection leak on drop/re-get

- **Fix commit:** `f02f40f` (`Fix leaky connections`).
- **Bug class:** C — cancellation leak / notification mismatch.

#### Benchmark test

```rust
#[tokio::test]
async fn test_reuse_on_drop_chaos() {
    let pool = Pool::builder()
        .min_idle(0)
        .max_size(100)
        .queue_strategy(QueueStrategy::Lifo)
        .build(OkManager::<FakeConnection>::new())
        .await
        .unwrap();

    let conn_0 = pool.get().await.expect("should connect");
    drop(conn_0);

    let _conn_1 = pool.get().await.expect("should connect");
    let _conn_2 = pool.get().await.expect("should connect");

    assert_eq!(pool.state().connections, 2);
}
```

#### Upstream regression test

Same test, named `test_reuse_on_drop`.

---

### B.2 bad connection drop does not notify waiting gets

- **Fix commit:** `cd5c510`
  (`Fix #167: Notify waiters when dropping a bad connection from the pool`).
- **Bug class:** C/I — lost notification.

#### Benchmark test

```rust
#[tokio::test]
async fn test_broken_connections_dont_starve_pool_chaos() {
    #[derive(Default)]
    struct ConnectionManager { counter: RwLock<u16>, }

    #[async_trait::async_trait]
    impl bb8::ManageConnection for ConnectionManager {
        type Connection = Connection;
        type Error = Infallible;
        async fn connect(&self) -> Result<Self::Connection, Self::Error> { Ok(Connection) }
        async fn is_valid(&self, _: &mut Self::Connection) -> Result<(), Self::Error> { Ok(()) }
        fn has_broken(&self, _: &mut Self::Connection) -> bool {
            let mut counter = self.counter.write().unwrap();
            let res = *counter < 5;
            *counter += 1;
            res
        }
    }

    let pool = bb8::Pool::builder()
        .max_size(5)
        .connection_timeout(Duration::from_secs(10))
        .build(ConnectionManager::default())
        .await
        .unwrap();

    let mut futures = Vec::new();
    for _ in 0..10 {
        let pool = pool.clone();
        futures.push(tokio::spawn(async move {
            let conn = pool.get().await.unwrap();
            drop(conn);
        }));
    }
    for future in futures { future.await.unwrap(); }
}
```

#### Upstream regression test

Same test, named `test_broken_connections_dont_starve_pool`.

---

## C. async-channel

Project: `smol-rs/async-channel`

### C.1 dropping a blocked waiter loses notifications

- **Issue:** https://github.com/smol-rs/async-channel/issues/49
- **Fix commit:** `736bc72` (`Prevent deadlock if sender/receiver is forgotten`).
- **Bug class:** I — lost wake-up on dropped future.

#### Benchmark test

```rust
#[test]
fn forget_blocked_sender_loses_notification() {
    let (s1, r) = bounded(2);
    let s2 = s1.clone();

    Parallel::new()
        .add(move || {
            future::block_on(s1.send(3)).unwrap();
            future::block_on(s1.send(7)).unwrap();
            let mut s1_fut = s1.send(13);
            assert_eq!(future::block_on(future::poll_once(&mut s1_fut)), None);
            sleep(ms(500));
        })
        .add(move || {
            sleep(ms(100));
            future::block_on(s2.send(42)).unwrap();
        })
        .add(move || {
            sleep(ms(200));
            assert_eq!(future::block_on(r.recv()), Ok(3));
            assert_eq!(future::block_on(r.recv()), Ok(7));
            sleep(ms(100));
            assert_eq!(r.try_recv(), Ok(42));
        })
        .run();
}

#[test]
fn forget_blocked_receiver_loses_notification() {
    let (s, r1) = bounded(2);
    let r2 = r1.clone();

    Parallel::new()
        .add(move || {
            let mut r1_fut = r1.recv();
            assert_eq!(future::block_on(future::poll_once(&mut r1_fut)), None);
            sleep(ms(500));
        })
        .add(move || {
            sleep(ms(100));
            assert_eq!(future::block_on(r2.recv()), Ok(3));
        })
        .add(move || {
            sleep(ms(200));
            future::block_on(s.send(3)).unwrap();
            future::block_on(s.send(7)).unwrap();
            sleep(ms(100));
            assert!(s.try_send(42).is_ok());
        })
        .run();
}
```

#### Upstream regression test

`736bc72` added the same two tests, named `forget_blocked_sender` and
`forget_blocked_receiver`.

---

## D. async-lock

Project: `smol-rs/async-lock`

### D.1 dropping an `RwLock` upgrade future hangs writers

- **Fix commit:** `90b1a30` (`Fix deadlock introduced in 0b71083`).
- **Bug class:** C/F — cancellation leak / futurelock.

#### Benchmark test

```rust
#[test]
fn upgrade_drop_does_not_deadlock() {
    let done = std::sync::Arc::new(AtomicBool::new(false));
    let done2 = done.clone();

    std::thread::spawn(move || {
        future::block_on(async {
            let rw = RwLock::new(());
            let upgradable_read = rw.upgradable_read().await;
            drop(RwLockUpgradableReadGuard::upgrade(upgradable_read));
            let _write = rw.write().await;
            done2.store(true, Ordering::SeqCst);
        });
    });

    std::thread::sleep(Duration::from_millis(500));
    assert!(done.load(Ordering::SeqCst), "write lock hung after upgrade was dropped");
}
```

#### Upstream regression test

`90b1a30` added a broader `cancellation` test that covers this path:

```rust
#[test]
fn cancellation() {
    future::block_on(async {
        let rw = RwLock::new(());

        drop(rw.read());
        drop(rw.upgradable_read());
        drop(rw.write());

        let read = rw.read().await;
        drop(read);

        let upgradable_read = rw.upgradable_read().await;
        drop(upgradable_read);

        let write = rw.write().await;
        drop(write);

        let upgradable_read = rw.upgradable_read().await;
        drop(RwLockUpgradableReadGuard::upgrade(upgradable_read));

        let upgradable_read = rw.upgradable_read().await;
        let write = RwLockUpgradableReadGuard::upgrade(upgradable_read).await;
        drop(write);
    });
}
```

---

## E. tower

Project: `tower-rs/tower`

### E.1 ready-cache cancellation lost under cooperative scheduling

- **Issue:** https://github.com/tower-rs/tower/issues/415
- **Fix commit:** `edd922d` (`ready-cache: Ensure cancelation can be observed (#668)`).
- **Bug class:** S/C — scheduling-sensitive lost cancellation.

#### Benchmark (evaluator) test

The evaluator answer does not use `future-chaos`; it reproduces the bug
purely by polling enough pending services to exhaust Tokio's cooperative
budget:

```rust
#[tokio::test(flavor = "current_thread")]
async fn cancelation_observed() {
    let mut cache = ReadyCache::default();
    let mut handles = vec![];

    // Fails at 130 items when coop scheduling interferes with cancelation.
    for _ in 0..130 {
        let (svc, mut handle) = tower_test::mock::pair::<(), ()>();
        handle.allow(1);
        cache.push("ep0", svc);
        handles.push(handle);
    }

    struct Ready(ReadyCache<&'static str, tower_test::mock::Mock<(), ()>, ()>);
    impl Unpin for Ready {}
    impl std::future::Future for Ready {
        type Output = Result<(), error::Failed<&'static str>>;
        fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
            self.get_mut().0.poll_pending(cx)
        }
    }
    Ready(cache).await.unwrap();
}
```

#### Agent-discovered alternative test

A Codex agent given only the scaffolded broken revision produced a different
oracle test that still fails on `22b6fc7` and passes on `edd922d`:

```rust
#[tokio::test]
async fn replaced_pending_service_cannot_report_error() {
    let mut cache = ReadyCache::<usize, Mock, Req>::default();
    let (old, mut old_handle) = mock::pair();
    old_handle.send_error("cancelled service failed");
    cache.push(0, old);

    let (replacement, mut handle) = mock::pair();
    handle.allow(1);
    cache.push(0, replacement);

    let drive = futures_util::future::poll_fn(|cx| cache.poll_pending(cx));
    #[cfg(feature = "future-chaos")]
    let drive = {
        use future_chaos::{ChaosInstrument, ExtraYields};
        drive.chaos(ExtraYields::default())
    };

    let drain = async {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        for _ in 0..512 { tx.send(()).unwrap(); }
        drop(tx);
        while rx.recv().await.is_some() {}
    };
    let (result, ()) = tokio::join!(drive, drain);
    result.expect("a cancelled service must not report an error");
    assert!(cache.get_ready(&0).is_some());
}
```

This demonstrates that an unaware agent can find a valid test even if it
does not reproduce the exact upstream scenario.

#### Upstream regression test

`edd922d` added the `cancelation_observed` test shown above.

---

## F. flume

Project: `zesterer/flume`

### F.1 async disconnect race

- **Issue:** https://github.com/zesterer/flume/issues/120
- **Fix commit:** `5a17b3b` (`Fix a race condition in the async code`).
- **Bug class:** C/I — lost notification when a sender is dropped between
  `recv_sync` and `is_disconnected`.
- **Status in harness:** scaffold only; no validated benchmark answer yet.

#### Benchmark test

No answer patch has been written for this case yet. The runner only supports
`--scaffold` so that an agent can explore the bug.

#### Upstream regression test

`5a17b3b` did **not** add a regression test. Existing tests in
`tests/async.rs` (`async_recv_disconnect`, `async_send_disconnect`) cover
related paths but not the specific race from issue #120.

---

# Lessons learned

1. **Deterministic cancellation-leak bugs are common.** bb8, async-channel,
   async-lock, and several lease-client cases reproduce without any
   scheduling perturbation.
2. **Scheduling-sensitive bugs need help.** Dead-lease, early-giveup, and
   tower ready-cache only fail when the runtime is perturbed (`ExtraYields`).
3. **Chaos can mask as well as expose.** lease-client issue #5 fails
   without chaos and can be hidden by extra yields; scoring must allow a
   "detected but chaos masks" category.
4. **Agent tests can differ from reference tests.** The Codex tower run
   shows that a different but valid oracle test is acceptable as long as it
   separates broken from fixed.
