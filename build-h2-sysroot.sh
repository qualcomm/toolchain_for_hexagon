#!/usr/bin/env bash

#  Copyright (c) 2026, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

# Build the sysroot for programs that run under the H2 hypervisor's booter,
# target/picolibc/hexagon-unknown-h2-elf: picolibc, the H2 guest libraries,
# libunwind, libc++abi and libc++, all built with the toolchain it is
# installed into.
#
#   TOOLCHAIN_DIR  installed toolchain (the directory holding bin/)
#   SRC_DIR        holds llvm-project/, picolibc/ and hexagon-hypervisor/
#   BUILD_DIR      scratch space for the build trees

set -euo pipefail

: "${TOOLCHAIN_DIR:?TOOLCHAIN_DIR must name the installed toolchain}"
: "${SRC_DIR:?SRC_DIR must name the source checkouts}"
BUILD_DIR=$(realpath -m "${BUILD_DIR:-${SRC_DIR}/obj_h2}")
HEX_ARCH_VERSIONS=${HEX_ARCH_VERSIONS:-"v68 v69 v71 v73 v75 v79 v81"}

SCRIPT_DIR=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
TOOLCHAIN_BIN=$(realpath "${TOOLCHAIN_DIR}/bin")
SYSROOT=${TOOLCHAIN_BIN%/bin}/target/picolibc/hexagon-unknown-h2-elf
TRIPLE=hexagon-unknown-h2-elf

# H2 builds one library set per base architecture; this is the same mapping as
# the `override ARCHV` rules in its scripts/Makefile.inc.config.
h2_base_for_arch() {
	case ${1} in
		v68|v69|v71) echo 68 ;;
		v73|v75|v77|v79) echo 73 ;;
		*) echo 81 ;;
	esac
}

H2_BASES=$(for v in ${HEX_ARCH_VERSIONS}; do h2_base_for_arch "${v}"; done | sort -u)

install_driver_files() {
	install -D -m 0644 "${SCRIPT_DIR}/hexagon-h2.ld" "${SYSROOT}/lib/h2.ld"
	install -m 0644 "${SCRIPT_DIR}/hexagon-unknown-h2-elf.cfg" "${TOOLCHAIN_BIN}/"
	# clang finds its config file by target triple, and hexagon-h2-clang and
	# hexagon-unknown-h2-clang target hexagon-unknown-h2, without the -elf.
	ln -sf hexagon-unknown-h2-elf.cfg "${TOOLCHAIN_BIN}/hexagon-unknown-h2.cfg"
}

build_picolibc_h2() {
	local resource_dir archver libdir
	resource_dir=$("${TOOLCHAIN_BIN}/clang" --print-resource-dir)

	for archver in ${HEX_ARCH_VERSIONS}
	do
		echo "=== Building picolibc (h2) for ${archver} ==="
		cat > "${BUILD_DIR}/picolibc-${archver}.txt" <<CROSSEOF
[binaries]
c = ['${TOOLCHAIN_BIN}/clang', '--no-default-config', '--target=${TRIPLE}', '-m${archver}', '-fno-pic', '-fno-PIE', '-static', '-nostdlib', '-fuse-init-array', '-G0']
c_ld = '${TOOLCHAIN_BIN}/ld.lld'
ar = '${TOOLCHAIN_BIN}/llvm-ar'
as = '${TOOLCHAIN_BIN}/clang'
nm = '${TOOLCHAIN_BIN}/llvm-nm'
strip = '${TOOLCHAIN_BIN}/llvm-strip'
objcopy = '${TOOLCHAIN_BIN}/llvm-objcopy'

[host_machine]
system = 'none'
cpu_family = 'hexagon'
cpu = 'hexagon'
endian = 'little'

[properties]
skip_sanity_check = true
needs_exe_wrapper = true
CROSSEOF

		libdir=${SYSROOT}/lib/${archver}-G0
		mkdir -p "${libdir}"
		# The builtins are the same code for both bare-metal triples.
		ln -sf --relative \
			"${resource_dir}/lib/hexagon-unknown-none-elf/libclang_rt.builtins.a" \
			"${libdir}/libclang_rt.builtins.a"

		meson setup \
			--cross-file "${BUILD_DIR}/picolibc-${archver}.txt" \
			-Dprefix="${SYSROOT}" \
			-Dlibdir="lib/${archver}-G0" \
			-Dincludedir=include \
			-Dspecsdir=none \
			-Dtests=false \
			-Dmultilib=false \
			-Dposix-console=true \
			-Dstdio-locking=true \
			-Dsysroot-install=false \
			"${BUILD_DIR}/picolibc-${archver}" \
			"${SRC_DIR}/picolibc"
		ninja -C "${BUILD_DIR}/picolibc-${archver}"
		DESTDIR= ninja -C "${BUILD_DIR}/picolibc-${archver}" install
	done
}

build_h2_libs() {
	local base archver src dest

	# Only kernel/ (for the generated asm_offsets.h) and libs/: H2's top-level
	# build also links the booter image, which is not part of a sysroot.  The
	# sub-makefiles expect the variables exported by these includes.
	cat > "${BUILD_DIR}/h2-sysroot.mk" <<'H2MKEOF'
export H2DIR := $(CURDIR)
include $(H2DIR)/scripts/Makefile.inc.config
include $(H2DIR)/scripts/Makefile.inc.opensource
include $(H2DIR)/scripts/Makefile.inc.version
include $(H2DIR)/scripts/Makefile.inc.tools

.PHONY: sysroot
sysroot:
	$(MAKE) -C kernel ARCHV=$(ARCHV) install
	$(MAKE) -C libs ARCHV=$(ARCHV) install
H2MKEOF

	for base in ${H2_BASES}
	do
		echo "=== Building H2 libraries for v${base} ==="
		# QURT_LIB and _HDR_TREE_DIRS leave the QuRT compatibility layer out.
		# -Wno-error=inline-asm: H2 writes "if !p0 jump", which LLVM accepts
		# with a diagnostic and encodes identically.
		PATH=${TOOLCHAIN_BIN}:${PATH} \
			make -j"$(nproc)" -C "${SRC_DIR}/hexagon-hypervisor" \
			-f "${BUILD_DIR}/h2-sysroot.mk" sysroot \
			ARCHV="${base}" \
			TARGET=opt \
			INSTALLPATH="${BUILD_DIR}/h2-v${base}/install" \
			PICOLIBC=1 \
			USE_PKW=0 \
			QURT_LIB= \
			_HDR_TREE_DIRS=syscall/angel/include \
			H2K_EXTRA_CFLAGS=-Wno-error=inline-asm \
			H2_EXTRA_CFLAGS=-Wno-error=inline-asm
	done

	for archver in ${HEX_ARCH_VERSIONS}
	do
		src=${BUILD_DIR}/h2-v$(h2_base_for_arch "${archver}")/install/lib
		dest=${SYSROOT}/lib/${archver}-G0
		install -m 0644 "${src}/libh2.a" "${src}/libsyscall_wrapper.a" "${dest}/"
		# The driver links libsyscall_wrapper.a ahead of libc.a, so carrying
		# H2's lock implementation there needs no extra driver library.
		"${TOOLCHAIN_BIN}/llvm-ar" qLs "${dest}/libsyscall_wrapper.a" \
			"${src}/liblocks.a"
	done

	src=${BUILD_DIR}/h2-v${H2_BASES##*$'\n'}/install/include
	cp -a "${src}/." "${SYSROOT}/include/"
}

build_cxx_runtimes() {
	local base archver obj prefix

	for base in ${H2_BASES}
	do
		echo "=== Building C++ runtimes (h2) for v${base} ==="
		obj=${BUILD_DIR}/runtimes-v${base}
		prefix=${BUILD_DIR}/runtimes-v${base}-install
		cmake -G Ninja \
			-DCMAKE_BUILD_TYPE=Release \
			-DCMAKE_SYSTEM_NAME=Generic \
			-DCMAKE_SYSTEM_PROCESSOR=hexagon \
			-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
			-DCMAKE_C_COMPILER="${TOOLCHAIN_BIN}/clang" \
			-DCMAKE_CXX_COMPILER="${TOOLCHAIN_BIN}/clang++" \
			-DCMAKE_ASM_COMPILER="${TOOLCHAIN_BIN}/clang" \
			-DCMAKE_AR="${TOOLCHAIN_BIN}/llvm-ar" \
			-DCMAKE_RANLIB="${TOOLCHAIN_BIN}/llvm-ranlib" \
			-DCMAKE_C_COMPILER_TARGET="${TRIPLE}" \
			-DCMAKE_CXX_COMPILER_TARGET="${TRIPLE}" \
			-DCMAKE_ASM_COMPILER_TARGET="${TRIPLE}" \
			-DCMAKE_C_FLAGS="-mv${base}" \
			-DCMAKE_CXX_FLAGS="-mv${base} -D_GNU_SOURCE" \
			-DCMAKE_ASM_FLAGS="-mv${base}" \
			-DCMAKE_INSTALL_PREFIX="${prefix}" \
			-DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi;libunwind" \
			-DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF \
			-DRUNTIMES_USE_LIBC=picolibc \
			-DLIBUNWIND_IS_BAREMETAL=ON \
			-DLIBUNWIND_ENABLE_SHARED=OFF \
			-DLIBUNWIND_ENABLE_THREADS=ON \
			-DLIBUNWIND_USE_COMPILER_RT=ON \
			-DLIBCXXABI_BAREMETAL=ON \
			-DLIBCXXABI_ENABLE_SHARED=OFF \
			-DLIBCXXABI_ENABLE_THREADS=ON \
			-DLIBCXXABI_HAS_CXA_THREAD_ATEXIT_IMPL=OFF \
			-DLIBCXXABI_HAS_PTHREAD_API=ON \
			-DLIBCXXABI_USE_LLVM_UNWINDER=ON \
			-DLIBCXXABI_USE_COMPILER_RT=ON \
			-DLIBCXX_CXX_ABI=libcxxabi \
			-DLIBCXX_ENABLE_SHARED=OFF \
			-DLIBCXX_ENABLE_THREADS=ON \
			-DLIBCXX_HAS_PTHREAD_API=ON \
			-DLIBCXX_USE_COMPILER_RT=ON \
			-DLIBCXX_ENABLE_FILESYSTEM=ON \
			-DLIBCXX_ENABLE_RANDOM_DEVICE=OFF \
			-DLIBCXX_ENABLE_TIME_ZONE_DATABASE=OFF \
			-DLIBCXX_INCLUDE_BENCHMARKS=OFF \
			-S "${SRC_DIR}/llvm-project/runtimes" \
			-B "${obj}"
		ninja -C "${obj}" install
	done

	for archver in ${HEX_ARCH_VERSIONS}
	do
		prefix=${BUILD_DIR}/runtimes-v$(h2_base_for_arch "${archver}")-install
		install -m 0644 "${prefix}"/lib/*.a "${SYSROOT}/lib/${archver}-G0/"
	done

	prefix=${BUILD_DIR}/runtimes-v${H2_BASES##*$'\n'}-install
	mkdir -p "${SYSROOT}/include/c++"
	cp -a "${prefix}/include/c++/." "${SYSROOT}/include/c++/"
	install -m 0644 "${prefix}"/include/*.h "${SYSROOT}/include/"
}

# ld.lld cannot link these programs: they are loaded at 0x02000000, out of
# branch range of the undefined weak functions that ld.eld redirects to a stub.
if [[ ! -x ${TOOLCHAIN_BIN}/ld.eld ]]; then
	echo "error: the H2 sysroot needs ${TOOLCHAIN_BIN}/ld.eld" >&2
	exit 1
fi

rm -rf "${BUILD_DIR}" "${SYSROOT}"
mkdir -p "${BUILD_DIR}"

install_driver_files
build_picolibc_h2
build_h2_libs
build_cxx_runtimes
