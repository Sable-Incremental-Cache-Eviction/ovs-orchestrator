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

# Install the packages the switch needs to build DPDK and OVS and to drive the
# traffic generator with Ansible. The package names are for Ubuntu 22.04.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "run as root: sudo $0" >&2
    exit 1
fi

apt-get update
apt-get install -y \
    build-essential git curl unzip pkg-config lshw \
    autoconf automake libtool python3 python3-pip \
    meson ninja-build python3-pyelftools libnuma-dev libpcap-dev \
    libssl-dev libcap-ng-dev "linux-headers-$(uname -r)" \
    ansible sshpass
