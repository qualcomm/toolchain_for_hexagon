#!/bin/bash

#  Copyright (c) 2021, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

STAMP=${1-$(date +"%Y_%b_%d")}
LLVM_TS_PER_TEST_TIMEOUT_SEC=$((10 * 60))
# Must match build-toolchain.sh's NATIVE_TRIPLE exactly, unless overridden
# (e.g. to test a CROSS_TRIPLES_PIC/DYLIB package instead of the native one).
NATIVE_TRIPLE="${NATIVE_TRIPLE:-$(uname -p)-$(lsb_release -is | tr '[:upper:]' '[:lower:]')-$(lsb_release -rs)}"

# For now let's limit the scope of this test suite

set -euo pipefail

test_llvm() {
	OPT_CMAKE=${1}
	if [[ ${OPT_CMAKE} == '' ]]; then
		OPT_FLAVOR='default'
		OPT_CMAKE_CMDLINE=""
	else
		OPT_FLAVOR=$(basename -- "${OPT_CMAKE}" .cmake)
		OPT_CMAKE_CMDLINE="-C ${OPT_CMAKE}"
	fi
	cd ${BASE}

	# Hexagon accepts -fenable-matrix in the frontend but has no supported
	# matrix extension backend.  Do not enable the target-inapplicable test.
	# Compiler paths are absolute in CMake's cache; discard prior releases.
	PATH=${TOOLCHAIN_BIN}:${PATH} \
		cmake --fresh -G Ninja \
		-DCMAKE_BUILD_TYPE=Release \
		${OPT_CMAKE_CMDLINE} \
		-DTEST_SUITE_CXX_ABI:STRING=libc++abi \
		-DTEST_SUITE_RUN_UNDER:STRING="${TOOLCHAIN_BIN}/qemu_wrapper.sh" \
		-DTEST_SUITE_USER_MODE_EMULATION:BOOL=ON \
		-DTEST_SUITE_RUN_BENCHMARKS:BOOL=ON \
		-DTEST_SUITE_LIT:FILEPATH="${BASE}/obj_llvm/bin/llvm-lit" \
		-DBENCHMARK_USE_LIBCXX:BOOL=ON \
		-DSMALL_PROBLEM_SIZE:BOOL=ON \
		-DCOMPILER_HAS_MATRIX_FLAG:BOOL=FALSE \
		-C ./hexagon-linux-cross.cmake \
		-B ./obj_test-suite_${OPT_FLAVOR} \
		-S ./llvm-test-suite || return $?

	cmake --build ./obj_test-suite_${OPT_FLAVOR} -- -v -k 0 || return $?
#	cmake --build ./obj_test-suite_${OPT_FLAVOR} -- -v check
	cd ./obj_test-suite_${OPT_FLAVOR}
	python3 ${BASE}/obj_llvm/bin/llvm-lit -v \
		--show-all \
		--show-pass \
		--show-skipped \
		--time-tests \
		--timeout=${LLVM_TS_PER_TEST_TIMEOUT_SEC} \
		-o ${RESULTS_DIR}/test_res_${OPT_FLAVOR}.json \
		MultiSource/Benchmarks/{mediabench,VersaBench,Trimaran,BitBench,Rodinia,Fhourstones*,FreeBench} \
		SingleSource/Benchmarks/{Linpack,Dhrystone,BenchmarkGame,Stanford} \
		SingleSource/Regression/C \
		SingleSource/UnitTests/Vector \
		External/SPEC \
		Bitcode/Regression
	llvm_result=${?}
	return "${llvm_result}"
}

test_qemu() {
	cd ${BASE}
	cd obj_qemu

	if [[ ${TEST_QEMU_HOST_CHECK:-1} -eq 1 ]]; then
		make check V=1 --keep-going || return $?
	fi
	PATH=${TOOLCHAIN_INSTALL}/${NATIVE_TRIPLE}/bin:$PATH \
		QEMU_LD_PREFIX=${HEX_TOOLS_TARGET_BASE} \
		make check-tcg TIMEOUT=180 CROSS_CC_GUEST=hexagon-unknown-linux-musl-clang V=1 --keep-going
	qemu_result=${?}
	return "${qemu_result}"
}

test_libc() {
	cd ${BASE}
	local output_dir="${BASE}/obj_test-libc_${ARTIFACT_TAG}"
	mkdir -p "${output_dir}"
	# libc-test does not track compiler/flag changes in its prerequisites.
	make -C libc-test B="${output_dir}" cleanall
	cd "${output_dir}"

	rm -f ../libc-test/config.mak
	cat ../libc-test/config.mak.def - <<EOF >> ../libc-test/config.mak
CFLAGS+=${MUSL_CFLAGS} -Wno-strict-prototypes
EOF

	PATH=${TOOLCHAIN_INSTALL}/${NATIVE_TRIPLE}/bin/:$PATH \
		CC=${TOOLCHAIN_BIN}/hexagon-unknown-linux-musl-clang \
		QEMU_LD_PREFIX=${HEX_TOOLS_TARGET_BASE} \
		make V=1 \
		--directory=../libc-test \
		B=${PWD} \
		CROSS_COMPILE=hexagon-unknown-linux-musl- \
		AR=llvm-ar \
		RANLIB=llvm-ranlib \
		RUN_WRAP=${TOOLCHAIN_BIN}/qemu_wrapper.sh
	libc_result=${?}
	cp ./REPORT ${RESULTS_DIR}/libc_test_REPORT
	head ./REPORT $(find ${PWD} -name '*.err' | sort) > ${RESULTS_DIR}/libc_test_failures_err.log
	if grep -Eq '^FAIL|error:|BUILDERROR' ./REPORT; then
		return 1
	fi
	return "${libc_result}"
}

TOOLCHAIN_INSTALL_REL=${TOOLCHAIN_INSTALL}
TOOLCHAIN_INSTALL=$(readlink -f ${TOOLCHAIN_INSTALL})
TOOLCHAIN_BIN=${TOOLCHAIN_INSTALL}/${NATIVE_TRIPLE}/bin
HEX_SYSROOT=${TOOLCHAIN_INSTALL}/${NATIVE_TRIPLE}/target/hexagon-unknown-linux-musl
HEX_TOOLS_TARGET_BASE=${HEX_SYSROOT}/usr
ROOT_INSTALL_REL=${ROOT_INSTALL}
#ROOTFS=$(readlink -f ${ROOT_INSTALL})
RESULTS_DIR=$(readlink -f ${ARTIFACT_BASE}/${ARTIFACT_TAG})


BASE=$(readlink -f ${PWD})

MUSL_CFLAGS="-G0 -O2 -mv68 -fno-builtin  --target=hexagon-unknown-linux-musl"

# Workaround, 'C()' macro results in switch over bool:
MUSL_CFLAGS="${MUSL_CFLAGS} -Wno-switch-bool"
# Workaround, this looks like a bug/incomplete feature in the
# hexagon compiler backend:
MUSL_CFLAGS="${MUSL_CFLAGS} -Wno-unsupported-floating-point-opt"

llvm_result=0
libc_result=0
qemu_result=0

set -x

if [[ ${TEST_TOOLCHAIN-0} -eq 1 ]]; then
	set +e
	if [[ ${TEST_LLVM:-1} -eq 1 ]]; then
		for opt in target-hexagon-v79-O2 O0 CodeSize MinSize O2; do
			cache=$(readlink -f llvm-test-suite/cmake/caches/${opt}.cmake)
			test_llvm "${cache}" 2>&1 | tee "${RESULTS_DIR}/llvm-test-suite_${opt}.log"
			status=${PIPESTATUS[0]}
			(( status == 0 )) || llvm_result=1
		done
		test_llvm '' 2>&1 | tee "${RESULTS_DIR}/llvm-test-suite_default.log"
		status=${PIPESTATUS[0]}
		(( status == 0 )) || llvm_result=1
	fi
	if [[ ${TEST_LIBC:-1} -eq 1 ]]; then
		test_libc 2>&1 | tee "${RESULTS_DIR}/libc_test_detail.log"
		libc_result=${PIPESTATUS[0]}
	fi
	if [[ ${TEST_QEMU:-1} -eq 1 ]]; then
		test_qemu 2>&1 | tee "${RESULTS_DIR}/qemu_test_check-tcg.log"
		qemu_result=${PIPESTATUS[0]}
	fi
	set -e
fi

printf 'llvm: %s\nlibc: %s\nqemu: %s\n' "${llvm_result}" "${libc_result}" "${qemu_result}"
exit $((llvm_result != 0 || libc_result != 0 || qemu_result != 0))
