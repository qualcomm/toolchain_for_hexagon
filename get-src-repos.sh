#!/bin/bash

#  Copyright (c) 2021, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

set -euo pipefail

SRC_DIR=${1}
MANIFEST_DIR=${2}
H2_REPO=${H2_REPO:-https://github.com/qualcomm/hexagon-hypervisor.git}
H2_REF=${H2_REF:-update_20261121}

echo Cloning repos into "${SRC_DIR}":
git clone -q --branch=llvmorg-23.1.6 https://github.com/llvm/llvm-project &
git clone -q --branch=llvmorg-23.1.6 https://github.com/llvm/llvm-test-suite &
git clone --depth=1 -q --branch=bcain-hexagon-dec06-2026 https://git.kernel.org/pub/scm/linux/kernel/git/bcain/linux.git linux &
git clone --depth=1 -q https://github.com/python/cpython &
git clone -q git://repo.or.cz/libc-test &
git clone -q https://git.busybox.net/busybox/ &
git clone -q --branch=hexagon-2026.12.10 https://github.com/quic/buildroot/ &


git clone -q --branch=hexagon-v1.2.6-oct-2026 https://github.com/quic/musl &
git clone --depth=1 -q --branch=1.8.12 https://github.com/picolibc/picolibc &
git clone -q --branch=v0.6.3 https://github.com/quic/hexagonMVM &
git clone -q --branch=hexagon-sysemu-09-dec-2026 https://github.com/qualcomm/qemu &
git clone -q "${H2_REPO}" hexagon-hypervisor &

wait
git -C hexagon-hypervisor checkout -q "${H2_REF}"
git -C libc-test checkout -q f2bac7711bec93467b73bec1465579ea0b8d5071
git clone -q --branch=release/23.1.5.1 https://github.com/qualcomm/eld/ llvm-project/eld/

# Keep Git checkouts consistent with the patched source-archive build, which
# uses patch(1): git apply places a hunk that has no context differently.
apply_repo_patches() {
	local repo=$1 ref=$2 patch
	for patch in "${SRC_DIR}/patches/${repo}/${ref}/"*.patch; do
		[[ -f "${patch}" ]] || continue
		patch -d "${repo}" -p1 -s < "${patch}"
	done
}
apply_repo_patches llvm-project llvmorg-23.1.6
apply_repo_patches qemu hexagon-sysemu-09-dec-2026
apply_repo_patches buildroot hexagon-2026.12.10
apply_repo_patches libc-test f2bac7711bec93467b73bec1465579ea0b8d5071

apply_repo_patches hexagon-hypervisor "${H2_REF}"

dump_checkout_info() {
	out=${1}
	mkdir -p ${out}
	for d in ./*
	do
		if [[ -d ${d} ]]; then
			proj=$(basename ${d})
			cd ${d}
			git remote -v > ${out}/${proj}.txt
			git log -3 HEAD >> ${out}/${proj}.txt
			cd -
		fi
	done
}

mkdir -p ${MANIFEST_DIR}
dump_checkout_info ${MANIFEST_DIR}

cat <<EOF
Now that you've cloned the source repos, refer to Dockerfile to find the git refs
of each repo that should be checked out to build a known good configuration.
EOF
