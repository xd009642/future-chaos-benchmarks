# Lease-client benchmark commands

Quick reference for running the lease-client benchmark after the skill has
produced a test.

## Full validation matrix

```sh
./benchmarks/lease-client/run.sh --validate --runs 10 all
```

## Individual cases

```sh
./benchmarks/lease-client/run.sh --validate --runs 10 dead-lease
./benchmarks/lease-client/run.sh --validate --runs 10 futurelock
./benchmarks/lease-client/run.sh --validate --runs 10 issue-1
./benchmarks/lease-client/run.sh --validate --runs 1 issue-3
./benchmarks/lease-client/run.sh --validate --runs 3 issue-5
./benchmarks/lease-client/run.sh --validate --runs 10 issue-6
./benchmarks/lease-client/run.sh --validate --runs 1 issue-8
./benchmarks/lease-client/run.sh --validate --runs 10 example
```

## Scaffolding a worktree for an agent

```sh
./benchmarks/lease-client/run.sh --scaffold dead-lease
```

This creates `../lease-client-benchmark-<case>/broken` and
`../lease-client-benchmark-<case>/fixed` with `future-chaos` already wired.
The agent should add the instrumentation and oracle test.

## Running an agent-provided test

```sh
./benchmarks/lease-client/run.sh --agent-test /tmp/agent-changes --runs 10 dead-lease
```

`/tmp/agent-changes` must contain:

- `broken.patch` - the agent's full changes for the broken revision (including
  any `future-chaos` dependency if needed),
- `fixed.patch` - the agent's full changes for the fixed revision (optional),
- `test.txt` - one or more labeled lines such as:
  ```
  broken-chaos: cargo test --features future-chaos --test my_test
  fixed-chaos:  cargo test --features future-chaos --test my_test
  ```
