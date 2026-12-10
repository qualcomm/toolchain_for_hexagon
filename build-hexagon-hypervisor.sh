#!/usr/bin/env bash

#  Copyright (c) 2026, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

# Build the H2 hypervisor's booter and QEMU's loadlinux firmware with the
# toolchain built by this repository, against the H2 sysroot that
# build-h2-sysroot.sh installs into it.
#
#   TOOLCHAIN_DIR  installed toolchain (the directory holding bin/)
#   H2_DIR         H2 source checkout
#   ARTIFACT_BASE, ARTIFACT_TAG
#                  the firmware goes to
#                  ${ARTIFACT_BASE}/${ARTIFACT_TAG}/hexagon-hypervisor

set -euo pipefail

: "${TOOLCHAIN_DIR:?TOOLCHAIN_DIR must name the installed toolchain}"
: "${ARTIFACT_BASE:?ARTIFACT_BASE must name the artifact root}"
: "${ARTIFACT_TAG:?ARTIFACT_TAG must name the artifact directory}"

TOOLCHAIN_BIN=$(realpath "${TOOLCHAIN_DIR}/bin")
H2_DIR="${H2_DIR:-$(pwd)/hexagon-hypervisor}"
OUTPUT_DIR="${ARTIFACT_BASE}/${ARTIFACT_TAG}/hexagon-hypervisor"

if [[ ! -d ${H2_DIR} ]]; then
    echo "error: H2 source directory is missing: ${H2_DIR}" >&2
    exit 1
fi

# The config file for H2 programs also places .start at booter's guest load
# address.  The firmware images set their own addresses, and with .start held
# there a SoC loadlinux grows to more than 2GB.  Use the same settings without
# that line.
firmware_cfg=$(mktemp --suffix=.cfg)
trap 'rm -f "${firmware_cfg}"' EXIT
sed -e '/^-Wl,--section-start=\.start=/d' \
    -e "s|<CFGDIR>|${TOOLCHAIN_BIN}|g" \
    "${TOOLCHAIN_BIN}/hexagon-unknown-h2-elf.cfg" >"${firmware_cfg}"

export PATH="${TOOLCHAIN_BIN}:${PATH}"
cc_args="--target=hexagon-h2-elf --no-default-config --config=${firmware_cfg}"

# H2's makefiles name the Hexagon SDK tools; override them.  QURT_LIB and
# _HDR_TREE_DIRS leave the QuRT compatibility layer out, and H2 writes
# "if !p0 jump", which LLVM accepts with a diagnostic.
h2_tools=(
    CC="${TOOLCHAIN_BIN}/clang ${cc_args}"
    CXX="${TOOLCHAIN_BIN}/clang++ ${cc_args}"
    AS="${TOOLCHAIN_BIN}/clang ${cc_args}"
    LD="${TOOLCHAIN_BIN}/clang ${cc_args}"
    AR="${TOOLCHAIN_BIN}/llvm-ar"
    RANLIB="${TOOLCHAIN_BIN}/llvm-ranlib"
    ELFCOPY="${TOOLCHAIN_BIN}/llvm-objcopy"
    OBJDUMP="${TOOLCHAIN_BIN}/llvm-objdump"
    PICOLIBC=1
    PICOLIBC_CC_PATH="${TOOLCHAIN_BIN}/clang"
    QURT_LIB=
    _HDR_TREE_DIRS=syscall/angel/include
    H2K_EXTRA_CFLAGS=-Wno-error=inline-asm
    H2_EXTRA_CFLAGS=-Wno-error=inline-asm
)

mkdir -p "${OUTPUT_DIR}"

for archv in 68 73 81; do
    # Keep each architecture independent: the H2 artifact paths are shared
    # across variants and their generated configuration is architecture-specific.
    make "${h2_tools[@]}" -C "${H2_DIR}" USE_PKW=0 ARCHV="${archv}" TARGET=opt clean
    make "${h2_tools[@]}" -C "${H2_DIR}" -j"$(nproc)" USE_PKW=0 ARCHV="${archv}" TARGET=opt \
        NULL_ANGEL_TRAP=1 SHUTDOWN_AFTER_GUEST_EXIT=1 build
    make "${h2_tools[@]}" -C "${H2_DIR}/linux" -j"$(nproc)" USE_PKW=0 ARCHV="${archv}" NO_LOAD=1 \
        NULL_ANGEL_TRAP=1 SHUTDOWN_AFTER_GUEST_EXIT=1 \
        LINUX_LINK_ADDR=0xa0000000 \
        INSTALLPATH="${H2_DIR}/artifacts_picolibc/v${archv}/opt/install" \
        KERNELPATH="${H2_DIR}/artifacts_picolibc/v${archv}/opt/build/kernel" \
        loadlinux

    install -D -m 0755 \
        "${H2_DIR}/artifacts_picolibc/v${archv}/opt/install/bin/booter" \
        "${OUTPUT_DIR}/booter_v${archv}"
    install -D -m 0755 "${H2_DIR}/linux/loadlinux" \
        "${OUTPUT_DIR}/hexagon_loadlinux_v${archv}"
done

# SoC machines place DDR at 0x80000000, so their firmware and guest start must
# be in DDR, while virt's firmware above is linked at physical zero.  The
# placements are those qemu-hexagon-testing's h2_builds uses for each machine;
# upstream H2 defaults H2K_GUEST_START to 0x02000000.  Build each machine in
# turn: loadlinux depends on the placement.
#   machine:archv:H2K_LOAD_ADDR:H2K_GUEST_START:LINUX_LINK_ADDR
for spec in \
    qcs6490_cdsp:68:0x88f00000:0x8a000000:0xa1000000 \
    sa8775p_cdsp:73:0x9b800000:0x9c000000:0xa0000000 \
    sm8975_nsp:81:0x9b900000:0x9c000000:0xa0000000 \
    sa8797p_nsp0:81:0x8d900000:0x8e000000:0xa0000000 \
    sc8480xp_nsp0:81:0x8d900000:0x8f000000:0xa0000000; do
    IFS=: read -r machine archv load_addr guest_start link_addr <<<"${spec}"
    placement=(H2K_LOAD_ADDR="${load_addr}" H2K_GUEST_START="${guest_start}")
    make "${h2_tools[@]}" -C "${H2_DIR}" USE_PKW=0 ARCHV="${archv}" TARGET=opt clean
    make "${h2_tools[@]}" -C "${H2_DIR}" -j"$(nproc)" USE_PKW=0 ARCHV="${archv}" TARGET=opt \
        NULL_ANGEL_TRAP=1 SHUTDOWN_AFTER_GUEST_EXIT=1 "${placement[@]}" build
    make "${h2_tools[@]}" -C "${H2_DIR}/linux" -j"$(nproc)" USE_PKW=0 ARCHV="${archv}" NO_LOAD=1 \
        NULL_ANGEL_TRAP=1 SHUTDOWN_AFTER_GUEST_EXIT=1 "${placement[@]}" \
        LINUX_LINK_ADDR="${link_addr}" \
        INSTALLPATH="${H2_DIR}/artifacts_picolibc/v${archv}/opt/install" \
        KERNELPATH="${H2_DIR}/artifacts_picolibc/v${archv}/opt/build/kernel" \
        loadlinux
    install -D -m 0755 "${H2_DIR}/linux/loadlinux" \
        "${OUTPUT_DIR}/hexagon_loadlinux_${machine}"
done
