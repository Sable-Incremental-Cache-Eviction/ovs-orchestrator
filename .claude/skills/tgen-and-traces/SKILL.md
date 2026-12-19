---
name: tgen-and-traces
description: Download Gigaflow's traffic traces (figshare) to the traffic generator, and install, run and stop tgen over Ansible. Use when installing the traffic generator, when tgen fails to build or start, when changing the rate, duration or locality of the traffic, or when asked where the traffic traces come from.
---

# Traffic traces and tgen

## Where the traces come from

The traffic traces and CAIDA profiles come from Gigaflow's artifact (ASPLOS '25) on figshare, https://doi.org/10.6084/m9.figshare.28319711, file `slowpath-pipelines.zip`:

- URL: https://ndownloader.figshare.com/files/52051892
- size: 206 MB zipped, 1.1 GB unpacked
- MD5: `bc0d831af8cebc84700a4a0e3af0214b`

```
slowpath-pipelines/
├── ovs-pipelines/
│   ├── high-locality/<pipeline>/of2/10k/{ruleset.ovs, ruleset.traffic, rule_logs.txt}
│   └── low-locality/<pipeline>/of2/10k/{ruleset.ovs, ruleset.traffic, rule_logs.txt}
└── mini_profiles/
    ├── mini-caida-locality.txt     # flow locality, read by tgen (--file3)
    ├── mini-caida-timing.txt       # inter-packet timing, read by tgen (--file2)
    └── mini-caida-sizes.txt, sizes-samples.txt
```

`<pipeline>` is `antrea/ovs`, `cord/ofdpa`, `ovn/logical-switch`, `openflow-ttp/l2l3-acl` or `pisces/l2l3-acl`. The low-locality files are identical to `gigaflow/low-locality/` in Sable's rulesets repository, which adds `clean_ruleset.ovs`.

`make install-traces` (`roles/traces`) downloads the zip on the traffic generator with `get_url` (the MD5 is checked) and unpacks it, without the `__MACOSX` entries, to `traces.path` = `/tmp/ovs-orchestrator/pipelines-and-traffic`. `make uninstall-traces` deletes it.

## tgen

[gigaflow-vswitch/tgen](https://github.com/gigaflow-vswitch/tgen), tag `asplos-25`. `make install-tgen` (`roles/tgen/tasks/install.yml`) runs on the traffic generator:

1. apt: `build-essential git pkg-config meson ninja-build python3-pyelftools libnuma-dev libpcap-dev`
2. `git clone` into `/tmp/ovs-orchestrator/tgen`
3. `./build.sh`: fetches the `libcommon` submodule, clones DPDK v21.11 into `tgen/dpdk` and installs it under `tgen/dpdk/build/install`. Skipped when that directory exists, because `build.sh` asks interactively whether to delete an existing build directory.
4. `make -j4`, which builds `bin/client.exe`
5. writes `run.sh` (sets `LD_LIBRARY_PATH` to tgen's DPDK) and `/tmp/ovs-orchestrator/tgen-run.sh` from the templates

## Running tgen

`make run-tgen config=<config>` runs three tags in order. `config` selects the traffic file through `pipelines_dynamic`, which the Makefile passes as extra vars.

| Tag | What it does on the traffic generator |
|---|---|
| `resetup-tgen-scripts` | renders `run.sh` and `tgen-run.sh` for the selected pipeline |
| `start-tgen` | 1 GB hugepages (2 GB total), ports down, `uio_pci_generic`, bind both ports, `chmod -R o-w /tmp/ovs-orchestrator`, then run `tgen-run.sh`, which blocks until tgen exits |
| `stop-tgen` | bind the ports back to `i40e`, bring them up, free the hugepages |

`tgen-run.sh` starts `client.exe` with `--rate-limit`, `--time-limit`, the traffic file (`--file1`) and the two CAIDA profiles (`--file2`, `--file3`). Its output goes to `collector.tgen.path` (`/tmp/ovs-orchestrator/tgen-<pipeline>.log`). `make fetch-tgen-log` copies that file to `results/` on the switch.

`start-tgen` removes world write access from `/tmp/ovs-orchestrator` only. Do not widen it to `/tmp`: that changes the permissions of every file other users and services keep there.

## Parameters (`vars/main.yml`, `tgen.params`)

| Key | Default | Meaning |
|---|---|---|
| `rate_limit` | 100 | `--rate-limit` passed to tgen |
| `time_limit` | 300 | seconds of traffic; the cache fill (`FILL_SLEEP`, 120 s) and the four rounds (20 s each) must fit within it |
| `dpdk.tx`, `dpdk.rx` | 0, 1 | which port sends and which receives |
| `dpdk.txq`, `dpdk.rxq` | 4, 4 | queues per port |
| `hugepages` | 1G pages, 2G total | reserved by `start-tgen`, freed by `stop-tgen` |
| `locality_dynamic.current.locality` | `low-locality` | which half of `ovs-pipelines/` to send |

## Failure modes

| Symptom | Fix |
|---|---|
| `get_url` checksum mismatch | the download was cut off; run `make install-traces` again |
| `build.sh` hangs | an old `tgen/dpdk/build` exists and `build.sh` is waiting at its prompt: `make uninstall-tgen install-tgen` |
| `start-tgen` fails at `dpdk-devbind.py` | wrong `tgen.ports` PCIe IDs, or the ports are in use |
| `start-tgen` never returns | tgen is waiting; `make stop-tgen` from another shell, then check the tgen log |
| the switch sees no traffic | cabling, or `tgen.params.dpdk.tx` points at the wrong port |
