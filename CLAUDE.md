# CLAUDE.md

This file provides guidance to coding agents (claude, codex, opencode, etc.) when working with code in this repository.

## What this repository is

The harness that measures OVS's revalidation time after Openflow rule updates, the iterative-revalidation baseline in Sable's evaluation. It runs on two machines: the **switch** runs OVS (the `ovs/` submodule, an OVS 2.17 fork that logs `OVS Revalidation: ... duration=...ms` per revalidation round), the Makefile, the scripts and Ansible; the **traffic generator** runs Gigaflow's tgen, driven over Ansible. See [README.md](README.md) for the full procedure.

Inputs: Sable's update rulesets (`../sable/rulesets/updates`, set by `RULESETS_DIR`) and the traffic traces from Gigaflow's artifact on figshare (https://doi.org/10.6084/m9.figshare.28319711, `slowpath-pipelines.zip`). Outputs: `results/ovs-vswitchd-<config>-<pattern>.log` and `results/ovs-pmd-<config>-<pattern>.log`, which ggplots reads from its `data/ovs/`.

## Skills

| Skill | Use it for |
|---|---|
| `orchestrator-setup` | which machine runs what, setup order, `inventory.ini`, NIC variables, sudo |
| `ovs-build` | building DPDK v21.11 and the OVS fork, what the fork changes |
| `tgen-and-traces` | the figshare traces, installing and running tgen, its parameters |
| `revalidation-rounds` | running experiments, the update rounds and their timing, what ggplots reads from the logs |
| `no-ai-slop` | editing prose (README, docs, skills) to remove AI-writing patterns; from [petergyang/no-ai-slop](https://github.com/petergyang/no-ai-slop), MIT |
| `technical-writing` | writing and revising READMEs, docs and skills: concise, direct technical prose; use together with `no-ai-slop` |

## Layout

```
ovs-orchestrator/
├── ovs/                            # Submodule: OVS 2.17 fork (Sable-Incremental-Cache-Eviction/ovs)
├── deps/                           # DPDK clone (gitignored except .gitkeep)
├── roles/tgen/, roles/traces/      # Ansible roles for the traffic generator
├── scripts/                        # install-dependencies, run-rounds, run-all, summarize-results
├── vars/main.yml                   # tgen NICs and parameters, trace URL and checksum
├── results/                        # experiment logs (gitignored except .gitkeep)
├── tgen.yml, traces.yml            # playbooks (hosts: TGEN)
└── Makefile, inventory.ini, ansible.cfg
```

## Working rules

- Every `make` target runs on the switch; Ansible reaches the traffic generator as host `TGEN`.
- `inventory.ini` holds placeholders only. Never commit real addresses, user names or passwords.
- The log formats are an interface: ggplots averages the `OVS Revalidation` lines among the last 12 lines of `ovs-vswitchd-*.log` and reads the megaflow hit rate from line 19 of `ovs-pmd-*.log`. Keep `run-rounds.sh` producing exactly that (see `revalidation-rounds`).
- New shell scripts start with the Apache-2.0 copyright header used in `scripts/`.
