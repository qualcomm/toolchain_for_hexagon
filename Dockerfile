
FROM ubuntu:22.04

ENV HOST_CLANG_VER 14
ENV PATH="/opt/zig-linux-x86_64-0.11.0:$PATH"

# Install common build utilities
RUN apt update && \
    DEBIAN_FRONTEND=noninteractive apt install -yy \
	apt-transport-https ca-certificates \
        eatmydata software-properties-common wget gpgv2 unzip lsb-release && \
    DEBIAN_FRONTEND=noninteractive eatmydata \
	wget --quiet https://ziglang.org/download/0.11.0/zig-linux-x86_64-0.11.0.tar.xz && \
	tar xf ./zig-linux-x86_64-0.11.0.tar.xz --directory /opt && \
    DEBIAN_FRONTEND=noninteractive eatmydata apt update && \
    DEBIAN_FRONTEND=noninteractive eatmydata \
    apt install -y --no-install-recommends \
        bison \
        cmake \
        flex \
        rsync \
        wget \
	build-essential \
	python3 \
	python3-venv \
	python3-distutils \
	clang-${HOST_CLANG_VER} \
	lld-${HOST_CLANG_VER} \
	libc++-${HOST_CLANG_VER}-dev \
	libc++abi-${HOST_CLANG_VER}-dev \
	python3-pip \
	curl \
	xz-utils \
	zstd \
	ca-certificates \
	ccache \
	git \
	software-properties-common \
        bc \
        ninja-build \
	cpio \
	python3-psutil \
	libncurses5 \
	unzip && \
    update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-${HOST_CLANG_VER} 100 && \
    update-alternatives --install /usr/bin/clang clang /usr/bin/clang-${HOST_CLANG_VER} 100 && \
    DEBIAN_FRONTEND=noninteractive eatmydata apt install -y --no-install-recommends llvm-${HOST_CLANG_VER} && \
    update-alternatives --install /usr/bin/python python /usr/bin/python3 100

# Install Python packages that are not available in Ubuntu repos
# Keep the Ubuntu 22.04 binary compatibility baseline while providing QEMU's
# newer Python requirement in an isolated environment.
RUN add-apt-repository -y ppa:deadsnakes/ppa && apt update && \
    DEBIAN_FRONTEND=noninteractive eatmydata apt install -y --no-install-recommends python3.12 python3.12-venv && \
    python3.12 -m venv /opt/build-python && /opt/build-python/bin/pip install tomli tomli-w meson psutil

RUN cat /etc/apt/sources.list | sed "s/^deb\ /deb-src /" >> /etc/apt/sources.list

RUN apt update && \
    DEBIAN_FRONTEND=noninteractive eatmydata \
    apt build-dep -yy --arch-only qemu clang python3

ENV QEMU_PYTHON=/opt/build-python/bin/python3
ENV PATH="/opt/build-python/bin:$PATH"

# From env.sh
ARG QEMU_REPO=https://github.com/qualcomm/qemu
ARG QEMU_REF=hexagon-sysemu-09-dec-2026
ARG HEXAGON_SDK_URL=https://softwarecenter.qualcomm.com/api/download/software/sdks/Hexagon_SDK/Linux/Debian/6.6.0.0/Hexagon_SDK_Linux.zip

ARG ARTIFACT_BASE
ARG ARTIFACT_TAG

ENV VER 23.1.6
ENV TOOLCHAIN_INSTALL /usr/local/clang+llvm-${VER}-cross-hexagon-unknown-linux-musl/
ENV ROOT_INSTALL /usr/local/hexagon-unknown-linux-musl-rootfs
ENV MAKE_TARBALLS 1

ENV LLVM_SRC_URL https://github.com/llvm/llvm-project/archive/refs/tags/llvmorg-${VER}.tar.gz
ENV ELD_SRC_URL https://github.com/qualcomm/eld/archive/refs/tags/release/23.1.5.1.tar.gz
ENV LLVM_TESTS_SRC_URL https://github.com/llvm/llvm-test-suite/archive/refs/tags/llvmorg-${VER}.tar.gz
ENV MUSL_SRC_URL https://github.com/quic/musl/archive/hexagon-v1.2.6-oct-2026.tar.gz
ENV LINUX_SRC_URL https://git.kernel.org/pub/scm/linux/kernel/git/bcain/linux.git/snapshot/linux-bcain-hexagon-dec06-2026.tar.gz
ENV BUSYBOX_SRC_URL https://busybox.net/downloads/busybox-1.36.1.tar.bz2
ENV PICOLIBC_SRC_URL https://github.com/picolibc/picolibc/releases/download/1.8.12/picolibc-1.8.12.tar.xz
ENV BUILDROOT_SRC_URL https://github.com/quic/buildroot/archive/hexagon-2026.12.09.tar.gz

ADD patches /root/hexagon-toolchain/patches
ADD test-suite-patches /root/hexagon-toolchain/test-suite-patches
ADD get-src-tarballs.sh /root/hexagon-toolchain/get-src-tarballs.sh
ADD *.cmake /root/hexagon-toolchain/
ADD cmake/caches /root/hexagon-toolchain/cmake/caches/
ADD hexagon-unknown-none-elf.cfg /root/hexagon-toolchain/
RUN cd /root/hexagon-toolchain && ./get-src-tarballs.sh ${PWD} ${TOOLCHAIN_INSTALL}/manifest

# H2 is built with Qualcomm's SDK, not with the LLVM toolchain built below.
RUN wget --progress=dot:giga -O /tmp/Hexagon_SDK_Linux.zip "${HEXAGON_SDK_URL}" && \
    mkdir -p /opt/Hexagon_SDK && \
    unzip -q /tmp/Hexagon_SDK_Linux.zip -d /opt/Hexagon_SDK && \
    rm /tmp/Hexagon_SDK_Linux.zip
ADD build-hexagon-hypervisor.sh /root/hexagon-toolchain/
RUN cd /root/hexagon-toolchain && ./build-hexagon-hypervisor.sh

ADD test_init/test_init.c test_init/Makefile /root/hexagon-toolchain/test_init/

ENV IN_CONTAINER 1

ENV CROSS_TRIPLES ""
# Static+PIC, not dylib: LLVM/Clang built via zig cc in dylib mode (two
# separate shared libs, libLLVM.so + libclang-cpp.so) statically embeds
# zig's own libc++ into each .so independently. LLVM's build applies
# -fvisibility-inlines-hidden project-wide, which hides the out-of-line
# instantiation of libc++'s std::generic_category() (an inline Meyer's
# singleton) in each .so — so the two DSOs end up with distinct, unreachable
# copies of that singleton at different addresses. HeaderSearch compares
# std::error_code categories by pointer identity when deciding whether a
# missing header means "try the next -I directory" vs. a hard error, so a
# clang built this way silently stops searching after the first -I
# directory that doesn't have the header (see issue #70 for the original,
# still-unresolved-by-#71 diagnosis). Building fully static (no dylib
# split) avoids the cross-DSO boundary entirely, matching the native host
# build, which has never hit this. See ./toolchain_collision.md.
ENV CROSS_TRIPLES_PIC "x86_64-linux-gnu aarch64-linux-gnu"
# Windows/macOS zig cross-builds disabled: LLVMSupport.a missing platform
# implementations causes link failures (llvm-config.exe, llvm-ar.exe, etc.)
ENV CROSS_TRIPLES_DYLIB ""
ADD build-toolchain.sh tar-strip-symlink-modes.py /root/hexagon-toolchain/
ADD build-h2-sysroot.sh hexagon-unknown-h2-elf.cfg hexagon-h2.ld /root/hexagon-toolchain/
ADD test_h2 /root/hexagon-toolchain/test_h2/
RUN cd /root/hexagon-toolchain && ./build-toolchain.sh ${ARTIFACT_TAG}

ADD build-buildroot.sh /root/hexagon-toolchain/build-buildroot.sh
RUN echo 'remoteencoding = UTF-8' >> ~/.wgetrc
RUN cd /root/hexagon-toolchain && ./build-buildroot.sh

ARG TEST_TOOLCHAIN=1

ADD test-toolchain.sh /root/hexagon-toolchain/test-toolchain.sh
RUN cd /root/hexagon-toolchain && ./test-toolchain.sh
