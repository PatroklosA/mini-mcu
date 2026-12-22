# Mini-MCU

Mini-MCU is a small RISC-V microcontroller for explorations. It is a complete system that runs bare-metal programs in simulation, so that a change to the CPU core, or to anything around it, can be measured on real code and then taken through the ASIC flow.

This project plugs into the repository-level EDA flow. See the [root README](../../README.md) for the `make` targets, their generic parameters, and the typical pipeline. This document covers the parts specific to `mini-mcu`.

## Quick start

```bash
source ../../sourceme.sh   # or: source sourceme.sh from the repository root

make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_hello SW_DIR=tests/hello_world
```

`mini-mcu` is selected with `PROJECT=mini-mcu` on every `make` command. The run builds the program, compiles the simulator and prints what the program sends over the UART, then a `PASSED` or `FAILED` line. Results go to `sim/sim_hello/`: the logs in `output/`, the program and its disassembly in `sw/`.

## Design

`top_mini_mcu` is made of five subsystems around an AXI4 crossbar, plus two optional blocks:

| Block                  | Content                                                                                                                                                                           |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `cpu_subsystem`        | The core, `top_esa_core`, and its instruction and data caches                                                                                                                     |
| `bus_subsystem`        | The AXI4 crossbar, with the core, the debug module and the DMA as masters                                                                                                         |
| `memory_subsystem`     | The boot ROM and the RAM: two single-port banks, each behind an adapter that resolves the atomic accesses of the A extension                                                      |
| `peripheral_subsystem` | The timer and software interrupts (CLINT), the interrupt controller (PLIC) and the UART                                                                                           |
| `debug_subsystem`      | The RISC-V debug module behind JTAG                                                                                                                                               |
| `dma_subsystem`        | A DMA that copies memory on its own bus port; only with `DMA=1` (see [DMA](#dma))                                                                                                 |
| `mem_latency_model`    | A latency model of the memory hierarchy behind the L1 caches of the core, between the CPU subsystem and the crossbar; only with `MEM_MODEL=1` (see [Memory model](#memory-model)) |

The core is the block under exploration and the only one meant for synthesis; today it is the pipeline of the OpenHW CVA6, kept in its own repository. The rest exists to run and debug programs on it. Every component that is not ours is vendored, unmodified or with a few small patches kept next to it, the hardware under [rtl/vendor/](rtl/vendor/) and the software under [sw/vendor/](sw/vendor/), one folder and one manifest per repository; `make vendor PROJECT=mini-mcu` fetches them again with [scripts/vendor.py](scripts/vendor.py).

After reset the core starts in the boot ROM, which either jumps to the program in the RAM or waits for the debugger. The RAM is two banks of 8 MiB, each a single-port memory with its own port on the crossbar: the first holds the code of the program, the second its data, heap and stack. The memory map is in [rtl/top_mini_mcu_pkg.sv](rtl/top_mini_mcu_pkg.sv), the only place the hardware and the software take it from:

| Region   | Base          | Size    |
| -------- | ------------- | ------- |
| Debug    | `0x0000_0000` | 4 KiB   |
| Boot ROM | `0x0001_0000` | 4 KiB   |
| CLINT    | `0x0200_0000` | 768 KiB |
| PLIC     | `0x0C00_0000` | 64 MiB  |
| UART     | `0x1000_0000` | 4 KiB   |
| DMA      | `0x1000_1000` | 4 KiB   |
| RAM      | `0x8000_0000` | 16 MiB  |

## Top-level modules

| Top-level      | Testbench         | Description                             |
| -------------- | ----------------- | --------------------------------------- |
| `top_mini_mcu` | `tb_top_mini_mcu` | The whole system, for simulation        |
| `top_esa_core` | none yet          | The core alone, the block to synthesize |

## Configuration

The core and the system are configured with preprocessor defines, passed as `DEFINES="KEY=VAL ..."` to `make sim` and `make syn`:

| Define        | Default | Meaning                                                          |
| ------------- | ------- | ---------------------------------------------------------------- |
| `XLEN`        | `32`    | Width of the core: `32` or `64`                                  |
| `DUAL_ISSUE`  | `0`     | `1` issues up to two instructions per cycle                      |
| `FPU`         | `0`     | `1` adds the FPU: F at 32 bits, F and D at 64 bits               |
| `CVXIF`       | `0`     | `1` enables the coprocessor interface                            |
| `RVFI_ENABLE` | unset   | `1` writes the instruction trace; simulation only                |
| `DMA`         | `0`     | `1` adds the DMA to the system                                   |
| `MEM_MODEL`   | `0`     | `1` adds the memory model to the system                          |
| `MEM_MODE`    | `0`     | Mode of the memory model: `0` flat, `1` cache, `2` warm, `3` spm |

The program must be compiled for the same instruction set, with `MARCH` and `MABI`:

| `XLEN` | `FPU` | `MARCH`                    | `MABI`   |
| ------ | ----- | -------------------------- | -------- |
| `32`   | `0`   | `rv32imac_zicsr` (default) | `ilp32`  |
| `32`   | `1`   | `rv32imafc_zicsr`          | `ilp32f` |
| `64`   | `0`   | `rv64imac_zicsr`           | `lp64`   |
| `64`   | `1`   | `rv64imafdc_zicsr`         | `lp64d`  |

For example, the 64-bit dual-issue system:

```bash
make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_hello64 SW_DIR=tests/hello_world \
    DEFINES="XLEN=64 DUAL_ISSUE=1" MARCH=rv64imac_zicsr MABI=lp64
```

## Testbenches

`tb_top_mini_mcu` loads the boot ROM and the program into the memories, reading their ELF files and writing each part to the memory its address falls in, prints every character the program sends over the UART, and ends the run when the program exits: `PASSED` for exit code 0, an error for any other code. Its parameters are passed as `PARAMS="KEY=VAL ..."`:

| Parameter     | Default   | Meaning                                                                         |
| ------------- | --------- | ------------------------------------------------------------------------------- |
| `MAX_CYCLES`  | `1000000` | Clock cycles after which the run is stopped as failed; `0` for no limit         |
| `BOOT_SELECT` | `0`       | Boot ROM entry: `0` jumps to the program in the RAM, `1` waits for the debugger |
| `PRELOAD`     | `1`       | `1` writes the program into the RAM before the run, `0` leaves the RAM empty    |

With `VCD=1` the run dumps `activity.vcd`, limited to the core. With `DEFINES="RVFI_ENABLE=1"` it writes `trace.log`, the list of the instructions the core executed (see [Instruction trace](#instruction-trace)). The bench has no gate-level branch yet.

The JTAG port of the system is the port of the testbench. The simulation has a C++ top, `tb/tb_top_mini_mcu.cpp`, which runs the main loop and drives that port: idle in a normal run, or from a debugger (see [Debugging with GDB](#debugging-with-gdb)).

## Software

| Folder                | Content                                                                                                                                             |
| --------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| `sw/system/`          | Startup code and trap entry, the default exception handler and the interrupt table, C library hooks, linker script and the header of the memory map |
| `sw/drivers/`         | One driver per peripheral: `uart`, `clint`, `plic`, `dma`                                                                                           |
| `sw/boot_rom/`        | The boot ROM code                                                                                                                                   |
| `sw/tests/<program>/` | One folder per program of ours                                                                                                                      |
| `sw/vendor/`          | Vendored software: the RISC-V ISA tests                                                                                                             |

A program is plain C with a `main`: `printf` goes to the UART and the value `main` returns is the exit code of the run. The linker script places the code in the first bank of the RAM and everything else in the second: constants, variables, heap and, from the top down, the stack. To add one, put its sources in a new folder under `sw/tests/` and select it with `SW_DIR=tests/<program>`. `SW` picks single files out of a folder that holds several programs, as the ISA tests do. The system and the drivers are compiled into every program; what a program does not use is dropped at link time.

The constants of the memory map reach the C code through `sw/system/top_mini_mcu_pkg.h`. It is generated from [rtl/top_mini_mcu_pkg.sv](rtl/top_mini_mcu_pkg.sv) by [scripts/pkg2h.py](scripts/pkg2h.py), which `make sw-pkg` runs and every build runs first: do not edit it by hand, and commit it when the package changes.

To try several programs on the same hardware, build the simulator once and run each program on it:

```bash
make sim-build PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_sw
make sim-run   PROJECT=mini-mcu OUT_DIR=sim_sw SW_DIR=tests/hello_world
```

### Interrupts

The core has a single trap entry, so the table of handlers is in software, on two levels:

| Level                                                                             | Table              | Filled with    | Header                      |
| --------------------------------------------------------------------------------- | ------------------ | -------------- | --------------------------- |
| Cause of the interrupt: software and timer (CLINT), external (PLIC)               | in `sw/system/`    | `irq_register` | [trap.h](sw/system/trap.h)  |
| Source of an external interrupt: the UART is source `UART_IRQ`, the DMA `DMA_IRQ` | in the PLIC driver | `plic_enable`  | [plic.h](sw/drivers/plic.h) |

A handler is a plain C function. It runs with the interrupts off, must remove the reason of its interrupt in the peripheral before it returns, and must not use floating point: the trap entry saves the integer registers only. An exception does not return: the default handler prints its cause and ends the program with exit code 1.

Three things to know about the peripherals:

- **Timer:** its compare register is 0 after reset, so the timer interrupt is already active. Set a time, or `CLINT_TIMER_OFF`, before enabling it.
- **UART:** the driver uses divisor 2, one bit every 32 clock cycles. At divisor 1 the receiver of this UART has no clock; it can only send.
- **Access time:** a peripheral register is slower to reach than the RAM: about 12 clock cycles for a read and 7 for a write, measured in a loop where a RAM read takes 5.

### Peripheral tests

One program per peripheral, each self-checking, with the number of errors as exit code:

| Program       | Checks                                                                                                                                                 |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `tests/clint` | the timer interrupt, taken once and at its time, and the software interrupt                                                                            |
| `tests/plic`  | an external interrupt through the PLIC: masked by the threshold, held pending, taken once when let through, and not taken while its source is disabled |
| `tests/uart`  | the UART in loopback: characters received by polling and by the receive interrupt                                                                      |
| `tests/dma`   | the DMA, on a system built with `DMA=1`: copies of several lengths and alignments, two queued copies, and a copy completed by the interrupt            |

## DMA

The DMA is optional: `DEFINES="DMA=1"` adds it, and without it the system is the one described so far. It is the [iDMA](https://github.com/pulp-platform/iDMA) of the PULP platform, vendored unmodified, in its simplest form: one-dimensional copies between two addresses of any alignment, over AXI4.

```bash
make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_dma SW_DIR=tests/dma DEFINES="DMA=1"
```

| Side       | Connection                                                                                       |
| ---------- | ------------------------------------------------------------------------------------------------ |
| Bus master | Third master of the crossbar: it reads the source and writes the destination by itself           |
| Registers  | On the APB bus of the peripherals, at the `DMA` region of the memory map                         |
| Interrupt  | Source `DMA_IRQ` of the PLIC: raised when a copy completes, removed by reading which copy it was |

A program uses it through [dma.h](sw/drivers/dma.h): `dma_copy` starts a copy and returns at once, `dma_wait` waits for it, `dma_done` tells the last copy completed, and a handler given to `plic_enable` is called at each completion. A second copy can be started while the first runs; it waits in a queue of two.

What to know:

- **The data cache.** The DMA reads and writes the RAM behind the data cache of the core. The driver executes a `fence` before a copy, so that what the program wrote has reached the RAM, and after it, so that the program reads the new contents: in this system a `fence` empties the data cache. A program that reads the destination while a copy runs gets either contents.
- **Speed.** A copy inside a bank moves 4 bytes per clock cycle, 1 KiB in 259 cycles, because its reads and its writes take turns on the one port of the bank; a copy from one bank to the other moves 8. While a burst of a copy is on a bank, of up to 2 KiB, a read of the core from that bank waits; the code is in the other bank, so the core keeps fetching.
- **Without the DMA** (`DMA=0`, the default) the region stays reserved: an access to it ends in a bus error, which the default handler reports as a trap.
- **The interrupt is ours.** iDMA has none: the few lines that raise it are in [rtl/dma_subsystem.sv](rtl/dma_subsystem.sv).

Two things in the rest of the system exist for a master like this one, which reads and writes the same memory at the same time: each bank serves a read burst and a write burst together, one word of each in turn on its single port, and the crossbar lets a master keep several accesses open. With one burst at a time, or one access at a time, a copy stops halfway, each side waiting for the other.

## Memory model

The memory model is optional: `DEFINES="MEM_MODEL=1"` adds it, and without it the system is the one described so far. It is [rtl/mem_latency_model.sv](rtl/mem_latency_model.sv), on the bus between the CPU subsystem and the crossbar. It models the memory hierarchy behind the L1 caches of the core, an L2, an L3 and a DRAM, as latency only: the data always comes from the RAM, and the model decides after how many clock cycles the answer goes back to the core.

```bash
make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_cache SW_DIR=tests/hello_world DEFINES="MEM_MODEL=1 MEM_MODE=1"
```

`MEM_MODE` selects what L2 and L3 are. Like every define it is fixed when the simulator is built, so each mode is a build of its own:

| `MEM_MODE`    | Mode  | L2 and L3                                                                                                           |
| ------------- | ----- | ------------------------------------------------------------------------------------------------------------------- |
| `0` (default) | flat  | None: the bus is passed through unchanged and the accesses are only counted                                         |
| `1`           | cache | Caches shared by instructions and data: an access waits for the levels searched, up to the first that has its line  |
| `2`           | warm  | As cache, but the first access to a line takes the latency of L2: without the cost of the empty caches at the start |
| `3`           | spm   | Scratchpads that always have what is asked: a data access takes the latency of L2, an instruction fetch that of L3  |

The sizes and the latencies are constants of [rtl/top_mini_mcu_pkg.sv](rtl/top_mini_mcu_pkg.sv):

| Level | Size            | Latency of the level | Wait of an access answered there, cache and warm |
| ----- | --------------- | -------------------- | ------------------------------------------------ |
| L2    | 512 KiB, 8 ways | 10 cycles            | 10 cycles                                        |
| L3    | 1 MiB, 16 ways  | 35 cycles            | 45 cycles                                        |
| DRAM  | the RAM         | 100 cycles           | 145 cycles                                       |

Caches are searched in order, so an access answered by L3 has waited for L2 too, and one answered by the DRAM for both; `MEM_LATENCY_CUMULATIVE` in the package turns this off. A line is 64 bytes, as in the L1 caches.

A run that passes ends with the mode and with how many accesses each level answered:

```text
Memory model: cache (L2 10, L3 45, DRAM 145 cycles)

                       L2      L3    DRAM   First use
Instruction reads       0       0      50          50
Data reads             12       0       2           2
Data writes           320       0      13          13
```

What to know:

- **Only the accesses of the core to the RAM wait.** Those to the boot ROM, the debug memory and the peripherals keep their timing. The DMA and the debug module have their own bus ports: they are neither delayed nor counted.
- **Stores wait too.** The L1 data cache writes every store through to the bus, so stores are most of the accesses: about 330 writes against 14 data reads in hello world.
- **Run time.** Hello world on the 32-bit core takes 7,425 cycles without the model or with flat, 7,834 with warm, 9,067 with spm and 14,684 with cache.
- **Timing checks in programs.** A program that checks how late something happens must leave room for the model: the CLINT test accepts a timer interrupt up to 40 ticks late for this reason.

## ISA tests

The official RISC-V ISA tests ([riscv-tests](https://github.com/riscv-software-src/riscv-tests)) are vendored unmodified under `sw/vendor/riscv_tests/`. They are built and run like any other program. The tests are written with a handful of macros that each target defines in its environment; ours, [riscv_test.h](sw/vendor/riscv_test_env/mini_mcu/riscv_test.h), maps them onto our startup code, so a test is our `main` and ends through our `exit`, with the number of the failing check as exit code.

The environment sits beside the upstream ones in `sw/vendor/riscv_test_env/`. Vendoring recreates that folder, so the file is added by a patch, [sw/vendor/patches/riscv_test_env/](sw/vendor/patches/riscv_test_env/): to change it, edit the patch, or edit the file and write the patch again from it, then run `make vendor`.

A test needs two folders on its include path, the environment and the check macros. One test, by hand:

```bash
make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_add SW_DIR=vendor/riscv_tests/isa/rv32ui SW=add \
    SW_INCLUDES="vendor/riscv_test_env/mini_mcu vendor/riscv_tests/isa/macros/scalar"
```

[scripts/isa_tests.sh](scripts/isa_tests.sh) runs every test that applies on the eight configurations of the core (32 and 64 bits, single and dual issue, with and without the FPU), about 1,100 runs in four minutes:

```bash
bash projects/mini-mcu/scripts/isa_tests.sh              # every configuration
bash projects/mini-mcu/scripts/isa_tests.sh rv32_single  # one or more of them
```

It builds each simulator once, runs the tests on it, and prints a table of the tests passed over the tests run, per configuration and group, followed by the failed tests. The logs are in `sim/isa_<configuration>/output/`.

With `COMPARE=1` it also compares the trace of every test with Spike (see [Instruction trace](#instruction-trace)), and a test whose trace differs counts as failed:

```bash
COMPARE=1 bash projects/mini-mcu/scripts/isa_tests.sh rv32_single
```

`DEFINES="KEY=VAL ..."` in front of the command adds defines to every build, for example `DEFINES="DMA=1"` to run the tests on the system with the DMA.

Four tests are run but not compared, because the core and Spike legitimately behave differently in them: `ua/lrsc` (Spike drops the reservation every 5,000 instructions, so a store conditional that succeeds on the core can fail there), `mi/ma_addr` (`mtval`), `mi/ma_fetch` (`misa`) and `mi/mcsr` (`marchid`). They are listed in `NO_COMPARE` at the top of the script.

| Group                          | Covers                                          | Runs on                            |
| ------------------------------ | ----------------------------------------------- | ---------------------------------- |
| `ui`                           | Base integer instructions                       | every configuration                |
| `um`                           | Multiply and divide                             | every configuration                |
| `ua`                           | Atomics                                         | every configuration                |
| `uc`                           | Compressed instructions                         | every configuration                |
| `uzba`, `uzbb`, `uzbc`, `uzbs` | Bit manipulation                                | every configuration                |
| `mi`                           | Machine mode: CSRs, traps, illegal instructions | every configuration                |
| `uf`                           | Single-precision floating point                 | configurations with the FPU        |
| `ud`                           | Double-precision floating point                 | 64-bit configurations with the FPU |

Three tests are not vendored, because they need what the core does not have: `ui/ma_data` (misaligned data accesses, on which the core traps), `mi/breakpoint` (the debug trigger registers) and `mi/pmpaddr` (physical memory protection). The supervisor-mode tests are left out for the same reason: the core has machine mode only. To bring one back, remove it from the exclusions of [sw/vendor/riscv_tests.vendor.hjson](sw/vendor/riscv_tests.vendor.hjson) and run `make vendor`; the script runs every test it finds.

## Instruction trace

Built with `DEFINES="RVFI_ENABLE=1"`, a simulation writes `output/trace.log`: one line per instruction the core executed, in order, with what it changed.

```bash
make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_hello SW_DIR=tests/hello_world DEFINES="RVFI_ENABLE=1"
```

```text
core   0: 3 0x80000000 (0x00002197) x3  0x80002000
core   0: 3 0x8000002c (0x0002a023) mem 0x800014b0 0x00000000
core   0: 3 0x80000426 (0x511c) x15 0x00000000 mem 0x8000147c
```

A line holds the privilege mode (`3` is machine mode), the address and the instruction word, then the register written with its new value, and the address of a memory access, followed by the data when it is a store. Read it next to the disassembly of the program, `sw/<program>.dump`. An instruction that traps is not in the trace, except `ecall`.

The define makes the core drive its tracing interface (RVFI); the testbench turns it into the trace. Leave it off for synthesis.

### Comparison with Spike

The trace has the format of the commit log of [Spike](https://github.com/riscv-software-src/riscv-isa-sim), the RISC-V reference simulator, so the two can be compared: [scripts/trace_compare.py](scripts/trace_compare.py) runs Spike on the same program, saves its log as `output/spike.log`, and reports the first instruction where the two differ.

```bash
python3 projects/mini-mcu/scripts/trace_compare.py \
    projects/mini-mcu/sim/sim_hello/sw/hello_world.elf \
    projects/mini-mcu/sim/sim_hello/output/trace.log \
    rv32imac_zicsr_zba_zbb_zbc_zbs_zicntr_zihpm
```

The last argument is the instruction set of the core, as Spike spells it: the `MARCH` of the configuration, plus what the core always has and `MARCH` leaves out, bit manipulation (`_zba_zbb_zbc_zbs`) and the counters (`_zicntr_zihpm`). The comparison starts at the first instruction of the program and ends when it writes `tohost`.

Spike models the instruction set, not our system, so a comparison holds only as far as the program depends on nothing else:

- **Peripherals.** Spike has its own, with no notion of our time. The comparison ends, without an error, at the first read of a peripheral that returns a different value, and says how far it got. Hello world matches up to the first wait on the UART; a program that prints nothing matches to the end.
- **Interrupts** arrive at different instructions, so a program that uses them differs.
- **Identification and counters.** `marchid`, `mvendorid` and `mimpid` are those of each implementation, and `mcycle` counts different things.
- **Choices the specification leaves open.** The core has `mtval` always at zero and `misa` read-only; Spike does not. Spike drops the reservation of a load reserved every 5,000 instructions, so a store conditional can fail there and succeed on the core.

`COMPARE=1` makes the ISA test script compare every test (see [ISA tests](#isa-tests)).

## Debugging with GDB

The simulated core can be debugged with GDB as a board would be, through its JTAG port:

```
GDB  --(port 3333)--  OpenOCD  --(port 9824)--  simulation
```

The C++ top of the simulation, [tb/tb_top_mini_mcu.cpp](tb/tb_top_mini_mcu.cpp), holds the bridge: with `SIM_ARGS="+JTAG_PORT=9824"` it listens on that port and lets OpenOCD drive the JTAG pins. Without it the pins are idle and a run is as usual. A session takes three terminals:

```bash
# 1. the simulation: the program is in the RAM, the core waits in the boot ROM, no cycle limit
make sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=sim_debug SW_DIR=tests/hello_world \
    PARAMS="BOOT_SELECT=1 MAX_CYCLES=0" SIM_ARGS="+JTAG_PORT=9824"

# 2. OpenOCD
openocd -f projects/mini-mcu/scripts/openocd.cfg

# 3. GDB
riscv-none-elf-gdb projects/mini-mcu/sim/sim_debug/sw/hello_world.elf
(gdb) set remotetimeout 600
(gdb) target extended-remote :3333
(gdb) break main
(gdb) set $pc = _start
(gdb) continue
```

The program is already in the RAM, put there by the testbench, so the session starts at once: `set $pc = _start` sends the waiting core to the program. From there GDB works as usual: breakpoints, stepping, registers, memory, variables.

To load the program over JTAG instead, as on a board, start the simulation with an empty RAM, `PARAMS="BOOT_SELECT=1 MAX_CYCLES=0 PRELOAD=0"`, and give `load` in place of `set $pc = _start`: it writes the program into the RAM through the debug module and sets the program counter to its start.

What to expect:

- **It is slow.** Every JTAG bit is a message between OpenOCD and the simulation. Loading hello world over JTAG takes about a minute (84 bytes per second), and larger programs take longer in proportion: that is what preloading avoids.
- **Breakpoints are software ones.** The core has no trigger module, so there are no hardware breakpoints or watchpoints. Software breakpoints work, since the program is in the RAM.
- **`detach` leaves the core halted.** To let the program run on after a session, give `monitor resume` before quitting GDB. The simulation ends when the program does.
- **To debug the 64-bit core**, add `DEFINES="XLEN=64"` and build the program with `MARCH=rv64imac_zicsr MABI=lp64`.

[scripts/debug_test.sh](scripts/debug_test.sh) runs the three programs with a fixed GDB session and checks every step. It has two sessions: `preload`, on a preloaded program (stop at `main`, run to the end; about a minute), and `load`, over JTAG (load, compare the RAM with the program, stop at `main`, step, stop at `_exit`, run to the end; about four minutes).

```bash
bash projects/mini-mcu/scripts/debug_test.sh             # both sessions, 32 bits
bash projects/mini-mcu/scripts/debug_test.sh 64          # both sessions, 64 bits
bash projects/mini-mcu/scripts/debug_test.sh 32 preload  # one session
```

## Synthesis, gate-level simulation and power

Only the core, `top_esa_core`, is synthesized. Its netlist is then simulated inside the RTL system, running a program, and the activity of the core feeds the power analysis. The three steps must agree on the configuration (`DEFINES`) and the clock period. For the 32-bit dual-issue core at 1.1 GHz:

```bash
# 1. synthesis of the core
make syn PROJECT=mini-mcu TOP_LEVEL=top_esa_core OUT_DIR=syn_core CLK_PERIOD_NS=0.909 CORNER=FF \
    DEFINES="XLEN=32 DUAL_ISSUE=1" SDC=projects/mini-mcu/scripts/sdc_top_esa_core.tcl \
    VT_SWAP=1 BUF_OUTPUTS=1 ABC_SCRIPT=abc_speed SWAP_SIZEUP=1 SWAP_TNS=0 SWAP_LAST_GASP=0 SWAP_REPAIRS=50

# 2. the netlist inside the system, running hello world, with the activity of the core
make post-syn-sim PROJECT=mini-mcu TOP_LEVEL=top_mini_mcu OUT_DIR=gls_hello SIM_RTL=1 \
    NETLIST_DIR=syn_core VT_SWAP=1 VCD=1 CLK_PERIOD_NS=0.909 BUILD_JOBS=6 \
    DEFINES="XLEN=32 DUAL_ISSUE=1" SW_DIR=tests/hello_world

# 3. power of the core
make post-syn-dpa PROJECT=mini-mcu TOP_LEVEL=top_esa_core OUT_DIR=dpa_hello CLK_PERIOD_NS=0.909 CORNER=FF \
    NETLIST_DIR=syn_core VT_SWAP=1 VCD_DIR=gls_hello SDC=projects/mini-mcu/scripts/sdc_top_esa_core.tcl \
    VCD_SCOPE=tb_top_mini_mcu/dut/cpu_subsystem_i/top_esa_core_i
```

`SIM_RTL=1` builds the simulation as `make sim` does, with the netlist in place of the RTL of `top_esa_core`, so the program, the testbench and its C++ top are the usual ones. The VCD holds the core only. `VCD_SCOPE` tells the power analysis where the core is in it.

The gate-level build takes about 11 minutes and 7 GB of memory, with `VCD=1` and 6 compile jobs. Hello world then runs in 15 seconds and dumps a VCD of about 200 MB.

## Scripts

Project scripts, under [scripts/](scripts/):

| Script                 | Use                                                                             |
| ---------------------- | ------------------------------------------------------------------------------- |
| `isa_tests.sh`         | runs the RISC-V ISA tests on the eight configurations of the core; run directly |
| `trace_compare.py`     | compares the instruction trace of a simulation with Spike; run directly         |
| `debug_test.sh`        | checks the debug path with OpenOCD and GDB; run directly                        |
| `openocd.cfg`          | OpenOCD configuration for the simulation                                        |
| `sdc_top_esa_core.tcl` | timing constraints of the core synthesized on its own, passed with `SDC=`       |
| `pkg2h.py`             | generates the C header of the memory map; run by `make sw-pkg`                  |
| `vendor.py`            | vendoring tool; run by `make vendor`                                            |
