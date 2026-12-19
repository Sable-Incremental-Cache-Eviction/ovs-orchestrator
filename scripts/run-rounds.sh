#!/usr/bin/env bash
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

# One OVS revalidation experiment for a pipeline and an update pattern:
#   1. restart OVS on the switch with a clean database and log
#   2. install the pattern's base ruleset
#   3. start the pipeline's traffic on the traffic generator, in the background (tgen
#      sends for tgen.params.time_limit seconds, 300 by default), and sleep FILL_SLEEP
#      seconds so that the megaflow cache fills
#   4. while the traffic keeps running, apply the update rounds (default: add, delete,
#      add, delete) and sleep ROUND_SLEEP seconds after each one, the last included,
#      so that OVS logs its revalidation.
#      add installs add_ruleset.ovs; delete removes the rules in delete_ruleset.ovs, which
#      are the same rules, so the rounds start with add.
#   5. save the vswitchd log, wait for tgen to finish, then save the PMD statistics,
#      tgen's output and a per-round summary
#
# usage: scripts/run-rounds.sh <config> <update_pattern>
# environment: RULESETS_DIR, RESULTS_DIR, ROUNDS, FILL_SLEEP, ROUND_SLEEP
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "usage: $0 <config> <update_pattern>" >&2
    exit 1
fi
config=$1
pattern=$2

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RULESETS_DIR=${RULESETS_DIR:-$(cd "$ROOT/.." && pwd)/sable/rulesets/updates}
RESULTS_DIR=${RESULTS_DIR:-$ROOT/results}
ROUNDS=${ROUNDS:-"add delete add delete"}
FILL_SLEEP=${FILL_SLEEP:-120}
ROUND_SLEEP=${ROUND_SLEEP:-20}
VSWITCHD_LOG=${VSWITCHD_LOG:-/usr/local/var/log/openvswitch/ovs-vswitchd.log}

case $config in
    antrea-ovs)            sub_path=antrea/ovs ;;
    cord-ofdpa)            sub_path=cord/ofdpa ;;
    ovn-logical-switch)    sub_path=ovn/logical-switch ;;
    openflow-ttp-l2l3-acl) sub_path=openflow-ttp/l2l3-acl ;;
    pisces-l2l3-acl)       sub_path=pisces/l2l3-acl ;;
    *) echo "unknown config '$config'" >&2; exit 1 ;;
esac

updates=$RULESETS_DIR/$sub_path/$pattern
for f in base_ruleset.ovs add_ruleset.ovs delete_ruleset.ovs; do
    if [[ ! -f $updates/$f ]]; then
        echo "$updates/$f not found." >&2
        echo "Generate it in Sable with: make generate-pipebench-updates-for-sable config=$config" >&2
        exit 1
    fi
done

mkdir -p "$RESULTS_DIR"
summary=$RESULTS_DIR/rounds-$config-$pattern.txt
: > "$summary"

log() { echo "[$(date +%T)] $*"; }
run_make() { make -C "$ROOT" --no-print-directory RULESETS_DIR="$RULESETS_DIR" RESULTS_DIR="$RESULTS_DIR" "$@"; }
revalidation_lines() { sudo grep 'OVS Revalidation:' "$VSWITCHD_LOG" || true; }
count_revalidations() { revalidation_lines | wc -l; }
datapath_flows() { sudo ovs-appctl upcall/show | sed -n 's/.*(current \([0-9]*\)).*/\1/p' | head -n 1; }

log "$config / $pattern: restarting OVS"
run_make resetup-ovs-with-dpdk

log "installing $updates/base_ruleset.ovs"
run_make install-base-ruleset config="$config" update_pattern="$pattern"
log "OpenFlow rules installed: $(run_make -s count-flows)"

log "starting traffic on the traffic generator"
# in its own process group, so that stopping it also stops ansible-playbook
setsid make -C "$ROOT" --no-print-directory RULESETS_DIR="$RULESETS_DIR" RESULTS_DIR="$RESULTS_DIR" \
    run-tgen config="$config" > "$RESULTS_DIR/ansible-tgen-$config-$pattern.log" 2>&1 &
tgen_pid=$!
stop_tgen_on_exit() {
    if kill -0 "$tgen_pid" 2>/dev/null; then
        log "stopping tgen"
        kill -- "-$tgen_pid" 2>/dev/null || kill "$tgen_pid" 2>/dev/null || true
        run_make stop-tgen config="$config" > /dev/null 2>&1 || true
    fi
}
trap stop_tgen_on_exit EXIT
log "sleeping ${FILL_SLEEP}s while the cache fills"
sleep "$FILL_SLEEP"
log "datapath flows: $(datapath_flows)"

round=0
for update in $ROUNDS; do
    round=$((round + 1))
    case $update in
        delete) target=install-deletion-ruleset ;;
        add)    target=install-addition-ruleset ;;
        *) echo "unknown round '$update' in ROUNDS (use delete or add)" >&2; exit 1 ;;
    esac
    if [[ -z ${traffic_stopped:-} ]] && ! kill -0 "$tgen_pid" 2>/dev/null; then
        traffic_stopped=1
        log "warning: tgen finished before round $round; raise tgen.params.time_limit in vars/main.yml"
    fi
    before=$(count_revalidations)
    log "round $round: $update"
    run_make "$target" config="$config" update_pattern="$pattern"
    sleep "$ROUND_SLEEP"
    lines=$(revalidation_lines | tail -n +"$((before + 1))")
    if [[ -z $lines ]]; then
        log "warning: no revalidation logged within ${ROUND_SLEEP}s of round $round"
    else
        sed "s/^/round $round ($update): /" <<< "$lines" | tee -a "$summary"
    fi
done

# ggplots averages the revalidation lines among the final 12 lines of this log, so save
# it now, before tgen stops and OVS logs anything else
sudo cat "$VSWITCHD_LOG" > "$RESULTS_DIR/ovs-vswitchd-$config-$pattern.log"

log "waiting for tgen to finish"
if ! wait "$tgen_pid"; then
    log "warning: run-tgen failed; see results/ansible-tgen-$config-$pattern.log"
fi
run_make fetch-tgen-log config="$config" TGEN_LOG_DEST="$RESULTS_DIR/tgen-$config-$pattern.log" > /dev/null

# ggplots reads the megaflow hit rate from line 19 of this log, so the command line
# and blank lines go first to put "Megaflow hits" on that line
pmd=$(sudo ovs-appctl dpif-netdev/pmd-perf-show)
hits_line=$(grep -n -m1 'Megaflow hits' <<< "$pmd" | cut -d: -f1 || true)
{
    echo "sudo ovs-appctl dpif-netdev/pmd-perf-show"
    if [[ -n $hits_line ]]; then
        for ((i = 2; i < 19 - hits_line + 1; i++)); do echo; done
    fi
    echo "$pmd"
} > "$RESULTS_DIR/ovs-pmd-$config-$pattern.log"
if ! sed -n 19p "$RESULTS_DIR/ovs-pmd-$config-$pattern.log" | grep -q 'Megaflow hits'; then
    log "warning: line 19 of ovs-pmd-$config-$pattern.log is not the Megaflow hits line that ggplots reads"
fi

log "saved ovs-vswitchd-$config-$pattern.log, ovs-pmd-$config-$pattern.log, tgen-$config-$pattern.log and rounds-$config-$pattern.txt in $RESULTS_DIR"
