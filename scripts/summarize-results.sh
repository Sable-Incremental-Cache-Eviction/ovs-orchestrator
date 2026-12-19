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

# Print, for each ovs-vswitchd-<config>-<pattern>.log in a results directory, the
# revalidation time that ggplots uses (the average duration of the "OVS Revalidation"
# lines among the final 12 lines of the log) and the megaflow hit rate that ggplots
# reads from line 19 of the matching ovs-pmd log.
#
# usage: scripts/summarize-results.sh [results-dir]
set -euo pipefail

dir=${1:-$(cd "$(dirname "$0")/.." && pwd)/results}
shopt -s nullglob
logs=("$dir"/ovs-vswitchd-*.log)
if (( ${#logs[@]} == 0 )); then
    echo "no ovs-vswitchd-*.log in $dir"
    exit 0
fi

printf '%-40s %8s %10s %20s %16s\n' "experiment" "lines" "flows" "avg duration (ms)" "megaflow hits"
for log in "${logs[@]}"; do
    name=$(basename "$log" .log)
    name=${name#ovs-vswitchd-}
    lines=$(tail -n 12 "$log" | grep 'INFO|OVS Revalidation: flows' || true)
    n=$(grep -c . <<< "$lines" || true)
    flows=$(tail -n 1 <<< "$lines" | sed -n 's/.*flows=\([0-9]*\),.*/\1/p')
    avg=$(sed -n 's/.*duration=\([0-9]*\)ms.*/\1/p' <<< "$lines" | awk '{s+=$1; n++} END {if (n) printf "%.2f", s/n}')
    hits=$(sed -n 19p "$dir/ovs-pmd-$name.log" 2>/dev/null | sed -n 's/.*Megaflow hits: *[0-9]* *( *\([0-9.]*\) %.*/\1 %/p')
    printf '%-40s %8s %10s %20s %16s\n' "$name" "$n" "${flows:--}" "${avg:--}" "${hits:--}"
done
