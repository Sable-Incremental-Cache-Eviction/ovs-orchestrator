# ***************************************************************************
#
# Copyright 2026 Annus Zulfiqar (University of Michigan)
#                Ben Pfaff (Feldera)
#                Gianni Antichi (Politecnico di Milano)
#                Muhammad Shahbaz (University of Michigan)
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# ***************************************************************************

# Run every target on the switch (the device under test). Targets in the
# "Traffic generator" group drive the traffic generator over Ansible.
# Override any variable below on the command line, e.g. make DVS_PORT1_PCI=0000:3b:00.0 ...

PROJECT_ROOT          := $(CURDIR)

# --- experiment ---------------------------------------------------------------
# config: antrea-ovs, cord-ofdpa, ovn-logical-switch, openflow-ttp-l2l3-acl, pisces-l2l3-acl
config                ?=
update_pattern        ?=
# Sable's update rulesets (base, add and delete per update pattern), written by
# Sable's `make generate-pipebench-updates-for-sable`
RULESETS_DIR          ?= $(abspath $(PROJECT_ROOT)/../sable/rulesets/updates)
RESULTS_DIR           ?= $(PROJECT_ROOT)/results

PIPELINE_PATH_antrea-ovs            := antrea/ovs
PIPELINE_PATH_cord-ofdpa            := cord/ofdpa
PIPELINE_PATH_ovn-logical-switch    := ovn/logical-switch
PIPELINE_PATH_openflow-ttp-l2l3-acl := openflow-ttp/l2l3-acl
PIPELINE_PATH_pisces-l2l3-acl       := pisces/l2l3-acl
pipeline              := $(PIPELINE_PATH_$(config))
UPDATES               := $(RULESETS_DIR)/$(pipeline)/$(update_pattern)

# --- switch NICs (the two ports that connect to the traffic generator) --------
DVS_PORT1_IF          ?= enp6s16f0
DVS_PORT1_PCI         ?= 0000:06:10.0
DVS_PORT2_IF          ?= enp6s16f1
DVS_PORT2_PCI         ?= 0000:06:10.1
DVS_KERNEL_DRIVER     ?= i40e
DPDK_DRIVER           ?= uio_pci_generic
HUGEPAGE_SIZE         ?= 1G
HUGEPAGES_TOTAL       ?= 2G

# --- OVS ----------------------------------------------------------------------
OVS_SOURCE_DIR        := $(PROJECT_ROOT)/ovs
OVS_BUILD_DIR         := $(OVS_SOURCE_DIR)/build
OVS_BUILD_FLAGS       := --without-debug --with-dpdk=static
OVS_BUILD_CFLAGS      := -O2
OVS_DEBUG_BUILD_CFLAGS:= -g
OVS_SYSTEM_ID         := 2022
OVS_PID_FILE          := /usr/local/var/run/openvswitch/ovs-vswitchd.pid
OVS_VSWITCHD_LOG_FILE := /usr/local/var/log/openvswitch/ovs-vswitchd.log
OVS_DB_SOCK           := /usr/local/var/run/openvswitch/db.sock
OVS_SCRIPTS_PATH      := /usr/local/share/openvswitch/scripts
BRIDGE_NAME           := test-br

# --- DPDK (for the switch; tgen builds its own copy) ---------------------------
DPDK_SOURCE_DIR       := $(PROJECT_ROOT)/deps/dpdk
DPDK_BUILD_DIR        := $(DPDK_SOURCE_DIR)/build
DPDK_GIT_LINK         := https://github.com/DPDK/dpdk.git
DPDK_VERSION          := v21.11
DPDK_TOOLS_DIR        := /usr/local/bin

# --- commands -----------------------------------------------------------------
SUDO                  ?= sudo
OVS-CTL               := $(SUDO) env "PATH=$(OVS_SCRIPTS_PATH):/usr/local/sbin:/usr/local/bin:$$PATH" ovs-ctl
OVS-VSCTL             := $(SUDO) ovs-vsctl
OVS-OFCTL             := $(SUDO) ovs-ofctl
OVS-DPCTL             := $(SUDO) ovs-dpctl
OVS-APPCTL            := $(SUDO) ovs-appctl

# --- Ansible (traffic generator) ----------------------------------------------
export ANSIBLE_CONFIG := $(PROJECT_ROOT)/ansible.cfg
TGEN_PLAYBOOK         := $(PROJECT_ROOT)/tgen.yml
TRACES_PLAYBOOK       := $(PROJECT_ROOT)/traces.yml
TGEN_VARS             := $(if $(config),-e '{"pipelines_dynamic": {"current": {"name": "$(config)", "sub_path": "$(pipeline)"}}}')
TGEN_LOG_DEST         ?= $(RESULTS_DIR)/tgen-$(config).log

.DEFAULT_GOAL := help

.PHONY: help
help:
	@echo "Setup (switch)"
	@echo "  install-dependencies         apt packages for DPDK, OVS and Ansible (Ubuntu 22.04)"
	@echo "  get-dpdk                     clone DPDK $(DPDK_VERSION) into deps/dpdk"
	@echo "  build-and-install-dpdk       build DPDK and install it into /usr/local"
	@echo "  get-ovs                      check out the OVS submodule"
	@echo "  build-and-install-ovs-dpdk   build OVS with DPDK and install it into /usr/local"
	@echo "  setup-switch-dpdk            hugepages, $(DPDK_DRIVER), bind $(DVS_PORT1_PCI) and $(DVS_PORT2_PCI) to DPDK"
	@echo "  teardown-switch-dpdk         give the ports back to $(DVS_KERNEL_DRIVER) and free the hugepages"
	@echo ""
	@echo "Traffic generator (over Ansible)"
	@echo "  ping                         check that Ansible reaches the traffic generator"
	@echo "  install-traces               download Gigaflow's traffic traces to the traffic generator"
	@echo "  install-tgen                 clone and build tgen (with DPDK) on the traffic generator"
	@echo "  run-tgen config=...          send the pipeline's traffic once (blocks until tgen finishes)"
	@echo "  fetch-tgen-log config=...    copy tgen's output to results/"
	@echo "  uninstall-tgen, uninstall-traces"
	@echo ""
	@echo "Experiments (switch)"
	@echo "  run-rounds config=... update_pattern=...   one experiment: base ruleset, traffic, update rounds, logs"
	@echo "  run-all                                    run-rounds over CONFIGS x PATTERNS (see scripts/run-all.sh)"
	@echo "  summarize-results                          the revalidation time of each saved log"
	@echo ""
	@echo "OVS (switch)"
	@echo "  resetup-ovs-with-dpdk        restart OVS with a clean database, log and bridge"
	@echo "  install-base-ruleset, install-deletion-ruleset, install-addition-ruleset   config=... update_pattern=..."
	@echo "  show-revalidation-log        the OVS Revalidation lines of the running switch"
	@echo "  show-pmd-performance, show-flows, count-flows, show-datapath-flow-count, stop-ovs"

# ============================== Setup ==========================================

.PHONY: install-dependencies
install-dependencies:
	$(SUDO) $(PROJECT_ROOT)/scripts/install-dependencies.sh

# DPDK
.PHONY: get-dpdk configure-dpdk build-dpdk install-dpdk build-and-install-dpdk show-dpdk-version clean-dpdk-build
get-dpdk:
	git clone $(DPDK_GIT_LINK) $(DPDK_SOURCE_DIR)
	cd $(DPDK_SOURCE_DIR) && git checkout $(DPDK_VERSION)

configure-dpdk:
	cd $(DPDK_SOURCE_DIR) && meson -Denable_kmods=true -Denable_trace_fp=true build

build-dpdk:
	cd $(DPDK_SOURCE_DIR) && ninja -C build

install-dpdk:
	cd $(DPDK_SOURCE_DIR) && $(SUDO) ninja -C build install
	$(SUDO) ldconfig

build-and-install-dpdk: configure-dpdk build-dpdk install-dpdk

show-dpdk-version:
	pkg-config --modversion libdpdk

clean-dpdk-build:
	-$(SUDO) rm -rf $(DPDK_BUILD_DIR)

# OVS
.PHONY: get-ovs boot-ovs-build configure-ovs-build-with-dpdk configure-ovs-build-with-dpdk-with-debug-symbols \
        build-ovs install-ovs build-and-install-ovs-dpdk build-and-install-ovs-dpdk-with-debug-symbols \
        show-ovs-version clean-ovs-build clean-ovs-install
get-ovs:
	git submodule update --init ovs

$(OVS_BUILD_DIR):
	mkdir -p $(OVS_BUILD_DIR)

boot-ovs-build:
	cd $(OVS_SOURCE_DIR) && ./boot.sh

configure-ovs-build-with-dpdk: boot-ovs-build | $(OVS_BUILD_DIR)
	cd $(OVS_BUILD_DIR) && ../configure $(OVS_BUILD_FLAGS) CC=gcc CFLAGS=$(OVS_BUILD_CFLAGS)

configure-ovs-build-with-dpdk-with-debug-symbols: boot-ovs-build | $(OVS_BUILD_DIR)
	cd $(OVS_BUILD_DIR) && ../configure $(OVS_BUILD_FLAGS) CC=gcc CFLAGS=$(OVS_DEBUG_BUILD_CFLAGS)

build-ovs:
	cd $(OVS_BUILD_DIR) && make -j$$(nproc)

install-ovs:
	cd $(OVS_BUILD_DIR) && $(SUDO) make install

build-and-install-ovs-dpdk: configure-ovs-build-with-dpdk build-ovs install-ovs

build-and-install-ovs-dpdk-with-debug-symbols: configure-ovs-build-with-dpdk-with-debug-symbols build-ovs install-ovs

show-ovs-version:
	ovs-vswitchd --version

clean-ovs-build:
	-$(SUDO) rm -rf $(OVS_BUILD_DIR)

clean-ovs-install:
	-$(SUDO) rm -rf /usr/local/sbin/ovs* /usr/local/bin/ovs* /usr/local/lib/libopenvswitch* $(OVS_SCRIPTS_PATH)/ovs*

# DPDK ports and hugepages on the switch
.PHONY: setup-switch-dpdk teardown-switch-dpdk show-dpdk-device-status show-hugepages show-pci-devices
setup-switch-dpdk:
	$(SUDO) $(DPDK_TOOLS_DIR)/dpdk-hugepages.py -p $(HUGEPAGE_SIZE) --setup $(HUGEPAGES_TOTAL)
	$(SUDO) modprobe $(DPDK_DRIVER)
	$(SUDO) ip link set $(DVS_PORT1_IF) down
	$(SUDO) ip link set $(DVS_PORT2_IF) down
	$(SUDO) $(DPDK_TOOLS_DIR)/dpdk-devbind.py -b $(DPDK_DRIVER) $(DVS_PORT1_PCI) $(DVS_PORT2_PCI)

teardown-switch-dpdk:
	$(SUDO) $(DPDK_TOOLS_DIR)/dpdk-devbind.py -b $(DVS_KERNEL_DRIVER) $(DVS_PORT1_PCI) $(DVS_PORT2_PCI)
	$(SUDO) ip link set $(DVS_PORT1_IF) up
	$(SUDO) ip link set $(DVS_PORT2_IF) up
	$(SUDO) $(DPDK_TOOLS_DIR)/dpdk-hugepages.py --clear

show-dpdk-device-status:
	$(SUDO) $(DPDK_TOOLS_DIR)/dpdk-devbind.py --status

show-hugepages:
	grep -i hugepages /proc/meminfo

show-pci-devices:
	$(SUDO) lshw -c network -businfo

# ============================== Traffic generator ==============================

.PHONY: ping install-traces uninstall-traces install-tgen uninstall-tgen resetup-tgen-scripts run-tgen stop-tgen fetch-tgen-log
ping:
	ansible TGEN -m ping

install-traces:
	ansible-playbook $(TRACES_PLAYBOOK) --tags install-traces

uninstall-traces:
	ansible-playbook $(TRACES_PLAYBOOK) --tags uninstall-traces

install-tgen:
	ansible-playbook $(TGEN_PLAYBOOK) --tags install-tgen-dpdk

uninstall-tgen:
	ansible-playbook $(TGEN_PLAYBOOK) --tags uninstall-tgen-dpdk

resetup-tgen-scripts:
	ansible-playbook $(TGEN_PLAYBOOK) --tags resetup-tgen-scripts $(TGEN_VARS)

run-tgen: resetup-tgen-scripts
	ansible-playbook $(TGEN_PLAYBOOK) --tags start-tgen $(TGEN_VARS)
	ansible-playbook $(TGEN_PLAYBOOK) --tags stop-tgen $(TGEN_VARS)

stop-tgen:
	ansible-playbook $(TGEN_PLAYBOOK) --tags stop-tgen $(TGEN_VARS)

fetch-tgen-log:
	ansible-playbook $(TGEN_PLAYBOOK) --tags fetch-tgen-log $(TGEN_VARS) -e 'tgen_log_dest=$(TGEN_LOG_DEST)'

# ============================== Experiments ====================================

.PHONY: run-rounds run-all summarize-results
run-rounds:
	RULESETS_DIR=$(RULESETS_DIR) RESULTS_DIR=$(RESULTS_DIR) $(PROJECT_ROOT)/scripts/run-rounds.sh $(config) $(update_pattern)

run-all:
	RULESETS_DIR=$(RULESETS_DIR) RESULTS_DIR=$(RESULTS_DIR) $(PROJECT_ROOT)/scripts/run-all.sh

summarize-results:
	$(PROJECT_ROOT)/scripts/summarize-results.sh $(RESULTS_DIR)

# ============================== OVS on the switch ==============================

.PHONY: start-ovs-db start-ovs-vswitchd start-ovs stop-ovs ovs-initialize-dpdk pre-setup-ovs-db post-setup-ovs-db \
        resetup-ovs-with-dpdk clean-ovs-run clear-ovsdb-table delete-log-file add-bridge-with-userspace-datapath delete-bridge \
        set-ovs-nhandler-nrevalidator-threads-to-1 assign-1-core-to-pmd-threads ovs-enable-pmd-performance-metrics
start-ovs-db:
	$(OVS-CTL) --no-ovs-vswitchd start --system-id=$(OVS_SYSTEM_ID)

start-ovs-vswitchd:
	$(OVS-CTL) --no-ovsdb-server --db-sock="$(OVS_DB_SOCK)" start

start-ovs: start-ovs-db start-ovs-vswitchd

stop-ovs:
	-$(OVS-CTL) stop

ovs-initialize-dpdk:
	$(OVS-VSCTL) --no-wait set Open_vSwitch . other_config:dpdk-init=true

# keep cache entries for 10 minutes and revalidate at least every 2 seconds
pre-setup-ovs-db:
	$(OVS-VSCTL) --no-wait set Open_vSwitch . other_config:max-idle=600000
	$(OVS-VSCTL) --no-wait set Open_vSwitch . other_config:max-revalidator=2000

post-setup-ovs-db: ovs-enable-pmd-performance-metrics

ovs-enable-pmd-performance-metrics:
	$(OVS-VSCTL) set Open_vSwitch . other_config:pmd-perf-metrics=true

set-ovs-nhandler-nrevalidator-threads-to-1:
	$(OVS-VSCTL) --no-wait set Open_vSwitch . other_config:n-handler-threads=1
	$(OVS-VSCTL) --no-wait set Open_vSwitch . other_config:n-revalidator-threads=1

assign-1-core-to-pmd-threads:
	$(OVS-VSCTL) --no-wait set Open_vSwitch . other_config:pmd-cpu-mask=0x01

resetup-ovs-with-dpdk: \
	clean-ovs-run \
	start-ovs-db \
	clear-ovsdb-table \
	ovs-initialize-dpdk \
	pre-setup-ovs-db \
	start-ovs-vswitchd \
	assign-1-core-to-pmd-threads \
	set-ovs-nhandler-nrevalidator-threads-to-1 \
	post-setup-ovs-db \
	add-bridge-with-userspace-datapath
	$(OVS-VSCTL) add-port $(BRIDGE_NAME)-0 p1 -- set Interface p1 type=dpdk options:dpdk-devargs=$(DVS_PORT1_PCI)
	$(OVS-VSCTL) add-port $(BRIDGE_NAME)-0 p2 -- set Interface p2 type=dpdk options:dpdk-devargs=$(DVS_PORT2_PCI)
	$(OVS-VSCTL) set Interface p1 options:n_rxq=1
	$(OVS-VSCTL) set Interface p2 options:n_rxq=1

clean-ovs-run: clear-pmd-statistics delete-bridge clear-ovsdb-table delete-log-file stop-ovs

clear-ovsdb-table:
	-$(OVS-VSCTL) --all destroy Open_vSwitch

delete-log-file:
	$(SUDO) rm -f $(OVS_VSWITCHD_LOG_FILE)

add-bridge-with-userspace-datapath: delete-bridge
	$(OVS-VSCTL) add-br $(BRIDGE_NAME)-0 \
		-- set bridge $(BRIDGE_NAME)-0 datapath_type=netdev \
		-- set Bridge $(BRIDGE_NAME)-0 fail-mode=secure

delete-bridge:
	-$(OVS-VSCTL) del-br $(BRIDGE_NAME)-0

# Rulesets
.PHONY: check-updates install-base-ruleset install-addition-ruleset install-deletion-ruleset delete-flows
check-updates:
	@test -n "$(pipeline)" || { echo "set config= to one of: antrea-ovs cord-ofdpa ovn-logical-switch openflow-ttp-l2l3-acl pisces-l2l3-acl"; exit 1; }
	@test -n "$(update_pattern)" || { echo "set update_pattern= (e.g. pruning)"; exit 1; }
	@test -f $(UPDATES)/base_ruleset.ovs || { echo "$(UPDATES)/base_ruleset.ovs not found: generate it with Sable's make generate-pipebench-updates-for-sable config=$(config)"; exit 1; }

install-base-ruleset: check-updates
	$(OVS-OFCTL) add-flows $(BRIDGE_NAME)-0 $(UPDATES)/base_ruleset.ovs

install-addition-ruleset: check-updates
	$(OVS-OFCTL) add-flows $(BRIDGE_NAME)-0 $(UPDATES)/add_ruleset.ovs

install-deletion-ruleset: check-updates
	$(OVS-OFCTL) --strict del-flows $(BRIDGE_NAME)-0 - < $(UPDATES)/delete_ruleset.ovs

delete-flows:
	-$(OVS-OFCTL) del-flows $(BRIDGE_NAME)-0

# Inspection
.PHONY: show-ovs-status show-vswitchd-log show-revalidation-log show-coverage-counters show-bridges \
        show-flows count-flows show-datapath-flows show-datapath-flow-count show-pmd-statistics show-pmd-performance \
        clear-pmd-statistics show-ovs-threads
show-ovs-status:
	$(OVS-CTL) status

show-vswitchd-log:
	$(SUDO) cat $(OVS_VSWITCHD_LOG_FILE)

show-revalidation-log:
	$(SUDO) grep 'OVS Revalidation:' $(OVS_VSWITCHD_LOG_FILE)

show-coverage-counters:
	$(OVS-APPCTL) coverage/show | grep rev_

show-bridges:
	$(OVS-VSCTL) show

show-flows:
	$(OVS-OFCTL) dump-flows $(BRIDGE_NAME)-0

count-flows:
	@$(OVS-OFCTL) dump-flows --no-names $(BRIDGE_NAME)-0 | grep -c 'actions='

show-datapath-flows:
	$(OVS-APPCTL) dpctl/dump-flows -m

show-datapath-flow-count:
	@$(OVS-APPCTL) upcall/show | grep -m1 'flows'

show-pmd-statistics:
	$(OVS-APPCTL) dpif-netdev/pmd-stats-show

show-pmd-performance:
	$(OVS-APPCTL) dpif-netdev/pmd-perf-show

clear-pmd-statistics:
	-$(OVS-APPCTL) dpif-netdev/pmd-stats-clear

show-ovs-threads:
	ps -T -p $$($(SUDO) cat $(OVS_PID_FILE))
