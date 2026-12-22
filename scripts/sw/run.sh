#!/usr/bin/env bash

# -----------------------------------------------------------------------------
# Author: Simone Machetti
# SPDX-License-Identifier: Apache-2.0
# -----------------------------------------------------------------------------

set -euo pipefail

PROJ="${REPO_HOME}/projects/${SEL_PROJECT}"
SRC="${PROJ}/sw/${SEL_SW_DIR}"
OUT="${PROJ}/sim/${SEL_OUT_DIR}/sw"

if [ ! -d "${SRC}" ]; then
    echo "Error: no folder ${SRC} (set SW_DIR)." >&2
    exit 1
fi

mkdir -p "${OUT}"

sources() {
    find "$1" -maxdepth 1 \( -name "*.c" -o -name "*.S" \) | sort
}

build() {
    local name="$1" lib_flags="$2" link_script="$3" src_dir="$4"
    shift 4

    local inc_flags=(-I"${PROJ}/sw/system" -I"${PROJ}/sw/drivers" -I"${src_dir}" "${inc_extra[@]}")

    "${SEL_SW_PREFIX}gcc" -E -P -x c "${inc_flags[@]}" "${link_script}" -o "${OUT}/${name}.ld"

    "${SEL_SW_PREFIX}gcc" \
        -march="${SEL_MARCH}" \
        -mabi="${SEL_MABI}" \
        ${SEL_SW_CFLAGS} \
        ${lib_flags} \
        -static \
        -ffunction-sections \
        -fdata-sections \
        -Wl,--gc-sections \
        -Wl,--no-warn-rwx-segments \
        "${inc_flags[@]}" \
        -T "${OUT}/${name}.ld" \
        "$@" \
        -o "${OUT}/${name}.elf"

    "${SEL_SW_PREFIX}objdump" -d "${OUT}/${name}.elf" > "${OUT}/${name}.dump"
}

inc_extra=()
if [ "${SEL_SW_INCLUDES}" != "none" ]; then
    for dir in ${SEL_SW_INCLUDES}; do
        inc_extra+=(-I"${PROJ}/sw/${dir}")
    done
fi

mapfile -t src_files < <(sources "${PROJ}/sw/system")
if [ -d "${PROJ}/sw/drivers" ]; then
    mapfile -t -O "${#src_files[@]}" src_files < <(sources "${PROJ}/sw/drivers")
fi
if [ "${SEL_SW}" = "none" ]; then
    mapfile -t -O "${#src_files[@]}" src_files < <(sources "${SRC}")
else
    for file in ${SEL_SW}; do
        src_file="$(find "${SRC}" -maxdepth 1 \( -name "${file}.c" -o -name "${file}.S" \))"
        if [ -z "${src_file}" ]; then
            echo "Error: no source file ${file} in ${SRC} (set SW)." >&2
            exit 1
        fi
        src_files+=("${src_file}")
    done
fi

build "${SEL_SW_NAME}" "-nostartfiles --specs=nano.specs" "${PROJ}/sw/system/link.ld" "${SRC}" "${src_files[@]}"

if [ -d "${PROJ}/sw/boot_rom" ]; then
    inc_extra=()
    mapfile -t rom_files < <(sources "${PROJ}/sw/boot_rom")
    build boot_rom "-nostdlib" "${PROJ}/sw/boot_rom/link.ld" "${PROJ}/sw/boot_rom" "${rom_files[@]}"
fi
