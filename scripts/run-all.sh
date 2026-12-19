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

# Run scripts/run-rounds.sh for every pipeline in CONFIGS and update pattern in PATTERNS.
# The defaults are the four pipelines and five update patterns of Sable's end-to-end evaluation.
#
# usage: scripts/run-all.sh
# environment: CONFIGS, PATTERNS, and everything scripts/run-rounds.sh reads
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CONFIGS=${CONFIGS:-"cord-ofdpa pisces-l2l3-acl ovn-logical-switch antrea-ovs"}
PATTERNS=${PATTERNS:-"security pruning recovery elasticity telemetry"}

for config in $CONFIGS; do
    for pattern in $PATTERNS; do
        "$ROOT/scripts/run-rounds.sh" "$config" "$pattern"
    done
done

make -C "$ROOT" --no-print-directory stop-ovs
"$ROOT/scripts/summarize-results.sh" "${RESULTS_DIR:-$ROOT/results}"
