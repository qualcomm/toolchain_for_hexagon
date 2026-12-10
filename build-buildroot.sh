#!/bin/bash

#  Copyright (c) 2024, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

set -euo pipefail

BASE=$(readlink -f ${PWD})
# Must match build-toolchain.sh's NATIVE_TRIPLE exactly.
NATIVE_TRIPLE="$(uname -p)-$(lsb_release -is | tr '[:upper:]' '[:lower:]')-$(lsb_release -rs)"

set -x
TOOLCHAIN_INSTALL_REL=${TOOLCHAIN_INSTALL}
TOOLCHAIN_INSTALL=$(readlink -f ${TOOLCHAIN_INSTALL})
TOOLCHAIN_BIN=${TOOLCHAIN_INSTALL}/${NATIVE_TRIPLE}/bin
export PATH=${TOOLCHAIN_BIN}:${PATH}

# TODO: change build to use unprivileged user
export FORCE_UNSAFE_CONFIGURE=1
export BR2_DL_DIR=$PWD/br_download/

build_buildroot() {
    local output_dir=$1
    local defconfig=$2
    local artifact_dir=$3

    make -C buildroot/ O="${PWD}/${output_dir}" "${defconfig}"
    # Use the toolchain just built here instead of downloading a released one.
    local config="${PWD}/${output_dir}/.config"
    sed -i -e '/^BR2_TOOLCHAIN_EXTERNAL_DOWNLOAD=/d' \
        -e '/^BR2_TOOLCHAIN_EXTERNAL_HEADERS_/d' \
        -e '/^BR2_TOOLCHAIN_EXTERNAL_PREINSTALLED=/d' \
        -e '/^BR2_TOOLCHAIN_EXTERNAL_PATH=/d' \
        -e '/^BR2_TOOLCHAIN_EXTERNAL_REL_BIN_PATH=/d' \
        -e '/^BR2_LINUX_KERNEL_CUSTOM_REPO_VERSION=/d' "${config}"
    cat >> "${config}" <<EOF
BR2_TOOLCHAIN_EXTERNAL_PREINSTALLED=y
BR2_TOOLCHAIN_EXTERNAL_PATH="${TOOLCHAIN_INSTALL}/${NATIVE_TRIPLE}"
BR2_TOOLCHAIN_EXTERNAL_REL_BIN_PATH="bin"
BR2_TOOLCHAIN_EXTERNAL_HEADERS_7_3=y
BR2_LINUX_KERNEL_CUSTOM_REPO_VERSION="bcain-hexagon-dec06-2026"
EOF
    # A local checkout can be used for reproducible offline kernel builds.
    if [[ -n "${LINUX_OVERRIDE_SRCDIR:-}" ]]; then
        printf 'LINUX_OVERRIDE_SRCDIR = %s\n' "${LINUX_OVERRIDE_SRCDIR}" > "${output_dir}/local.mk"
    fi
    make -C "${output_dir}" olddefconfig
    make -C "${output_dir}" -j"${BUILD_JOBS:-$(nproc)}"
    make -C "${output_dir}" legal-info
    mkdir -p "${artifact_dir}"
    install -D "${output_dir}"/images/* "${artifact_dir}/"
    # Only the images are used from here on.  In a container, remove the build
    # tree so that it does not become part of the image layer.
    if [[ "${IN_CONTAINER-0}" -eq 1 ]]; then
        rm -rf "${output_dir}"
    fi
}

# Build the compact initramfs first, then the full development root filesystem.
build_buildroot "obj_buildroot_${ARTIFACT_TAG}_qcs6490_cdsp" qcom_qcs6490_cdsp_defconfig \
    "${ARTIFACT_BASE}/${ARTIFACT_TAG}/qcs6490-cdsp"
build_buildroot "obj_buildroot_${ARTIFACT_TAG}_qemu" qcom_dsp_qemu_defconfig \
    "${ARTIFACT_BASE}/${ARTIFACT_TAG}"

if [[ "${IN_CONTAINER-0}" -eq 1 ]]; then
    rm -rf "${BR2_DL_DIR}"
fi
