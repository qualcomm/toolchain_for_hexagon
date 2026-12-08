#!/bin/sh

#  Copyright (c) 2026, Qualcomm Innovation Center, Inc. All rights reserved.
#  SPDX-License-Identifier: BSD-3-Clause

# Copy the DLLs that a Windows package imports, directly or indirectly, next to
# its executables.  An import that is neither found nor part of Windows is an
# error.
#
# usage: collect-dlls.sh <objdump> <package-dir> <dll-dir>...

set -eu

objdump=$1
package=$2
shift 2

is_windows_dll() {
	case $(echo "$1" | tr '[:upper:]' '[:lower:]') in
	api-ms-win-*.dll | advapi32.dll | iphlpapi.dll | kernel32.dll | \
	msvcrt.dll | ole32.dll | shell32.dll | user32.dll | winmm.dll | \
	ws2_32.dll) return 0 ;;
	esac
	return 1
}

find_dll() {
	name=$1
	shift
	for dir; do
		if [ -e "${dir}/${name}" ]; then
			echo "${dir}/${name}"
			return
		fi
	done
	return 1
}

copied=1
while [ "${copied}" -eq 1 ]; do
	copied=0
	headers=$(find "${package}" \( -name '*.exe' -o -name '*.dll' \) \
		-exec "${objdump}" -p {} +)
	for dll in $(echo "${headers}" | sed -n 's/.*DLL Name: //p' | sort -u); do
		if [ -e "${package}/${dll}" ] || is_windows_dll "${dll}"; then
			continue
		fi
		if ! path=$(find_dll "${dll}" "$@"); then
			echo "error: cannot find imported DLL ${dll}" >&2
			exit 1
		fi
		cp "${path}" "${package}/"
		copied=1
	done
done
