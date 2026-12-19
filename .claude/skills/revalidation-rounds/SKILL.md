---
name: revalidation-rounds
description: Run the OVS revalidation experiments (base ruleset, traffic, add/delete rounds), collect the logs, and read the revalidation times the way ggplots does. Use when asked to measure OVS revalidation, run run-rounds or run-all, change the update rounds or their timing, debug a run that hangs or logs nothing, or prepare logs for ggplots' data/ovs.
---

# Running the revalidation experiments

## Inputs

- Sable's update rulesets, one directory per pipeline and update pattern: `$RULESETS_DIR/<pipeline-path>/<pattern>/{base,add,delete}_ruleset.ovs`. The default `RULESETS_DIR` is `../sable/rulesets/updates`. Generate them in the Sable checkout with `make generate-pipebench-updates-for-sable config=<config>` (Sable's `sable-generate-datasets` skill). They are deterministic, so any machine produces the same files.
- `base_ruleset.ovs` is the whole ruleset (`clean_ruleset.ovs`) without the update rules; `add_ruleset.ovs` holds the update rules, so base plus add is the whole ruleset (cord-ofdpa pruning: 8,737 + 970 = 9,707). `delete_ruleset.ovs` holds the same rules as match fields only, the form `ovs-ofctl --strict del-flows` takes. An addition round must therefore come before a deletion round; a deletion round on the base ruleset removes nothing.
- Pipeline names map to paths as follows (Makefile `PIPELINE_PATH_*`, and the `case` in `run-rounds.sh`):

| `config` | path |
|---|---|
| `antrea-ovs` | `antrea/ovs` |
| `cord-ofdpa` | `cord/ofdpa` |
| `ovn-logical-switch` | `ovn/logical-switch` |
| `openflow-ttp-l2l3-acl` | `openflow-ttp/l2l3-acl` |
| `pisces-l2l3-acl` | `pisces/l2l3-acl` |

- The traffic: the pipeline's `low-locality/.../ruleset.traffic` from Gigaflow's traces, on the traffic generator (`tgen-and-traces`).

## One experiment: scripts/run-rounds.sh

`make run-rounds config=<config> update_pattern=<pattern>` runs `scripts/run-rounds.sh`:

1. `make resetup-ovs-with-dpdk`: stop OVS, delete its log, clear the database, start it with `dpdk-init=true`, `max-idle=600000`, `max-revalidator=2000`, one PMD core (`pmd-cpu-mask=0x01`), one handler and one revalidator thread, PMD performance metrics, and bridge `test-br-0` (netdev datapath, `fail-mode=secure`) with DPDK ports `p1` and `p2`.
2. `make install-base-ruleset`: `ovs-ofctl add-flows test-br-0 base_ruleset.ovs`.
3. `make run-tgen` in the background, in its own process group (`setsid`). Its Ansible output goes to `results/ansible-tgen-<config>-<pattern>.log`.
4. Sleep `FILL_SLEEP` (120 s) while the traffic fills the cache, then log the datapath flow count (`ovs-appctl upcall/show`).
5. For each word in `ROUNDS` (default `add delete add delete`):
   - `add`: `make install-addition-ruleset` (`ovs-ofctl add-flows ... add_ruleset.ovs`)
   - `delete`: `make install-deletion-ruleset` (`ovs-ofctl --strict del-flows ... - < delete_ruleset.ovs`)
   - sleep `ROUND_SLEEP` (20 s), the last round included. One rule update usually logs two `OVS Revalidation` lines a few hundred milliseconds apart.
   - append the round's revalidation lines to `results/rounds-<config>-<pattern>.txt`, or warn if there are none
6. Copy the vswitchd log to `results/ovs-vswitchd-<config>-<pattern>.log`. This happens before tgen stops, so that nothing pushes the revalidation lines out of the last 12 lines.
7. Wait for tgen, fetch its log to `results/tgen-<config>-<pattern>.log`, and save `ovs-appctl dpif-netdev/pmd-perf-show` to `results/ovs-pmd-<config>-<pattern>.log`.

tgen sends for `tgen.params.time_limit` (300 s). The cache fills within about a minute of the traffic starting, and with the default sleeps the four rounds end about 120 + 4 × 20 = 200 s after `run-tgen` starts, so the traffic keeps running through all of them and the cache refills between rounds. `FILL_SLEEP` counts from the start of `run-tgen`, which first spends some seconds on hugepages and port binding. If you raise the sleeps, keep `time_limit` above `FILL_SLEEP` + 4 × `ROUND_SLEEP` plus that start-up time; the script warns when tgen finishes before a round. After the rounds the script waits for tgen to finish, so an experiment takes about 6 minutes and `make run-all` about 2 hours. On exit or error, a trap stops tgen.

`make run-all` loops `run-rounds.sh` over `CONFIGS` (default `cord-ofdpa pisces-l2l3-acl ovn-logical-switch antrea-ovs`) and `PATTERNS` (default `security pruning recovery elasticity telemetry`), then stops OVS and prints the summary.

## What ggplots reads

ggplots' `results-e2e.ipynb` reads two files per pipeline from `data/ovs/`:

- `ovs-vswitchd-<config>-<pattern>.log`: the iterative-revalidation time is the **average** `duration` of the `INFO|OVS Revalidation: flows` lines among the **last 12 lines** of the log (`get_ovs_revalidation_time`). Four rounds of two lines each are eight lines. Anything OVS logs after the last round pushes lines out of that window, which is why the log is saved right after the last round.
- `ovs-pmd-<config>-<pattern>.log`: the megaflow hit rate is the sixth field of **line 19** (`lines[18]`), and the upcall histogram comes from lines 27–56. The file must therefore start with one command line, padded so that `  - Megaflow hits:` lands on line 19. `run-rounds.sh` pads it and warns if line 19 is wrong.

For the end-to-end figures, ggplots uses the `pruning` logs of each pipeline as the iterative-revalidation baseline for all five update patterns.

`make summarize-results` (`scripts/summarize-results.sh`) prints, for every log in `results/`, the number of revalidation lines in the last 12, the flow count, the average duration as ggplots computes it, and the megaflow hit rate from line 19.

To use new logs in the figures, copy `results/ovs-vswitchd-*.log` and `results/ovs-pmd-*.log` into ggplots' `data/ovs/`, then run its `results-e2e` notebook.

## Reading a vswitchd log by hand

```sh
grep -E 'flow_mods|OVS Revalidation' results/ovs-vswitchd-cord-ofdpa-pruning.log
```

`connmgr|INFO|... N flow_mods in the last 0 s (N adds)` marks each ruleset install, and the revalidation lines that follow belong to it. The first `flow_mods` line is the base ruleset. With the defaults, it is followed by four rounds whose sizes equal the line counts of `add_ruleset.ovs` and `delete_ruleset.ovs`. `flows` in the revalidation lines should be close to the number of unique flows in the trace (about 96K for the 100K-flow traces). A much smaller number means that the cache was not full.

## Failure modes

| Symptom | Cause and fix |
|---|---|
| `base_ruleset.ovs not found` | update rulesets not generated, or wrong `RULESETS_DIR` |
| `datapath flows: 0` or a small count | no traffic reaches the switch: cabling, `tgen.ports`, `DVS_*` variables, or tgen failed (see `results/ansible-tgen-*.log`) |
| `no revalidation logged within 20s of round N` | the round changed nothing (e.g. `delete` before any `add`), the cache was empty, or OVS stopped: `make show-revalidation-log`, `make count-flows` |
| `line 19 ... is not the Megaflow hits line` | the `pmd-perf-show` output format changed; fix the padding in `run-rounds.sh` before giving the log to ggplots |
| summary shows fewer than 8 lines | OVS logged something after the last round; check the end of the vswitchd log |
