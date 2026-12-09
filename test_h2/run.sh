#!/usr/bin/env bash

#  Copyright (c) 2026, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

# Build the test programs for the H2 sysroot and run each one under booter.
#
#   TOOLCHAIN_DIR  installed toolchain (the directory holding bin/)
#   BOOTER_DIR     holds booter_v68, booter_v73 and booter_v81; without it the
#                  programs are only linked
#
# Usage: run.sh [v68 v73 v81 ...]

set -euo pipefail

: "${TOOLCHAIN_DIR:?TOOLCHAIN_DIR must name the installed toolchain}"
TOOLCHAIN_BIN=$(realpath "${TOOLCHAIN_DIR}/bin")
QEMU=${QEMU:-${TOOLCHAIN_BIN}/qemu-system-hexagon}
TEST_DIR=$(dirname "$(realpath "${BASH_SOURCE[0]}")")

out=$(mktemp -d)
trap 'rm -rf "${out}"' EXIT
cd "${out}"

for archver in "${@:-v68}"
do
	"${TOOLCHAIN_BIN}/clang" --target=hexagon-h2-elf "-m${archver}" -O2 \
		-Wall -Werror "${TEST_DIR}/hello.c" -o "hello-c-${archver}"
	# H2 has no chdir(), which libc++'s std::filesystem object refers to
	"${TOOLCHAIN_BIN}/clang++" --target=hexagon-h2-elf "-m${archver}" -O2 \
		-Wall -Werror -Wl,--gc-sections "${TEST_DIR}/hello.cpp" \
		-o "hello-cxx-${archver}"

	[[ -n ${BOOTER_DIR-} ]] || continue
	booter=$(realpath "${BOOTER_DIR}")/booter_${archver}
	[[ -e ${booter} ]] || continue

	for prog in "hello-c-${archver}" "hello-cxx-${archver}"
	do
		args=arg=booter,arg=${prog}
		[[ ${prog} == hello-c-* ]] && args+=,arg=one,arg=two
		if ! timeout 300 "${QEMU}" -M virt -cpu "${archver}" -display none \
				-monitor none -serial none -kernel "${booter}" \
				-semihosting-config "enable=on,target=native,${args}" \
				> "${prog}.log" 2>&1 \
				|| ! grep -q '^PASS ' "${prog}.log"; then
			echo "FAIL ${prog}" >&2
			tail -n 40 "${prog}.log" >&2
			exit 1
		fi
		grep '^SKIP ' "${prog}.log" || true
		echo "PASS ${prog}"
	done
done
