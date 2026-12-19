---
name: ovs-build
description: Build and install DPDK v21.11 and the OVS 2.17 fork (the ovs submodule) on the switch, and understand what the fork changes - the OVS Revalidation log line and the fixed flow limit. Use when building or rebuilding OVS or DPDK, when configure cannot find libdpdk, when ovs-vswitchd will not start, or when asked where the revalidation time comes from.
---

# Building DPDK and OVS on the switch

## Commands

```sh
make get-dpdk                     # git clone https://github.com/DPDK/dpdk.git deps/dpdk; checkout v21.11
make build-and-install-dpdk       # meson -Denable_kmods=true -Denable_trace_fp=true; ninja; ninja install; ldconfig
make show-dpdk-version            # 21.11.x

make get-ovs                      # git submodule update --init ovs
make build-and-install-ovs-dpdk   # boot.sh; configure --without-debug --with-dpdk=static CFLAGS=-O2; make; make install
make show-ovs-version             # ovs-vswitchd (Open vSwitch) 2.17.90
```

- DPDK installs into `/usr/local` (libraries in `/usr/local/lib/x86_64-linux-gnu`, tools such as `dpdk-devbind.py` and `dpdk-hugepages.py` in `/usr/local/bin`). OVS's configure finds it through `pkg-config libdpdk`.
- OVS installs into `/usr/local`: binaries in `/usr/local/{bin,sbin}`, `ovs-ctl` in `/usr/local/share/openvswitch/scripts`, the log in `/usr/local/var/log/openvswitch/ovs-vswitchd.log`.
- For a debug build: `make build-and-install-ovs-dpdk-with-debug-symbols` (`CFLAGS=-g`).
- To rebuild from scratch: `make stop-ovs clean-ovs-build clean-ovs-install`, then build again.
- `-Denable_kmods=true` builds DPDK's kernel modules and needs the headers of the running kernel (`linux-headers-$(uname -r)`, installed by `make install-dependencies`).

## What the fork changes

The `ovs` submodule is [Sable-Incremental-Cache-Eviction/ovs](https://github.com/Sable-Incremental-Cache-Eviction/ovs): upstream OVS master at commit `4f933301f0ed` (February 2022, version 2.17.90) plus the changes below, which its `README.rst` also lists. The ones that matter for the measurements are in `ofproto/ofproto-dpif-upcall.c` and `lib/dpif-netdev.c`:

- `udpif_revalidator()` logs one line per revalidation round, from the leader revalidator thread:
  ```
  OVS Revalidation: flows=<n_flows>, megaflows_revalidated=<n>, duration=<ms>ms, flow_limit=<limit>
  ```
  - `duration`: from the start of the flow dump to the end of the sweep, so dumping, revalidating and deleting stale entries are all included.
  - `megaflows_revalidated`: entries for which `revalidate_ukey()` re-translated the flow, counted in `revalidate()`. The line is printed only when this is non-zero, so idle rounds stay silent.
  - Entries evicted are not counted. Sable's own logs report evictions.
- The dynamic flow-limit adjustment is commented out. The limit stays at `other_config:flow-limit`, 200000 by default. The traces have 100K unique flows, so the cache never reaches the limit.
- `dfc_processing()` in `lib/dpif-netdev.c` skips the exact-match cache (EMC) lookup, so every packet is looked up in the megaflow cache, and the megaflow hit rate in `pmd-perf-show` covers all packets.

`make show-revalidation-log` prints these lines from the running switch.

## Failure modes

| Symptom | Fix |
|---|---|
| configure: `libdpdk not found` | `make install-dpdk` (it runs `ldconfig`), and check `make show-dpdk-version` |
| meson: `Dependency "libelf"`/`pyelftools` errors | `make install-dependencies` |
| DPDK kmods fail to build | install `linux-headers-$(uname -r)`; rebuild with `make clean-dpdk-build build-and-install-dpdk` |
| `ovs-vsctl: unix:/usr/local/var/run/openvswitch/db.sock: database connection failed` | OVS is not running: `make resetup-ovs-with-dpdk` |
| `ovs-vswitchd` exits after `dpdk-init=true` | no hugepages: `make setup-switch-dpdk`, `make show-hugepages` |
