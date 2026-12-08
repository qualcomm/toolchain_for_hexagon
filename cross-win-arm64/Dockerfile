FROM hexagon:latest AS toolchain

FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && \
    apt-get install -y software-properties-common && \
    add-apt-repository -y ppa:deadsnakes/ppa && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
        bison build-essential ca-certificates flex git libglib2.0-dev make \
        ninja-build pkg-config python3.12 python3.12-venv wget xz-utils zstd

ARG LLVM_MINGW_VER=20261202
ARG LLVM_MINGW_SHA256=a6e2251b0e80035795726afe6b8f5be7c095826ff28434188ce18c4b82f0802b

RUN name=llvm-mingw-${LLVM_MINGW_VER}-ucrt-ubuntu-22.04-x86_64 && \
    wget -q https://github.com/mstorsjo/llvm-mingw/releases/download/${LLVM_MINGW_VER}/${name}.tar.xz && \
    echo "${LLVM_MINGW_SHA256}  ${name}.tar.xz" | sha256sum -c && \
    mkdir /opt/llvm-mingw && \
    tar xf ${name}.tar.xz -C /opt/llvm-mingw --strip-components=1 --no-same-owner && \
    rm ${name}.tar.xz

# Windows ARM64 libs, extracted to /clangarm64
RUN cd / && \
    printf '%s  mingw-w64-clang-aarch64-%s-any.pkg.tar.zst\n' \
        dd22aa8873ae51755f281ad8187cc13b2651c1b8766b710ea6409df0347ab88c dtc-1.8.1-2 \
        b5364a7c78cc4b73273a4a28e07e3c6d9cc8ec0ce269527409d944ab1c8f5a70 gettext-runtime-1.0-1 \
        f702b15f318221cb42dfebd0510155fd9a6b64056cc9ae875f00bdf08b54c6f6 glib2-2.90.2-1 \
        71091b7681d3e94820422793a8c23b612d52b1a858615d95acbb389cd3dd7206 libiconv-1.19.1-1 \
        e9e003dc86d423c9440b1b78c96fc4f9670bc90f0a3d13ff288a41fc00e155c7 libslirp-4.9.8-1 \
        aaf8c4ade10e86f702cf3e5844363826ebb4c548bef83529b40053cbc119c6c1 pcre2-10.49-2 \
        c9bf9c5ab01e23a3bf775703be86fc70142431433ce286b06b50956a2b1af9b8 pixman-0.46.4-3 \
        ff28742649461c300f8817cc106252ad817aab9611f391c8112ba73f30dafa70 zlib-1.4-2 \
        > msys2.sha256 && \
    for pkg in $(awk '{print $2}' msys2.sha256); do \
        wget -q https://repo.msys2.org/mingw/clangarm64/${pkg} || exit 1; \
    done && \
    sha256sum -c msys2.sha256 && \
    for pkg in $(awk '{print $2}' msys2.sha256); do \
        tar xf ${pkg} --exclude='.*' --no-same-owner && rm ${pkg} || exit 1; \
    done && \
    rm msys2.sha256

# QEMU also runs build-time tools that need the native glib, so the Windows
# search path must apply to the cross pkg-config alone.
RUN printf '#!/bin/sh\nPKG_CONFIG_LIBDIR=/clangarm64/lib/pkgconfig:/clangarm64/share/pkgconfig exec pkg-config "$@"\n' \
        > /usr/local/bin/aarch64-w64-mingw32-pkg-config && \
    chmod +x /usr/local/bin/aarch64-w64-mingw32-pkg-config

ENV PATH="/opt/llvm-mingw/bin:${PATH}"

ARG ARTIFACT_BASE
ARG ARTIFACT_TAG

ARG QEMU_INSTALL_DIR=qemu-hexagon-aarch64-win
ARG QEMU_SRC_DIR=/root/qemu

COPY --from=toolchain /root/hexagon-toolchain/qemu ${QEMU_SRC_DIR}
COPY cross-win/collect-dlls.sh /usr/local/bin/
COPY --from=toolchain \
    /usr/local/hexagon-artifacts/${ARTIFACT_TAG}/hexagon-hypervisor /root/h2
# libfdt ships no pkg-config file, hence the extra search paths.
RUN mkdir -p ${QEMU_SRC_DIR}/build && cd ${QEMU_SRC_DIR}/build && \
    ../configure --without-default-features --disable-capstone \
                 --disable-guest-agent --disable-containers \
                 --enable-fdt=system \
                 --enable-pixman \
                 --enable-plugins \
                 --enable-slirp \
                 --cross-prefix=aarch64-w64-mingw32- \
                 --extra-cflags=-I/clangarm64/include \
                 --extra-ldflags=-L/clangarm64/lib \
                 --python=/usr/bin/python3.12 \
                 --target-list=hexagon-softmmu \
                 --prefix=${QEMU_SRC_DIR}/build/${QEMU_INSTALL_DIR} && \
    make -j$(nproc) && make install && \
    install -m 0644 -t ${QEMU_INSTALL_DIR}/share /root/h2/hexagon_loadlinux_* && \
    collect-dlls.sh llvm-objdump ${QEMU_INSTALL_DIR} \
        /clangarm64/bin /opt/llvm-mingw/aarch64-w64-mingw32/bin && \
    RESULTS_DIR=${ARTIFACT_BASE}/${ARTIFACT_TAG} && mkdir -p ${RESULTS_DIR} && \
    tar c ${QEMU_INSTALL_DIR} | xz -e9T0 > ${RESULTS_DIR}/${QEMU_INSTALL_DIR}.tar.xz && \
    cd ${RESULTS_DIR} && \
    sha256sum ${QEMU_INSTALL_DIR}.tar.xz > ${QEMU_INSTALL_DIR}.tar.xz.sha256
