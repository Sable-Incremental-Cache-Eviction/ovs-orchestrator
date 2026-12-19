---
name: orchestrator-setup
description: Bring up the two-machine setup from scratch - which machine runs what, cloning with the ovs submodule, apt dependencies, Ansible inventory, NIC variables, and the order of setup steps. Use when nothing works yet, on a new pair of machines, when make ping fails, or when deciding where a command runs.
---

# Setting up the switch and the traffic generator

## Who runs what

| Machine | Runs | Reached by |
|---|---|---|
| switch | OVS, the Makefile, `scripts/`, Ansible (the control node) | you, over SSH |
| traffic generator | tgen and its DPDK, the traces under `/tmp/ovs-orchestrator/` | Ansible from the switch (`inventory.ini`, host `TGEN`) |

Every `make` target runs on the switch. Targets in the "Traffic generator" group of `make help` call `ansible-playbook` against `TGEN`. Nothing needs to be run by hand on the traffic generator.

There is no third machine: the traffic generator downloads the traces from figshare (`tgen-and-traces`), and the logs stay on the switch in `results/`. No credentials other than the traffic generator's login are needed; all repositories are cloned over HTTPS.

## Order

1. On the switch, clone `ovs-orchestrator` (with `--recurse-submodules`) and `sable` into the same directory. `make get-ovs` fetches the `ovs/` submodule in an existing clone.
2. `make install-dependencies`: build tools, DPDK build dependencies (`meson`, `ninja-build`, `python3-pyelftools`, `libnuma-dev`, kernel headers), `ansible` and `sshpass`.
3. Build DPDK and OVS (`ovs-build`).
4. Generate Sable's update rulesets (`revalidation-rounds`, "Inputs").
5. Fill in `inventory.ini`, `tgen.ports` in `vars/main.yml`, and the `DVS_*` variables in the Makefile.
6. `make ping`, `make install-traces`, `make install-tgen` (`tgen-and-traces`).
7. `make setup-switch-dpdk`. Repeat it after every reboot.
8. `make run-rounds ...` or `make run-all` (`revalidation-rounds`).

## inventory.ini

```ini
[NODES]
TGEN ansible_host=<tgen-ip> ansible_user=<user> ansible_password=<password> ansible_sudo_pass=<root-password>
```

- Password login needs `sshpass` on the switch (installed in step 2).
- For key login, remove `ansible_password` and `ansible_sudo_pass`. The user then needs passwordless sudo, or log in as root.
- Never commit real addresses or passwords. The committed file holds placeholders only.
- `ansible.cfg` turns off host key checking, so the traffic generator's host key changing does not stop a run.

## NIC variables

The two machines need not have the same NIC names or PCIe addresses:

- traffic generator: `tgen.ports` in `vars/main.yml`. Port 0 transmits (`tgen.params.dpdk.tx: 0`), port 1 receives.
- switch: `DVS_PORT1_IF`, `DVS_PORT1_PCI`, `DVS_PORT2_IF`, `DVS_PORT2_PCI`, `DVS_KERNEL_DRIVER` and `DPDK_DRIVER` at the top of the Makefile, or on the `make` command line.

Find them with `make show-pci-devices` on the switch and `lshw -c network -businfo` on the traffic generator. Cable traffic generator port 0 to switch `p1`, and switch `p2` to traffic generator port 1. The bridge runs in `fail-mode=secure`, so only the installed rules forward packets.

## sudo

The Makefile uses `SUDO ?= sudo`. Run on the switch as a user with sudo rights. Passwordless sudo avoids prompts in the middle of `make run-all`.

## Failure modes

| Symptom | Cause |
|---|---|
| `make ping`: `to use the 'ssh' connection type with passwords, you must install the sshpass program` | `sshpass` missing on the switch |
| `make ping`: `UNREACHABLE` | wrong `ansible_host`, or SSH blocked |
| `get-ovs` asks for GitHub credentials | the `ovs` submodule's repository is not public |
