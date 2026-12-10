# The image built from the top-level Dockerfile; build-in-container.sh passes
# its name.
ARG TOOLCHAIN_IMAGE
FROM ${TOOLCHAIN_IMAGE} AS toolchain

# Keep the main image's Ubuntu 22.04 binary compatibility baseline.
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && \
    apt-get install -y software-properties-common && \
    add-apt-repository -y ppa:deadsnakes/ppa

RUN dpkg --add-architecture arm64 && \
    sed -i 's/^deb http/deb [arch=amd64] http/' /etc/apt/sources.list && \
    for suite in jammy jammy-updates jammy-security; do \
        echo "deb [arch=arm64] http://ports.ubuntu.com/ubuntu-ports ${suite} main universe"; \
    done >> /etc/apt/sources.list && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
        bison build-essential flex git make ninja-build pkg-config xz-utils \
        python3.12 python3.12-venv \
        gcc-aarch64-linux-gnu g++-aarch64-linux-gnu libc6-dev-arm64-cross \
        libglib2.0-dev \
        libfdt-dev:arm64 libglib2.0-dev:arm64 libpixman-1-dev:arm64 \
        libslirp-dev:arm64 zlib1g-dev:arm64

# QEMU also runs build-time tools that need the native glib, so the arm64
# search path must apply to the cross pkg-config alone.
RUN printf '#!/bin/sh\nPKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig exec pkg-config "$@"\n' \
        > /usr/local/bin/aarch64-linux-gnu-pkg-config && \
    chmod +x /usr/local/bin/aarch64-linux-gnu-pkg-config

ARG ARTIFACT_BASE
ARG ARTIFACT_TAG

ARG QEMU_INSTALL_DIR=qemu-hexagon-aarch64-linux
ARG QEMU_SRC_DIR=/root/qemu

COPY --from=toolchain /root/hexagon-toolchain/qemu ${QEMU_SRC_DIR}
COPY --from=toolchain \
    /usr/local/hexagon-artifacts/${ARTIFACT_TAG}/hexagon-hypervisor /root/h2
RUN mkdir -p ${QEMU_SRC_DIR}/build && cd ${QEMU_SRC_DIR}/build && \
    ../configure --without-default-features --disable-capstone \
                 --disable-guest-agent --disable-containers \
                 --enable-fdt=system \
                 --enable-pixman \
                 --enable-plugins \
                 --enable-slirp \
                 --cross-prefix=aarch64-linux-gnu- \
                 --python=/usr/bin/python3.12 \
                 --target-list=hexagon-softmmu,hexagon-linux-user \
                 --prefix=${QEMU_SRC_DIR}/build/${QEMU_INSTALL_DIR} && \
    make -j$(nproc) && make install && \
    install -m 0644 -t ${QEMU_INSTALL_DIR}/share/qemu /root/h2/hexagon_loadlinux_* && \
    RESULTS_DIR=${ARTIFACT_BASE}/${ARTIFACT_TAG} && mkdir -p ${RESULTS_DIR} && \
    tar c ${QEMU_INSTALL_DIR} | xz -e9T0 > ${RESULTS_DIR}/${QEMU_INSTALL_DIR}.tar.xz && \
    cd ${RESULTS_DIR} && \
    sha256sum ${QEMU_INSTALL_DIR}.tar.xz > ${QEMU_INSTALL_DIR}.tar.xz.sha256
