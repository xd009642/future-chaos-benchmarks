# future-chaos-benchmarks

Benchmark harness for the `future-chaos-testing` agent skill. This repo
contains regression tests, answer patches, and runner scripts for known async
Rust bugs. It is intentionally separate from the `future-chaos` crate and the
skill so that the answer corpus does not leak into the skill itself.

## Checked-out dependencies

The runners expect the target repositories to be cloned as sibling directories
of this repo, with the `future-chaos` crate also next to them:

```
../future-chaos/            # the future-chaos crate
../future-chaos-benchmarks/ # this repo
../lease-client/            # Marc Brooker's distributed lock client
../async-bug-zoo/           # cloned async ecosystem crates
    bb8/
    async-channel/
    async-lock/
    tower/
    flume/
```

## Available benchmark suites

| Benchmark | Project | Command |
|---|---|---|
| lease-client | distributed-lock-client | `./benchmarks/lease-client/run.sh --validate --runs 10 all` |
| bb8 | bb8 connection pool | `./benchmarks/bb8/run.sh --validate --runs 10` |
| bb8-notify | bb8 connection pool | `./benchmarks/bb8/run-notify.sh --validate --runs 10` |
| async-channel | async-channel | `./benchmarks/async-channel/run.sh --validate --runs 10` |
| async-lock | async-lock | `./benchmarks/async-lock/run.sh --validate --runs 10` |
| tower | tower | `./benchmarks/tower/run.sh --validate --runs 10` |
| flume | flume | `./benchmarks/flume/run.sh --scaffold` |

## Evaluating an agent's test

An agent should produce a directory containing:

- `broken.patch` - changes for the broken revision,
- `fixed.patch` (optional) - changes for the fixed revision,
- `test.txt` - labeled test commands, e.g.:
  ```
  broken: cargo test -q --features future-chaos --test my_test
  fixed: cargo test -q --features future-chaos --test my_test
  ```

Run the evaluation with:

```sh
./benchmarks/bb8/run.sh --agent-test /tmp/agent-bb8 --runs 10
```

## Scaffolding for manual exploration

To create worktrees with the `future-chaos` dependency already wired:

```sh
./benchmarks/tower/run.sh --scaffold
```

This creates `../async-bug-zoo/tower-benchmark/broken` and `fixed` for manual
instrumentation.

## License

Same as future-chaos (Apache-2.0 / MIT).
