# Async-chaos benchmarks

This directory contains reproducible benchmark cases for the
`future-chaos-testing` skill. Each case is a known async bug with a broken and
a fixed revision, plus a runner that can operate in three modes:

- `--scaffold` sets up the broken and fixed worktrees and wires `future-chaos`
  as a dependency. The agent then adds the instrumentation and the oracle test.
- `--validate` applies the evaluator answer patches and runs the known tests.
- `--agent-test DIR` scaffolds the broken and fixed worktrees and then
  applies the agent's patches (`broken.patch`, optional `fixed.patch`) and
  runs the commands in the agent's `test.txt`.

The `_answer-corpus/` directory holds evaluator-only details (broken/fixed
revisions, policies, and the answer patches under `answer/`). Agents using the
skill should not read it.

## Available benchmarks

| Benchmark | Project | Bug class | Runner |
|---|---|---|---|
| `lease-client` | distributed-lock-client | dead lease, futurelock, early give-up, release hang, unknown wait, missing timeouts, `select!` cancellation | `./benchmarks/lease-client/run.sh --validate --runs 10 all` |
| `bb8` | bb8 connection pool | cancellation leak on drop/re-get | `./benchmarks/bb8/run.sh --validate --runs 10` |
| `bb8-notify` | bb8 connection pool | bad connection drop does not notify waiters | `./benchmarks/bb8/run-notify.sh --validate --runs 10` |
| `async-channel` | async-channel | dropped blocked waiter loses notification | `./benchmarks/async-channel/run.sh --validate --runs 10` |
| `async-lock` | async-lock | dropping RwLock upgrade future hangs writers | `./benchmarks/async-lock/run.sh --validate --runs 10` |
| `tower` | tower | ready-cache cancellation lost under cooperative scheduling | `./benchmarks/tower/run.sh --validate --runs 10` |
| `tokio-stream` | tokio | `ChunksTimeout` timer not cancelled on `into_remainder` | `./benchmarks/tokio-stream/run.sh --validate --runs 10` |
| `tokio-util-cancel-token` | tokio-util | `CancellationToken` reentrant waker deadlock | `./benchmarks/tokio-util-cancel-token/run.sh --validate --runs 10` |
| `tokio-util-run-until-cancelled` | tokio-util | `run_until_cancelled` polls after cancellation | `./benchmarks/tokio-util-run-until-cancelled/run.sh --validate --runs 10` |
| `tokio-oneshot-waker` | tokio | oneshot `Sender::closed` waker leak | `./benchmarks/tokio-oneshot-waker/run.sh --validate --runs 10` |
| `reqwest-read-timeout` | reqwest | `read_timeout` counts pause between reads | `./benchmarks/reqwest-read-timeout/run.sh --validate --runs 10` |
| `reqwest-pool-idle` | reqwest | pool idle cleanup task never enabled | `./benchmarks/reqwest-pool-idle/run.sh --validate --runs 10` |
| `hyper-h2-cancel` | hyper | H/2 pipe task not cancelled on response future drop | `./benchmarks/hyper-h2-cancel/run.sh --validate --runs 10` |
| `actix-http-h2-timeout` | actix-web | H/2 first-request-head timeout missing | `./benchmarks/actix-http-h2-timeout/run.sh --validate --runs 10` |
| `actix-server-shutdown` | actix-net | graceful shutdown not woken when last connection closes | `./benchmarks/actix-server-shutdown/run.sh --validate --runs 10` |
| `flume` | flume | async disconnect race (scaffold only) | `./benchmarks/flume/run.sh --scaffold` |

## Results

See `RESULTS.md` for the latest measured output of each runner and
`CORPUS.md` for a human-readable summary of every bug, the benchmark test,
and the upstream regression test (if any).

## Adding a new benchmark

1. Create a subdirectory under `benchmarks/`.
2. Add a `run.sh` that sources `../common.sh`, sets the case variables, and
   supports `--scaffold`, `--validate`, and `--agent-test`.
3. Keep the answer patches in `benchmarks/<suite>/answer/` and the known
   broken/fixed revisions in `benchmarks/_answer-corpus/`.
4. Run the benchmark and record results in `benchmarks/RESULTS.md`.
