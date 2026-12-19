# ovs-orchestrator

This repository measures how long Open vSwitch (OVS) takes to revalidate its megaflow cache after Openflow rule updates. These times are the iterative-revalidation baseline in the evaluation of [Sable](https://github.com/Sable-Incremental-Cache-Eviction/sable). Each experiment installs a pipeline's ruleset in OVS, fills the megaflow cache with traffic from a traffic generator, applies rounds of rule additions and deletions, and saves the OVS logs that [ggplots](https://github.com/Sable-Incremental-Cache-Eviction/ggplots) reads.

The repository contains:

- a Makefile that builds DPDK and OVS, configures the switch and installs rulesets;
- Ansible playbooks that install and run the traffic generator on a second machine;
- scripts that run the experiments and collect their logs.

OVS is our fork of OVS 2.17, [Sable-Incremental-Cache-Eviction/ovs](https://github.com/Sable-Incremental-Cache-Eviction/ovs), included as the `ovs/` submodule; its README lists the changes. It adds one log line per revalidation round:

```
OVS Revalidation: flows=96262, megaflows_revalidated=96262, duration=303ms, flow_limit=200000
```

`duration` covers a complete round: dumping the datapath flows, revalidating them against the updated rules, and deleting the stale ones. `flows` is the number of datapath flows, and `megaflows_revalidated` is the number of entries that were revalidated. The fork also disables OVS's automatic resizing of the flow limit, and skips the exact-match cache, so every packet is looked up in the megaflow cache.

## How an experiment works

Sable's dataset generator splits each pipeline's ruleset into a base ruleset and a set of update rules; the update pattern (`security`, `pruning`, `recovery`, `elasticity` or `telemetry`) decides which rules are updates. The base ruleset is the whole ruleset without the update rules. For `cord-ofdpa` with the `pruning` pattern, 8,737 base rules and 970 update rules make up all 9,707 rules.

An experiment runs these steps:

1. Install the base ruleset.
2. Send traffic until the megaflow cache is full.
3. Add the update rules, which completes the whole ruleset.
4. Delete the same rules, which returns to the base ruleset.
5. Add them again.
6. Delete them again.

The sequence follows from what is being measured:

- **Every round is the same update.** An addition and the deletion that follows change the same rules, so they make the same cache entries stale. The four rounds are four measurements of one update.
- **The result is their average.** Each round logs one or more `OVS Revalidation` lines, usually two. The revalidation time of an experiment is the average `duration` of the lines from the four rounds; ggplots computes it from the last 12 lines of the log.
- **The rounds start with an addition.** A deletion removes the update rules, which are not installed until the first addition.
- **OVS revalidates the whole cache.** In every round, `megaflows_revalidated` is close to `flows`: OVS re-checks every cache entry, however few of them the update affects. Sable computes only the affected entries. Its experiments use the same base and update rules, so OVS and Sable process the same updates.

## Inputs

### Traffic traces from Gigaflow's artifact

The traffic traces come from the artifact of Gigaflow (ASPLOS '25), archived on figshare:

- Gigaflow's artifact on figshare: https://doi.org/10.6084/m9.figshare.28319711
- The file with the traces: [`slowpath-pipelines.zip`](https://ndownloader.figshare.com/files/52051892) (206 MB, MD5 `bc0d831af8cebc84700a4a0e3af0214b`)
- Gigaflow's artifact repository: https://github.com/gigaflow-vswitch/Gigaflow-Artifact-ASPLOS2025

`slowpath-pipelines.zip` contains two directories:

| Directory | Contents | Used by |
|---|---|---|
| `ovs-pipelines/` | rulesets and traffic traces for five OVS pipelines, at high and low locality: `<locality>/<pipeline>/of2/10k/ruleset.ovs` and `ruleset.traffic` | tgen sends `low-locality/<pipeline>/of2/10k/ruleset.traffic` |
| `mini_profiles/` | CAIDA profiles: `mini-caida-locality.txt` and `mini-caida-timing.txt` | tgen uses them for the locality and timing of the flows it sends |

`make install-traces` downloads the archive to the traffic generator, checks its MD5 and unpacks it. The low-locality traces are the same files as `gigaflow/` in Sable's [rulesets](https://github.com/Sable-Incremental-Cache-Eviction/rulesets) repository.

### Traffic generator

The traffic generator is Gigaflow's DPDK-based [tgen](https://github.com/gigaflow-vswitch/tgen), at tag `asplos-25`. `make install-tgen` clones and builds it on the traffic generator, together with its own copy of DPDK v21.11.

### Update rulesets from Sable

The rules that OVS installs come from Sable. For each pipeline and update pattern, Sable's dataset generator splits the pipeline's ruleset into three files:

| File | Contents |
|---|---|
| `base_ruleset.ovs` | the whole ruleset without the update rules, installed before the traffic starts |
| `add_ruleset.ovs` | the update rules, which an addition round installs |
| `delete_ruleset.ovs` | the same update rules as match fields only, which a deletion round removes with `ovs-ofctl --strict del-flows` |

They are written to `sable/rulesets/updates/<pipeline>/<update_pattern>/`. The Makefile reads them from `../sable/rulesets/updates`; set `RULESETS_DIR` to read them from elsewhere.

## Tested environment

We ran the experiments on the following two machines.

| Component | Switch | Traffic generator |
|---|---|---|
| CPU | Intel Xeon Gold 6530, 32 CPU cores (2 sockets × 16 cores) | Intel Xeon Gold 6530, 32 CPU cores (2 sockets × 16 cores) |
| Memory | 128 GB | 128 GB |
| NIC | Intel Ethernet Controller XL710 for 40GbE QSFP+, two ports (`i40e`) | Intel Ethernet Controller XL710 for 40GbE QSFP+, two ports (`i40e`) |
| OS | Ubuntu 22.04.5 LTS, Linux 5.15 | Ubuntu 22.04.5 LTS, Linux 5.15 |
| Software | OVS 2.17.90 (the `ovs/` submodule), DPDK 21.11, GCC 11.4.0 | tgen (`asplos-25`), DPDK 21.11, GCC 11.4.0 |

## Requirements

- Two x86-64 machines running Ubuntu 22.04:
  - the **switch**, which runs OVS, the Makefile, the scripts and Ansible;
  - the **traffic generator**, which runs tgen.
- Two DPDK-capable NIC ports on each machine, cabled back to back: traffic generator port 0 to switch port `p1`, and switch port `p2` to traffic generator port 1. The configuration in this repository uses Intel XL710 ports with the `i40e` driver.
- Root access on both machines, and SSH access from the switch to the traffic generator.
- Internet access on both machines, to download packages, DPDK, tgen and the traces.
- At least 5 GB of free disk space on each machine.

## 1. Clone the repositories on the switch

Clone this repository and Sable into the same directory:

```sh
git clone --recurse-submodules https://github.com/Sable-Incremental-Cache-Eviction/ovs-orchestrator.git
git clone --recurse-submodules https://github.com/Sable-Incremental-Cache-Eviction/sable.git
cd ovs-orchestrator
```

For an existing clone, run `make get-ovs` to check out the `ovs/` submodule.

## 2. Install the dependencies on the switch

```sh
make install-dependencies
```

This installs the packages for building DPDK and OVS, and Ansible, which drives the traffic generator.

## 3. Build DPDK and OVS on the switch

```sh
make get-dpdk                     # clone DPDK v21.11 into deps/dpdk
make build-and-install-dpdk       # install DPDK into /usr/local
make show-dpdk-version            # 21.11.x

make build-and-install-ovs-dpdk   # build ovs/ with DPDK and install it into /usr/local
make show-ovs-version             # ovs-vswitchd (Open vSwitch) 2.17.90
```

## 4. Generate the update rulesets with Sable

Follow steps 2 and 3 of the [Sable README](https://github.com/Sable-Incremental-Cache-Eviction/sable#readme) to create Sable's conda environment and generate the update rulesets. Only the update rulesets are needed, so for each pipeline run:

```sh
cd ../sable
conda activate sable
make generate-pipebench-updates-for-sable config=cord-ofdpa
cd ../ovs-orchestrator
```

`ls ../sable/rulesets/updates/cord/ofdpa/pruning/` lists the three files.

## 5. Configure the machines

Set the traffic generator's address and credentials in `inventory.ini`:

```ini
[NODES]
TGEN ansible_host=<tgen-ip> ansible_user=<tgen-username> ansible_password=<tgen-password> ansible_sudo_pass=<tgen-root-password>
```

To log in with an SSH key instead, remove `ansible_password` and `ansible_sudo_pass`.

Set the traffic generator's NIC ports in `vars/main.yml`, under `tgen.ports`. Find the interface names and PCIe addresses with `lshw -c network -businfo` on the traffic generator:

```yaml
tgen:
  ports:
    - interface_name: enp6s16f0
      pcie_id: "0000:06:10.0"
      driver:
        kernel: i40e
        dpdk: uio_pci_generic
    - interface_name: enp6s16f1
      ...
```

Set the switch's NIC ports in the variables at the top of the Makefile, or pass them on every `make` command line. `make show-pci-devices` lists them:

| Variable | Default | Meaning |
|---|---|---|
| `DVS_PORT1_IF`, `DVS_PORT1_PCI` | `enp6s16f0`, `0000:06:10.0` | port `p1`, which receives the traffic |
| `DVS_PORT2_IF`, `DVS_PORT2_PCI` | `enp6s16f1`, `0000:06:10.1` | port `p2`, which sends it back |
| `DVS_KERNEL_DRIVER` | `i40e` | the ports' kernel driver |
| `DPDK_DRIVER` | `uio_pci_generic` | the driver the ports are bound to for DPDK |

Check that Ansible reaches the traffic generator:

```sh
make ping
```

## 6. Set up the traffic generator

```sh
make install-traces   # download slowpath-pipelines.zip from Gigaflow's artifact and unpack it
make install-tgen     # clone and build tgen with its own DPDK v21.11
```

Both run on the traffic generator, under `/tmp/ovs-orchestrator/`.

## 7. Bind the switch's ports to DPDK

```sh
make setup-switch-dpdk
make show-dpdk-device-status   # both ports under "Network devices using DPDK-compatible driver"
```

This reserves 2 GB of 1 GB hugepages, loads `uio_pci_generic` and binds both ports. Run it again after every reboot. `make teardown-switch-dpdk` gives the ports back to the kernel.

## 8. Run the experiments

Run one experiment:

```sh
make run-rounds config=cord-ofdpa update_pattern=pruning
```

An experiment takes about 6 minutes and runs the steps in [How an experiment works](#how-an-experiment-works):

1. Restart OVS with a clean database and log: one PMD core, one handler thread and one revalidator thread, cache entries kept for up to 10 minutes.
2. Install `base_ruleset.ovs`: the whole ruleset without the update rules.
3. Start tgen in the background. tgen sends the pipeline's low-locality traffic for 5 minutes.
4. Sleep 2 minutes while the traffic fills the megaflow cache.
5. While the traffic keeps running, apply the four update rounds (add, delete, add, delete) and sleep 20 seconds after each one.
6. Save the OVS log, wait for tgen to finish, and save the PMD statistics and tgen's output.

Run every pipeline and update pattern of Sable's end-to-end evaluation, 20 experiments (about 2 hours):

```sh
make run-all
```

Choose the experiments with `CONFIGS` and `PATTERNS`:

```sh
make run-all CONFIGS="ovn-logical-switch" PATTERNS="pruning"
```

The scripts read these environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `ROUNDS` | `add delete add delete` | the update rounds, in order |
| `FILL_SLEEP` | `120` | seconds between starting the traffic and the first round |
| `ROUND_SLEEP` | `20` | seconds to sleep after each round, the last included |

The traffic runs for `tgen.params.time_limit` seconds (300 by default, in `vars/main.yml`). With the default sleeps the rounds finish about 200 seconds after the traffic starts, so the traffic runs through all of them. If you raise `FILL_SLEEP` or `ROUND_SLEEP`, keep `time_limit` above `FILL_SLEEP` + 4 × `ROUND_SLEEP` plus tgen's start-up time; the script warns when tgen finishes before a round. It also warns when a round logs no revalidation within `ROUND_SLEEP`.

## 9. Read the results

Each experiment writes these files to `results/`:

| File | Contents |
|---|---|
| `ovs-vswitchd-<config>-<pattern>.log` | the complete `ovs-vswitchd` log, with one `OVS Revalidation` line or more per round |
| `ovs-pmd-<config>-<pattern>.log` | the output of `ovs-appctl dpif-netdev/pmd-perf-show` after the traffic: packets, megaflow hits, upcalls and their cycle histograms |
| `rounds-<config>-<pattern>.txt` | the revalidation lines of each round |
| `tgen-<config>-<pattern>.log` | tgen's output |
| `ansible-tgen-<config>-<pattern>.log` | the Ansible output of the tgen run |

Print the revalidation time of each experiment:

```sh
make summarize-results
```

```
experiment                                  lines      flows    avg duration (ms)    megaflow hits
cord-ofdpa-pruning                              8      96034               311.38           92.4 %
```

`avg duration` is the average `duration` of the `OVS Revalidation` lines among the final 12 lines of the log, which is the value ggplots uses for iterative revalidation. `megaflow hits` is the hit rate that ggplots reads from line 19 of the PMD log.

To plot the results, copy the `ovs-vswitchd-*` and `ovs-pmd-*` logs into ggplots' `data/ovs/`.

## Other targets

`make help` lists the main targets. Useful ones while debugging:

| Target | What it does |
|---|---|
| `make show-revalidation-log` | print the `OVS Revalidation` lines of the running switch |
| `make count-flows` | count the Openflow rules installed in the bridge |
| `make show-datapath-flow-count` | print the number of datapath flows (the cache entries) |
| `make show-pmd-performance` | print the PMD statistics |
| `make run-tgen config=<config>` | send one pipeline's traffic, without updates |
| `make stop-tgen` | unbind the traffic generator's ports and free its hugepages |
| `make stop-ovs` | stop OVS |

## Troubleshooting

| Symptom | Fix |
|---|---|
| `base_ruleset.ovs not found` | generate the update rulesets with Sable (step 4), or set `RULESETS_DIR` |
| `make ping` fails | check `inventory.ini`; with passwords, `sshpass` must be installed (step 2) |
| `pkg-config` cannot find `libdpdk` while configuring OVS | run `make install-dpdk` again; it runs `ldconfig` after installing |
| `ovs-vsctl add-port ... type=dpdk` fails | the ports are not bound to DPDK or hugepages are missing: `make setup-switch-dpdk`, then `make show-dpdk-device-status` and `make show-hugepages` |
| `no revalidation logged within 20s of round N` | check `make show-revalidation-log`; the update files may be empty for that pattern |
| `datapath flows` is far below the number of flows in the trace | tgen is not reaching the switch: check the cabling and `results/ansible-tgen-<config>-<pattern>.log` |

## Repository layout

```
ovs-orchestrator/
├── ovs/                            # Submodule: OVS 2.17 fork with revalidation logging (Sable-Incremental-Cache-Eviction/ovs)
├── deps/                           # DPDK is cloned here (make get-dpdk)
├── roles/
│   ├── tgen/                       # Install, start and stop tgen; fetch its log
│   └── traces/                     # Download Gigaflow's traffic traces to the traffic generator
├── scripts/
│   ├── install-dependencies.sh     # apt packages for the switch
│   ├── run-rounds.sh               # One experiment: base ruleset, traffic, update rounds, logs
│   ├── run-all.sh                  # run-rounds.sh over several pipelines and update patterns
│   └── summarize-results.sh        # The revalidation time of each saved log
├── vars/main.yml                   # Traffic generator NICs, tgen parameters, trace locations
├── results/                        # Experiment logs (gitignored)
├── .claude/                        # Agent skills (.agents/ links here)
├── tgen.yml, traces.yml            # Ansible playbooks for the traffic generator
├── inventory.ini, ansible.cfg      # Ansible inventory and settings
└── Makefile, README.md, CLAUDE.md, LICENSE
```

## Reference

Please cite this paper when using Sable:

```bibtex
@inproceedings{zulfiqar2027sable,
    title = {{Incremental Cache Eviction for Modern vSwitches}},
    author = {Zulfiqar, Annus and Pfaff, Ben and Antichi, Gianni and Shahbaz, Muhammad},
    booktitle = {USENIX NSDI},
    year = {2027},
}
```

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
