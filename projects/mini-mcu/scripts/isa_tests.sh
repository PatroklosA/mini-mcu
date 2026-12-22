#!/usr/bin/env bash

# -----------------------------------------------------------------------------
# Author: Simone Machetti
# SPDX-License-Identifier: Apache-2.0
#
# Description:
#   Runs the RISC-V ISA tests (sw/vendor/riscv_tests) on top_mini_mcu, for the
#   configurations of the core given as arguments, or for all eight without
#   arguments:
#
#     rv32_single  rv32_single_fpu  rv32_dual  rv32_dual_fpu
#     rv64_single  rv64_single_fpu  rv64_dual  rv64_dual_fpu
#
#   For each configuration the simulator is built once (make sim-build), then
#   every test of the groups that apply is built and run on it (make sim-run).
#   The configurations are built one after the other and tested in parallel.
#   A configuration writes to sim/isa_<configuration>/: one log per test in
#   output/isa/ and the list of results in output/isa.log. The script ends with
#   a table of the tests passed over the tests run, per configuration and
#   group, and with the list of the failed tests; its exit code is 1 when a
#   test failed.
#
#   Groups: ui (base integer), um (multiply and divide), ua (atomics), uc
#   (compressed), uzba, uzbb, uzbc and uzbs (bit manipulation), mi (machine
#   mode) and, with the FPU, uf (single precision) and at 64 bits ud (double
#   precision). Every test that is vendored is run: those the core cannot run
#   are left out of the vendoring manifest.
#
#   With COMPARE=1 the simulator is built with the trace (RVFI_ENABLE) and the
#   trace of every test that passes is compared with the one of Spike
#   (trace_compare.py); a test whose trace differs counts as failed. The tests
#   of NO_COMPARE are not compared: their result depends on something Spike
#   models differently.
#
#   DEFINES="KEY=VAL ..." adds defines to the build of every simulator, for
#   example DMA=1 to run the tests on the system with the DMA.
# -----------------------------------------------------------------------------

set -euo pipefail

PROJECT="mini-mcu"
TOP_LEVEL="top_mini_mcu"
ISA="vendor/riscv_tests/isa"
INCLUDES="vendor/riscv_test_env/mini_mcu ${ISA}/macros/scalar"
SIM="${REPO_HOME}/projects/${PROJECT}/sim"
GROUPS_ALL="ui um ua uc uzba uzbb uzbc uzbs mi uf ud"
MAX_CYCLES=200000
COMPARE="${COMPARE:-0}"
EXTRA_DEFINES="${DEFINES:-}"
NO_COMPARE="ua/lrsc mi/ma_addr mi/ma_fetch mi/mcsr"

rvfi=""
if [ "${COMPARE}" = "1" ]; then rvfi="RVFI_ENABLE=1"; fi

configs=("$@")
if [ "${#configs[@]}" -eq 0 ]; then
    configs=(rv32_single rv32_single_fpu rv32_dual rv32_dual_fpu rv64_single rv64_single_fpu rv64_dual rv64_dual_fpu)
fi

settings() {
    xlen="${1:2:2}"
    dual=0
    fpu=0
    ext="imac"
    groups="ui um ua uc uzba uzbb uzbc uzbs mi"
    if [ "${xlen}" = "32" ]; then mabi="ilp32"; else mabi="lp64"; fi
    if [[ "$1" == *dual* ]]; then dual=1; fi
    if [[ "$1" == *fpu* ]]; then
        fpu=1
        if [ "${xlen}" = "32" ]; then ext="imafc"; mabi="ilp32f"; groups+=" uf"; fi
        if [ "${xlen}" = "64" ]; then ext="imafdc"; mabi="lp64d"; groups+=" uf ud"; fi
    fi
    march="rv${xlen}${ext}_zicsr_zifencei_zba_zbb_zbc_zbs"
}

run_tests() {
    local out="isa_$1" group file name test log
    settings "$1"
    mkdir -p "${SIM}/${out}/output/isa"
    : > "${SIM}/${out}/output/isa.log"
    for group in ${groups}; do
        for file in "${REPO_HOME}/projects/${PROJECT}/sw/${ISA}/rv${xlen}${group}"/*.S; do
            name="$(basename "${file}" .S)"
            test="rv${xlen}${group}/${name}"
            log="${SIM}/${out}/output/isa/rv${xlen}${group}_${name}.log"
            if make -C "${REPO_HOME}" sim-run PROJECT="${PROJECT}" OUT_DIR="${out}" \
                SW_DIR="${ISA}/rv${xlen}${group}" SW="${name}" SW_INCLUDES="${INCLUDES}" \
                MARCH="${march}" MABI="${mabi}" > "${log}" 2>&1; then
                if [ "${COMPARE}" != "1" ] || [[ " ${NO_COMPARE} " == *" ${group}/${name} "* ]]; then
                    echo "${test} PASSED" >> "${SIM}/${out}/output/isa.log"
                elif "${REPO_HOME}/projects/${PROJECT}/scripts/trace_compare.py" "${SIM}/${out}/sw/${name}.elf" \
                    "${SIM}/${out}/output/trace.log" "${march}_zicntr_zihpm" >> "${log}" 2>&1; then
                    echo "${test} PASSED (trace matches)" >> "${SIM}/${out}/output/isa.log"
                else
                    echo "${test} FAILED (trace differs)" >> "${SIM}/${out}/output/isa.log"
                fi
            else
                echo "${test} FAILED ($(grep -o "exit code [0-9]*\|did not end" "${log}" | head -1))" >> "${SIM}/${out}/output/isa.log"
            fi
        done
    done
}

for config in "${configs[@]}"; do
    settings "${config}"
    echo "Building ${config}..."
    make -C "${REPO_HOME}" sim-build PROJECT="${PROJECT}" TOP_LEVEL="${TOP_LEVEL}" OUT_DIR="isa_${config}" \
        DEFINES="XLEN=${xlen} DUAL_ISSUE=${dual} FPU=${fpu} CVXIF=0 ${rvfi} ${EXTRA_DEFINES}" PARAMS="MAX_CYCLES=${MAX_CYCLES}" > /dev/null
done

echo "Running the tests..."
for config in "${configs[@]}"; do
    run_tests "${config}" &
done
wait

printf "\n%-17s" "Configuration"
for group in ${GROUPS_ALL}; do printf "%7s" "${group}"; done
printf "%10s\n" "total"
for config in "${configs[@]}"; do
    log="${SIM}/isa_${config}/output/isa.log"
    printf "%-17s" "${config}"
    for group in ${GROUPS_ALL}; do
        run="$(grep -c "^rv[0-9]*${group}/" "${log}" || true)"
        passed="$(grep -c "^rv[0-9]*${group}/.* PASSED" "${log}" || true)"
        if [ "${run}" = "0" ]; then printf "%7s" "-"; else printf "%7s" "${passed}/${run}"; fi
    done
    printf "%10s\n" "$(grep -c " PASSED" "${log}" || true)/$(wc -l < "${log}")"
done

failed=0
for config in "${configs[@]}"; do
    if grep " FAILED" "${SIM}/isa_${config}/output/isa.log" | sed "s/^/${config} /"; then failed=1; fi
done
exit "${failed}"
