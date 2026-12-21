# Mini-MCU

Mini-MCU is a small RISC-V microcontroller for explorations: a CPU core with its caches, a bus, memories, a few peripherals and a debug module, simulated as a complete system that runs bare-metal programs, so that a change to the core or to anything around it can be measured on real code and then taken through the ASIC flow. The repository is built on [rtl-sandbox-template](https://github.com/simone-machetti/rtl-sandbox-template): a complete open-source ASIC flow — Verilator simulation, Yosys synthesis, OpenROAD place-and-route, OpenSTA timing and dynamic power, on the ASAP7 predictive PDK — that is project-agnostic and lives at the repository root, plus a `projects/` folder where each design sits under `projects/<name>/` and is driven with `make <target> PROJECT=<name>`; the flow itself never needs editing.

Projects:

- [`mini-mcu`](projects/mini-mcu/README.md) — the Mini-MCU design: the system, its testbench and its software.

This README documents the shared EDA flow: the `make` targets, their parameters, and the typical pipeline. For a project's designs, top-levels, RTL parameters, and experiments, see that project's own README. The flow is also documented step by step in [scripts/asic_flow.md](scripts/asic_flow.md) (inputs, outputs and parameters per step) and taught in depth by the [flow course](scripts/wiki/index.md) under `scripts/wiki/`.

## Repository structure

```
.
├── scripts/                      # Project-agnostic EDA flow scripts
│   ├── asic_flow.md              # Per-step reference: tool, inputs, outputs, parameters
│   ├── wiki/                     # Flow course: one page per pipeline step, concepts, knobs
│   ├── sim/                      # Pre-synthesis simulation flow
│   │   ├── build.sh              # Verilator compile script (with the project's C++ top, if any)
│   │   ├── run.sh                # Simulator run script
│   │   └── sources.py            # Source files of a project, packages first in dependency order
│   ├── sw/                       # Software build flow
│   │   └── run.sh                # Cross-compile and link script (ELF, disassembly, binary image)
│   ├── syn/                      # Logic synthesis flow
│   │   ├── run.tcl               # Yosys top-level synthesis script (ASAP7)
│   │   ├── compile.tcl           # RTL read and elaboration script
│   │   ├── abc.tcl               # ABC technology mapping script
│   │   ├── abc_speed.tcl         # ABC mapping script that restructures the logic for depth first
│   │   └── vt_swap.tcl           # Threshold-voltage swap (OpenROAD, VT_SWAP=1)
│   ├── pnr/                      # Place-and-route flow (OpenROAD, ASAP7)
│   │   ├── run.sh                # Stage sequencer (one openroad process per stage)
│   │   ├── init_tech.tcl         # Liberty reads and ASAP7 technology settings
│   │   ├── checkpoint.tcl        # ODB checkpoint save/load helpers
│   │   ├── constraints.tcl       # Clock constraints from CLK_PERIOD_NS
│   │   ├── reports.tcl           # Per-stage timing/area report helper
│   │   ├── 1_floorplan.tcl       # Floorplan, tracks, pins, tie/tap cells, PDN
│   │   ├── 2_place.tcl           # Global and detailed placement
│   │   ├── 3_cts.tcl             # Clock tree synthesis
│   │   ├── 4_route.tcl           # Global and detailed routing
│   │   ├── 5_final.tcl           # Fillers, SPEF extraction, reports, final products
│   │   ├── 6_gds.sh              # DEF-to-GDS merge (KLayout)
│   │   ├── pdn_macro.tcl         # Macro-aware PDN strategy (hierarchical parent runs)
│   │   ├── pdn_tile.tcl          # PDN strategy for a block hardened as a hard macro
│   │   ├── pdn_macro_smic-n3.tcl # The same two strategies for the smic-n3 metal stack,
│   │   ├── pdn_tile_smic-n3.tcl  # one layer lower (M4 pins, M5 dropped onto them)
│   │   ├── setRC_extra.tcl       # Wire RC estimates for layers the platform file lacks (M8/M9)
│   │   └── def2stream.py         # KLayout DEF/GDS streaming script (from ORFS)
│   ├── post-syn-sta/             # Post-synthesis static timing analysis flow
│   │   └── run.tcl               # OpenSTA timing analysis script
│   ├── post-syn-sim/             # Post-synthesis gate-level simulation flow
│   │   ├── run.sh                # Verilator compile and run script
│   │   ├── filelist.f            # Gate-level netlist and cell library filelist
│   │   └── asap7_seq_behav.v     # Behavioural ASAP7 sequential cells for Verilator
│   ├── post-syn-dpa/             # Post-synthesis dynamic power analysis flow
│   │   └── run.tcl               # OpenSTA power analysis script
│   ├── post-pnr-sta/             # Post-place-and-route static timing analysis flow
│   │   └── run.tcl               # OpenSTA timing analysis script (netlist + SPEF)
│   ├── post-pnr-sim/             # Post-place-and-route gate-level simulation flow
│   │   ├── run.sh                # Verilator compile and run script
│   │   └── filelist.f            # Routed netlist and cell library filelist
│   └── post-pnr-dpa/             # Post-place-and-route dynamic power analysis flow
│       └── run.tcl               # OpenSTA power analysis script (netlist + SPEF)
├── projects/                     # One subfolder per RTL project
│   ├── mini-mcu/                 # The Mini-MCU design (see its README.md)
│   └── <name>/                   # An RTL project (see its README.md)
│       ├── README.md             # Project-specific documentation
│       ├── rtl/                  # SystemVerilog source modules
│       ├── tb/                   # Verilator SV testbenches
│       ├── sw/                   # Bare-metal software (optional): system/, drivers/, boot_rom/ and the programs
│       ├── scripts/              # Project-specific scripts (sweeps, floorplans, pin plans; run directly)
│       ├── wiki/                 # Design-doc wiki (Obsidian vault)
│       ├── sim/                  # Simulation outputs (generated)
│       └── imp/                  # Synthesis/P&R/STA/DPA outputs (generated)
├── Makefile                      # Build system entry point (PROJECT=<name> selects project)
├── sourceme.sh                   # Environment setup (sources ~/.bashrc, derives REPO_HOME)
└── LICENSE                       # Apache-2.0
```

All `make` targets require `PROJECT=<name>` to select the project they operate on (there is no default; targets fail fast if it is unset or names a project that does not exist). The flow scripts in `scripts/` resolve project-specific paths through the `SEL_PROJECT` env var exported by the Makefile.

## Template

This repository was created from [rtl-sandbox-template](https://github.com/simone-machetti/rtl-sandbox-template), with a fresh history. The template owns the shared flow: keep `scripts/`, `Makefile` and `sourceme.sh` as they are — they contain no project-specific names, so later template improvements merge cleanly — and do the design work under `projects/`, registering each new project in the `Projects:` list above.

The template's [`example` project](https://github.com/simone-machetti/rtl-sandbox-template/blob/main/projects/example/README.md), a small registered multiply-accumulate that exercises every step of the flow, is the reference for the project layout, the testbench contract and the documentation conventions. It is not carried in this repository; to check the tools after setting up the [environment](#environment-setup), run it from a checkout of the template.

### Pulling template updates

A repository created from a template has no upstream. To receive later flow updates, add the template as a remote once and merge it; the first merge joins the two unrelated histories, every later one is a plain merge:

```bash
git remote add template https://github.com/simone-machetti/rtl-sandbox-template.git
git fetch template
git merge template/main --allow-unrelated-histories # first time only
git merge template/main                             # afterwards
```

## Cloning

A full clone is the default. Because every project sits in its own folder, a working copy can also carry only the projects you need — useful once a repository holds several large ones:

```bash
git clone --filter=blob:none --sparse git@github.com:<owner>/<repo>.git
cd <repo>
git sparse-checkout set scripts projects/<name>
```

Add another project later with `git sparse-checkout add projects/<other>`.

## Environment setup

Three things have to be in place before the first `make` command, in this order.

**1. Install the tools.** The flow calls them by name, so each one's `bin/` must be on `PATH`.

| Tool        | Used by                                                                                            | Validated with       |
| ----------- | -------------------------------------------------------------------------------------------------- | -------------------- |
| Verilator   | every simulation                                                                                   | 5.045                |
| Yosys       | synthesis                                                                                          | 0.62                 |
| yosys-slang | synthesis, as the SystemVerilog front end                                                          | built for that Yosys |
| OpenSTA     | timing and power analysis                                                                          | 2.7.0                |
| OpenROAD    | place-and-route                                                                                    | 26Q1                 |
| KLayout     | the last place-and-route stage, the DEF-to-GDS merge; 0.28 or later, a system-wide install is fine | 0.30.9               |
| RISC-V GCC  | compiling the programs the core runs in simulation; bare-metal, multilib (rv32 and rv64)           | 15.2.0 (xPack)       |
| OpenOCD     | debugging a simulated core with GDB, through its JTAG port; needs the `remote_bitbang` adapter     | 0.12.0 (xPack)       |
| Spike       | comparing the instruction trace of a simulation with the RISC-V reference simulator                | 1.1.1-dev (d56c7ec)  |

Without KLayout the flow still produces the routed DEF and ODB, and stops with a clear error at the GDS stage.

The RISC-V toolchain is the prebuilt [xPack GNU RISC-V Embedded GCC](https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases) (`riscv-none-elf-gcc`): download the `linux-x64` archive and unpack it into its install dir. The shared flow does not call it; the project's software build does.

OpenOCD is the prebuilt [xPack OpenOCD](https://github.com/xpack-dev-tools/openocd-xpack/releases): download the `linux-x64` archive and unpack it into its install dir. It is needed only to debug a simulation with GDB; GDB itself comes with the RISC-V toolchain.

Spike is built from source ([riscv-isa-sim](https://github.com/riscv-software-src/riscv-isa-sim)): clone it with its submodules, then `configure --prefix=<install dir>`, `make` and `make install`. It needs the device tree compiler (`dtc`) to run. It is needed only to compare instruction traces.

**2. Get the PDK.** `PDK_HOME` is a checkout of the [asap7-smic-n3-beol](https://github.com/simone-machetti/asap7-smic-n3-beol) platform repository: ASAP7's cell library under `vendor/asap7`, and one metal stack per variant under `beol/<name>` (see the `BEOL` parameter). It is ready to use as cloned:

```bash
git clone https://github.com/simone-machetti/asap7-smic-n3-beol.git /opt/pdks/asap7-smic-n3-beol
```

**3. Declare both in your `~/.bashrc`.** Tool and PDK install locations are per-user, so the repository holds none of them. You export only the install roots:

| Variable                                                                            | Purpose                                                                                                                                                           |
| ----------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `EDA_HOME`                                                                          | Root holding the EDA tool installs.                                                                                                                               |
| `VERILATOR_HOME`, `YOSYS_HOME`, `YOSYS_SLANG_HOME`, `OPENSTA_HOME`, `OPENROAD_HOME` | Per-tool install dirs (conventionally `$EDA_HOME/<tool>`); each tool's `bin/` must be on `PATH`.                                                                  |
| `RISCV_HOME`                                                                        | Install dir of the RISC-V toolchain (conventionally `$EDA_HOME/riscv`); its `bin/` must be on `PATH`.                                                             |
| `OPENOCD_HOME`                                                                      | Install dir of OpenOCD (conventionally `$EDA_HOME/openocd`); its `bin/` must be on `PATH`. Optional: only for debugging with GDB.                                 |
| `SPIKE_HOME`                                                                        | Install dir of Spike (conventionally `$EDA_HOME/spike`); its `bin/` must be on `PATH`. Optional: only for comparing instruction traces.                           |
| `PDK_HOME`                                                                          | Checkout of the platform repository of step 2: the cell library under `vendor/asap7`, one metal stack per variant under `beol/<name>` (see the `BEOL` parameter). |

A minimal `~/.bashrc` block — add this and adjust the two roots (`EDA_HOME` and `PDK_HOME`) to your machine:

```bash
# --- EDA tool binaries ---
export EDA_HOME=/opt/eda
export VERILATOR_HOME=$EDA_HOME/verilator
export YOSYS_HOME=$EDA_HOME/yosys
export YOSYS_SLANG_HOME=$EDA_HOME/yosys-slang
export OPENSTA_HOME=$EDA_HOME/opensta
export OPENROAD_HOME=$EDA_HOME/openroad
export PATH=$VERILATOR_HOME/bin:$YOSYS_HOME/bin:$YOSYS_SLANG_HOME/bin:$OPENSTA_HOME/bin:$OPENROAD_HOME/bin:$PATH

# --- RISC-V bare-metal toolchain ---
export RISCV_HOME=$EDA_HOME/riscv
export PATH=$RISCV_HOME/bin:$PATH

# --- OpenOCD (debugging a simulation with GDB) ---
export OPENOCD_HOME=$EDA_HOME/openocd
export PATH=$OPENOCD_HOME/bin:$PATH

# --- Spike (comparing instruction traces) ---
export SPIKE_HOME=$EDA_HOME/spike
export PATH=$SPIKE_HOME/bin:$PATH

# --- PDK ---
export PDK_HOME=/opt/pdks/asap7-smic-n3-beol
```

Then, once per shell, from the repository root:

```bash
source sourceme.sh
```

`sourceme.sh` sets `REPO_HOME` from its own location and sources `~/.bashrc`; the Makefile derives `ASAP7_HOME`, the cell library, as `$PDK_HOME/vendor/asap7`, and `BEOL_HOME`, the metal stack, as `$PDK_HOME/beol/$BEOL` (the same tree as the cells for `BEOL=asap7`). The shared flow itself is project- and machine-agnostic.

Notes:

- **Do not** set `REPO_HOME` — `sourceme.sh` derives it from its own location, so the repo works unchanged if renamed or reused for a different project.
- `PDK_HOME` holds the ASAP7 platform in the OpenROAD-flow-scripts layout under `vendor/asap7`, completed with the OA-cell Verilog model from the ASU library repository (`asap7sc7p5t_27`), which gate-level simulation reads from `verilog/stdcell/` and the stock tree lacks. A metal-stack variant is a folder `beol/<name>` holding the seven files that describe a stack (tech LEF, tracks, PDN strategy, wire RC, extraction rules, layer map and display); `make ... BEOL=<name>` selects it for a run, and `BEOL_HOME=<path>` on the command line points place-and-route at a stack folder anywhere.

## Quick start

```bash
source sourceme.sh

# Pre-synthesis simulation
make sim PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name>

# Logic synthesis
make syn PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name>

# Post-synthesis gate-level simulation (VCD=1 dumps the activity the power analysis needs)
make post-syn-sim PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name> VCD=1

# Post-synthesis static timing analysis
make post-syn-sta PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name>

# Post-synthesis dynamic power analysis
make post-syn-dpa PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name> VCD_DIR=<name>

# Place-and-route
make pnr PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name>

# Post-place-and-route gate-level simulation (VCD=1 as above)
make post-pnr-sim PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name> VCD=1

# Post-place-and-route static timing analysis
make post-pnr-sta PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name>

# Post-place-and-route dynamic power analysis
make post-pnr-dpa PROJECT=<project> TOP_LEVEL=<top_level> CLK_PERIOD_NS=1.0 OUT_DIR=<name> NETLIST_DIR=<name> VCD_DIR=<name>
```

`PROJECT` and `TOP_LEVEL` are required on every command — there is no default. `OUT_DIR` names the folder a step writes, and `NETLIST_DIR` / `VCD_DIR` name the earlier step's folder it reads, so each step is chained to the one before it by name. See `projects/<project>/README.md` for the available `TOP_LEVEL` values and runnable examples; the template's [example project README](https://github.com/simone-machetti/rtl-sandbox-template/blob/main/projects/example/README.md) walks the whole pipeline end to end. `BEOL=<name>` selects the metal stack `$PDK_HOME/beol/<name>` for place-and-route (default `asap7`, the stock stack; see [Environment setup](#environment-setup)).

## Typical workflow

The make targets form a pipeline where earlier steps produce artifacts consumed by later ones:

1. `make sim` — functional verification (pass `VCD=1` to also dump `activity.vcd`).
2. `make syn` — logic synthesis; produces the netlist consumed by all post-synthesis flows.
3. `make post-syn-sim` — gate-level functional verification; with `VCD=1`, produces the `activity.vcd` consumed by `make post-syn-dpa`.
4. `make post-syn-sta` — static timing analysis from the synthesized netlist.
5. `make post-syn-dpa` — power estimation using the synthesized netlist and the `activity.vcd` from `make post-syn-sim`.
6. `make pnr` — place-and-route of the synthesized netlist; produces the final layout, the routed netlist and its parasitics.
7. `make post-pnr-sim` — gate-level functional verification of the routed netlist; with `VCD=1`, produces the `activity.vcd` for `make post-pnr-dpa`.
8. `make post-pnr-sta` — parasitics-accurate static timing analysis from the routed netlist and SPEF.
9. `make post-pnr-dpa` — parasitics-accurate power estimation using the routed netlist, SPEF and the post-pnr `activity.vcd`.

## Conventions

The flow imposes a small contract on every project; the template's [example project](https://github.com/simone-machetti/rtl-sandbox-template/blob/main/projects/example/README.md) follows all of it:

- **Layout.** RTL in `rtl/` (one module per file, file named after the module), one self-contained testbench per top-level in `tb/tb_<top>.sv`, project automation in `scripts/` run directly, design docs in `wiki/`.
- **Testbench.** The DUT instance is named `dut` (the power flows annotate the VCD on that scope), the clock period comes from the `CLK_PERIOD_NS` define, and a `POST_SYN_SIM` branch instantiates the netlist without parameters and with unpacked array ports flattened into vectors.
- **File header.** Every source file starts with an author line and an `SPDX-License-Identifier` line inside a dashed comment block, in the file's own comment syntax; RTL adds a `Description:` and a `Parameters:` paragraph.
- **RTL style.** Signals are lowercase with `_i`/`_o` direction suffixes and `_n` for active-low (`clk_i`, `rst_ni`); primitives are general and parameterized so they can be reused.

## Commands

The `TOP_LEVEL` values and `PARAMS` keys are project-specific; the syntax below is the shared interface. See the project README for the available top-levels and elaboration parameters.

### Pre-synthesis simulation (Verilator)

```bash
make sim TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> [TB=<testbench>] [PARAMS="KEY=VAL ..."] [DEFINES="KEY=VAL ..."] \
    [SW_DIR=<folder>] [SW="<file> ..."] [SIM_ARGS="<arg> ..."] [VCD=1]
```

| Parameter       | Required | Description                                                                                          |
| --------------- | -------- | ---------------------------------------------------------------------------------------------------- |
| `TOP_LEVEL`     | yes      | RTL module to simulate                                                                               |
| `CLK_PERIOD_NS` | yes      | Clock period in nanoseconds                                                                          |
| `OUT_DIR`       | yes      | Output subdirectory under `sim/`                                                                     |
| `TB`            | no       | Testbench module to run; default `tb_<top_level>`                                                    |
| `PARAMS`        | no       | Project-specific RTL elaboration parameters                                                          |
| `DEFINES`       | no       | Project-specific preprocessor defines                                                                |
| `SW_DIR`        | no       | Folder of the program to build first and run; takes the parameters of `make sw`                      |
| `SW`            | no       | Source files of `SW_DIR` to build; default every one                                                 |
| `SIM_ARGS`      | no       | Arguments passed to the simulator when it runs, for the testbench or the C++ top                     |
| `VCD`           | no       | `1` enables tracing and dumps `activity.vcd`; default `0` (off)                                      |
| `BUILD_JOBS`    | no       | Parallel compile jobs for Verilator; default `0`, every core. Lower it on a large gate-level netlist |

Outputs go to `projects/<PROJECT>/sim/<OUT_DIR>/`. Every `.sv` and `.v` file under `rtl/` is compiled, the packages first in dependency order, so a project needs no file list. With `SW_DIR`, the testbench receives the folder of the built images and the name of the program as the plusargs `SW_BUILD_DIR` and `SW`.

The two halves of `make sim` are also targets of their own, to run several programs on one simulator build:

```bash
make sim-build TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> [TB=<testbench>] [PARAMS="KEY=VAL ..."] [DEFINES="KEY=VAL ..."] [VCD=1]
make sim-run   OUT_DIR=<name> [SW_DIR=<folder>] [SW="<file> ..."] [SIM_ARGS="<arg> ..."]
```

`make sim-build` compiles the simulator and does not run it. `make sim-run` builds the program, if one is given, and runs it on the simulator that an earlier `make sim-build` or `make sim` left in `OUT_DIR`. What the simulator was compiled with (`TOP_LEVEL`, `PARAMS`, `DEFINES`, `VCD`, `CLK_PERIOD_NS`) cannot change between the two.

A testbench is SystemVerilog and the simulator's main loop is generated. A project that needs its own main loop, for example to connect the simulation to a program outside it, adds a C++ top next to the testbench, `tb/<testbench>.cpp`: when that file exists, the simulator is built with it.

### Software build (GCC cross-compiler)

```bash
make sw OUT_DIR=<name> SW_DIR=<folder> [SW="<file> ..."] [SW_INCLUDES="<folder> ..."] [MARCH=<arch>] [MABI=<abi>] [SW_PREFIX=<prefix>] \
    [SW_CFLAGS="<options>"]
```

| Parameter     | Required | Description                                                                                          |
| ------------- | -------- | ---------------------------------------------------------------------------------------------------- |
| `OUT_DIR`     | yes      | Output subdirectory under `sim/`                                                                     |
| `SW_DIR`      | yes      | Folder of the program, under `sw/`                                                                   |
| `SW`          | no       | Source files of `SW_DIR` to build, without extension; default every `.c` and `.S` file of the folder |
| `SW_INCLUDES` | no       | Folders under `sw/` added to the include path of the program; default `none`                         |
| `MARCH`       | no       | Architecture of the compiler (`-march`); default `rv32imac_zicsr`                                    |
| `MABI`        | no       | ABI of the compiler (`-mabi`); default `ilp32`                                                       |
| `SW_PREFIX`   | no       | Prefix of the cross-compiler tools; default `riscv-none-elf-`                                        |
| `SW_CFLAGS`   | no       | Compiler options; default `-O2 -g -mcmodel=medany`                                                   |

Compiles the files of the program together with every `.c` and `.S` file of `sw/system/` (startup code, C library hooks, linker script) and, when the project has it, of `sw/drivers/` (peripheral drivers), links them against newlib-nano with `sw/system/link.ld`, and writes `<name>.elf` and `<name>.dump` (disassembly) to `projects/<PROJECT>/sim/<OUT_DIR>/sw/`. The program is named after the first file of `SW`, or after the folder when `SW` is not given. A folder that holds one program needs only `SW_DIR`; `SW` picks one program out of a folder that holds several, or lists the files of a program explicitly. A project with a `sw/boot_rom/` folder gets `boot_rom.elf` and `.dump` the same way, without the C library. The include path of a program is `sw/system/`, `sw/drivers/`, its own folder and the folders of `SW_INCLUDES`. The linker scripts go through the C preprocessor, so they can include headers.

```bash
make sw-pkg
```

Runs the project's `scripts/pkg2h.py`, if it has one, to generate the C headers that carry constants of the hardware to the software. `make sw`, `make sim-build` and `make sim` run it first, so the headers always match the hardware being built.

### Vendored sources

```bash
make vendor
```

Runs the project's `scripts/vendor.py` on every `*.vendor.hjson` manifest in the `vendor/` folders of the project (`rtl/vendor/`, `sw/vendor/`), which copies the files each one lists from its repository, at the revision it pins. A manifest sits next to the folder it fills, and can name a folder of patches to apply to it after the copy.

### Logic synthesis (Yosys + ABC, ASAP7 target)

```bash
make syn TOP_LEVEL=<top_level> OUT_DIR=<name> [CLK_PERIOD_NS=<val>] [CORNER=<TT|FF|SS>] [SETUP_MARGIN_PCT=<pct>] [DERATE=<val>] [PARAMS="KEY=VAL ..."] [DEFINES="KEY=VAL ..."] \
    [KEEP_HIERARCHY=1] [KEEP_MODULES="mod ..."] [BLACKBOX_MODULES="mod ..."] [LINK_BLACKBOXES=0] [ABC_SCRIPT=<name>] \
    [VT_SWAP=1] [FANOUT_BUF=<n>] [BUF_OUTPUTS=1] [SWAP_TNS=<pct>] [SWAP_LAST_GASP=0] [SWAP_REPAIRS=<n>] [SWAP_SIZEUP=1] \
    [IO_DELAY_PCT=<pct>] [SDC=<file>]
```

| Parameter          | Required          | Description                                                                                                                                                                                                                               |
| ------------------ | ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `TOP_LEVEL`        | yes               | RTL module to synthesize; can be any module in the hierarchy                                                                                                                                                                              |
| `OUT_DIR`          | yes               | Output subdirectory under `imp/`                                                                                                                                                                                                          |
| `CLK_PERIOD_NS`    | no (default: 1.0) | Delay target for the ABC mapper (resolved script saved as `output/abc.script`); clock of the swap step                                                                                                                                    |
| `CORNER`           | no (default: TT)  | Liberty corner of the mapping, the area report and the swap step: `TT`, `FF` or `SS`                                                                                                                                                      |
| `SETUP_MARGIN_PCT` | no (default: 0)   | Setup margin, percent of the period: ABC maps for the period × (1 − margin) / `DERATE`, and the swap step applies it as setup clock uncertainty                                                                                           |
| `DERATE`           | no (default: 1.0) | Late derate on cell and net delays: divides ABC's delay target, and the swap step times with derated delays                                                                                                                               |
| `PARAMS`           | no                | Project-specific RTL elaboration parameters                                                                                                                                                                                               |
| `DEFINES`          | no                | Project-specific preprocessor defines                                                                                                                                                                                                     |
| `KEEP_HIERARCHY`   | no (default: 0)   | Preserve every module boundary in the netlist (skips `flatten`)                                                                                                                                                                           |
| `KEEP_MODULES`     | no                | Preserve only the listed module boundaries and flatten below them                                                                                                                                                                         |
| `BLACKBOX_MODULES` | no                | Do not elaborate the listed modules; link their netlists from an earlier run                                                                                                                                                              |
| `LINK_BLACKBOXES`  | no (default: 1)   | `0` keeps the blackboxed modules as empty stubs for hierarchical `make pnr`                                                                                                                                                               |
| `ABC_SCRIPT`       | no (default: abc) | Mapping recipe, a file of `scripts/syn/`: `abc` keeps the structure of the RTL, `abc_speed` restructures it for depth first                                                                                                               |
| `VT_SWAP`          | no (default: 0)   | `1` = after Yosys, OpenROAD buffers high-fanout nets and swaps failing paths to LVT/SLVT; with `BLACKBOX_MODULES`, links `imp/<mod>_vt_syn/` first and then sizes and swaps only the parent's own cells, the linked modules left as built |
| `FANOUT_BUF`       | no (default: 16)  | Swap step: input nets above this fanout get a root buffer before repair                                                                                                                                                                   |
| `BUF_OUTPUTS`      | no (default: 0)   | Swap step: `1` adds one buffer per output port                                                                                                                                                                                            |
| `SWAP_TNS`         | no (default: 100) | Swap step: share (%) of the failing registers repaired after the worst one; `0` = the worst path only                                                                                                                                     |
| `SWAP_LAST_GASP`   | no (default: 1)   | Swap step: `0` skips the last-gasp round over the failing registers                                                                                                                                                                       |
| `SWAP_REPAIRS`     | no (default: 1)   | Swap step: cells switched per pass on the worst paths                                                                                                                                                                                     |
| `SWAP_SIZEUP`      | no (default: 0)   | Swap step: `1` also upsizes cells on the failing paths                                                                                                                                                                                    |
| `IO_DELAY_PCT`     | no (default: 0)   | Swap step: input/output delay on the data ports, percent of the period                                                                                                                                                                    |
| `SDC`              | no                | Swap step: project constraint file sourced after the generated constraints (timing budget)                                                                                                                                                |

Outputs go to `projects/<PROJECT>/imp/<OUT_DIR>/`. Every `.sv` and `.v` file under `rtl/` is read. In the netlist every constant is driven by a tie cell, so the steps that follow, OpenROAD among them, keep it.

#### Netlist hierarchy

| Mode               | Netlist                               | `report/area.rpt`                 |
| ------------------ | ------------------------------------- | --------------------------------- |
| default            | fully flat                            | one number                        |
| `KEEP_HIERARCHY=1` | every module boundary                 | every module                      |
| `KEEP_MODULES`     | listed modules only, flat inside each | top + listed modules              |
| `BLACKBOX_MODULES` | one shared module per listed name     | top + one entry per linked module |

The netlist of the BLACKBOX_MODULES is read from `imp/<mod>_syn/output/netlist.v` (or, failing that, `imp/<mod>/output/netlist.v`) and the run fails if neither exists — so name the block's own synthesis run `OUT_DIR=<mod>_syn`. With `VT_SWAP=1`, `imp/<mod>_vt_syn/output/netlist.v` comes first, so name a block's swapped run `OUT_DIR=<mod>_vt_syn`. A linked module is not resynthesized, so its area is exactly the one from its own run — rerun the first pass after changing its RTL.

### Post-synthesis static timing analysis (OpenSTA)

```bash
make post-syn-sta TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<netlist_dir> [VT_SWAP=1] \
    [CORNER=<TT|FF|SS>] [SETUP_MARGIN_PCT=<pct>] [DERATE=<val>]
```

| Parameter          | Required          | Description                                                                                         |
| ------------------ | ----------------- | --------------------------------------------------------------------------------------------------- |
| `TOP_LEVEL`        | yes               | RTL module name                                                                                     |
| `CLK_PERIOD_NS`    | yes               | Clock period in nanoseconds                                                                         |
| `OUT_DIR`          | yes               | Output subdirectory under `imp/`                                                                    |
| `NETLIST_DIR`      | yes               | Directory containing the synthesized netlist from `make syn`                                        |
| `VT_SWAP`          | no                | `1` also loads the LVT and SLVT libraries, for a netlist from a `VT_SWAP=1` synthesis               |
| `CORNER`           | no (default: TT)  | Liberty corner of the analysis: `TT`, `FF` or `SS`                                                  |
| `SETUP_MARGIN_PCT` | no (default: 0)   | Setup clock uncertainty, percent of the period (the budget of a `make syn` run with the same value) |
| `DERATE`           | no (default: 1.0) | Late derate on cell and net delays                                                                  |

Outputs go to `projects/<PROJECT>/imp/<OUT_DIR>/`.

### Post-synthesis gate-level simulation

```bash
make post-syn-sim TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<netlist_dir> \
    [TB=<testbench>] [PARAMS="KEY=VAL ..."] [VCD=1] [VT_SWAP=1] \
    [SIM_RTL=1] [DEFINES="KEY=VAL ..."] [SW_DIR=<dir>] [SW="file ..."] [SIM_ARGS="arg ..."]
```

| Parameter       | Required | Description                                                                                          |
| --------------- | -------- | ---------------------------------------------------------------------------------------------------- |
| `TOP_LEVEL`     | yes      | RTL module to simulate                                                                               |
| `CLK_PERIOD_NS` | yes      | Clock period in nanoseconds                                                                          |
| `OUT_DIR`       | yes      | Output subdirectory under `sim/`                                                                     |
| `NETLIST_DIR`   | yes      | Directory containing the synthesized netlist from `make syn`                                         |
| `TB`            | no       | Testbench module to run; default `tb_<top_level>`                                                    |
| `PARAMS`        | no       | Project-specific RTL elaboration parameters                                                          |
| `VCD`           | no       | `1` dumps `activity.vcd`; default `0`. Required by `post-syn-dpa`                                    |
| `BUILD_JOBS`    | no       | Parallel compile jobs for Verilator; default `0`, every core. Lower it on a large gate-level netlist |
| `VT_SWAP`       | no       | `1` simulates the LVT and SLVT cells of a netlist from a `VT_SWAP=1` synthesis with the RVT models   |
| `SIM_RTL`       | no       | `1` simulates the netlist inside the RTL design of `TOP_LEVEL`; default `0`                          |
| `DEFINES`       | no       | With `SIM_RTL=1`: the defines of the RTL, the same the netlist was synthesized with                  |
| `SW_DIR`, `SW`  | no       | With `SIM_RTL=1`: the program to build and run, as for `make sim`                                    |
| `SIM_ARGS`      | no       | With `SIM_RTL=1`: arguments passed to the simulator                                                  |

Outputs go to `projects/<PROJECT>/sim/<OUT_DIR>/`. Compiles the testbench with the `POST_SYN_SIM` compile-time flag, which the bench uses to instantiate the synthesized netlist instead of the RTL. Synthesis flattens unpacked array ports into single vectors and drops parameters, so a bench that drives such a top-level needs a `POST_SYN_SIM` branch that instantiates the DUT without parameters and wires the flat ports.

With `SIM_RTL=1` the netlist is a block inside the RTL design instead: `TOP_LEVEL` is the RTL top (with its testbench), `NETLIST_DIR` the synthesis of one of its modules. The simulator is built as by `make sim`, with the netlist and the cell models added and the RTL of every module the netlist defines left out, so the same testbench, C++ top, `DEFINES`, program (`SW_DIR`, `SW`, `MARCH`, `MABI`) and `SIM_ARGS` apply, and the run writes to `output/` as in `make sim`. The testbench needs no gate-level branch when the block keeps its port names; struct ports become vectors of the same width and still connect. Run it at the clock period of the synthesis: the toggle rates in the VCD scale with it.

The ASAP7 sequential cells are read from `scripts/post-syn-sim/asap7_seq_behav.v` rather than from the PDK, because Verilator does not implement the 1995 UDP tables the PDK models are built on and miscompiles them silently. Add a model there if `dfflibmap` ever emits a cell it does not cover.

### Post-synthesis dynamic power analysis (OpenSTA)

```bash
make post-syn-dpa TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<netlist_dir> VCD_DIR=<vcd_dir> \
    [TB=<testbench>] [VCD_SCOPE=<path>] [KEEP_HIERARCHY=1] [KEEP_MODULES="mod ..."] [BLACKBOX_MODULES="mod ..."] [VT_SWAP=1] [CORNER=<TT|FF|SS>]
```

| Parameter          | Required         | Description                                                                           |
| ------------------ | ---------------- | ------------------------------------------------------------------------------------- |
| `TOP_LEVEL`        | yes              | RTL module name                                                                       |
| `CLK_PERIOD_NS`    | yes              | Clock period in nanoseconds                                                           |
| `OUT_DIR`          | yes              | Output subdirectory under `imp/`                                                      |
| `NETLIST_DIR`      | yes              | Directory containing the synthesized netlist from `make syn`                          |
| `VCD_DIR`          | yes              | Directory containing `activity.vcd` from `make post-syn-sim VCD=1`                    |
| `TB`               | no               | Testbench module the VCD was dumped from; default `tb_<top_level>`                    |
| `VCD_SCOPE`        | no               | Instance of the netlist in the VCD, `/`-separated; default `<TB>/dut`                 |
| `KEEP_HIERARCHY`   | no (default: 0)  | Also generate `power_hierarchy.rpt` with a per-instance breakdown                     |
| `KEEP_MODULES`     | no               | Same effect as `KEEP_HIERARCHY=1` on the report; pass the value used at synthesis     |
| `BLACKBOX_MODULES` | no               | Same effect as `KEEP_HIERARCHY=1` on the report; pass the value used at synthesis     |
| `VT_SWAP`          | no               | `1` also loads the LVT and SLVT libraries, for a netlist from a `VT_SWAP=1` synthesis |
| `CORNER`           | no (default: TT) | Liberty corner of the power tables: `TT`, `FF` or `SS`                                |

Outputs go to `projects/<PROJECT>/imp/<OUT_DIR>/`. The VCD is annotated onto the scope `VCD_SCOPE`, by default `<TB>/dut`, so the testbench must name its DUT instance `dut`. For a netlist simulated inside the RTL design (`SIM_RTL=1`), `TOP_LEVEL` is the netlist's module and `VCD_SCOPE` its full instance path, for example `tb_top/dut/cpu_i`. `report/vcd_annotated.rpt` and `report/vcd_unannotated.rpt` list how many pins were annotated — a low count means the scope did not match and the power numbers are estimates, not measurements.

The per-instance report needs a netlist with module boundaries, so pass the same hierarchy parameters that were used for `make syn`.

### Place-and-route (OpenROAD, ASAP7 target)

```bash
make pnr TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<netlist_dir> \
    [CORE_UTIL=<pct>] [ASPECT_RATIO=<val>] [CORE_MARGIN=<um>] [PLACE_DENSITY=<val>] [CELL_PAD=<sites>] [INIT_DENSITY_PENALTY=<val>] \
    [MAX_ROUTE_LAYER=<layer>] [MIN_CLK_LAYER=<layer>] [CLK_UNCERTAINTY_PS=<val>] [CORNER=<TT|FF|SS>] [PNR_STEP=<stage>] [PNR_THREADS=<n>] [PNR_REPAIR=0] [ALLOW_CONGESTION=1] [DROUTE_END_ITER=<n>] \
    [MACRO_DIRS="dir ..."] [FLOORPLAN=<file>] [MACRO_CHANNEL=<um>] [MACRO_CHANNEL_Y=<um>] [PDN=<file>] \
    [PINS=<file>] [PIN_LAYERS_HOR="layer ..."] [PIN_LAYERS_VER="layer ..."] [PIN_ARGS="flags"] [IO_DELAY_PCT=<pct>] [SDC=<file>]
```

| Parameter              | Required           | Description                                                                                                                                                              |
| ---------------------- | ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `TOP_LEVEL`            | yes                | Module to place-and-route (must match the netlist top)                                                                                                                   |
| `CLK_PERIOD_NS`        | yes                | Clock period in nanoseconds                                                                                                                                              |
| `OUT_DIR`              | yes                | Output subdirectory under `imp/`                                                                                                                                         |
| `NETLIST_DIR`          | yes                | Directory containing the flat netlist from `make syn`                                                                                                                    |
| `CORE_UTIL`            | no (default: 40)   | Core utilization percentage; the die area derives from it                                                                                                                |
| `ASPECT_RATIO`         | no (default: 1.0)  | Core height/width ratio                                                                                                                                                  |
| `CORE_MARGIN`          | no (default: 2)    | Core-to-die margin in µm                                                                                                                                                 |
| `PLACE_DENSITY`        | no (default: 0.60) | Global placement target density                                                                                                                                          |
| `CELL_PAD`             | no (default: 0)    | Empty sites kept free to the right of every cell in placement; `1` relieves pin-access congestion at the cost of a few percent of wire; counts toward the density        |
| `INIT_DENSITY_PENALTY` | no (default: none) | Starting weight of the density term in global placement; `none` keeps the tool default. A solver setting: raise it slightly (e.g. `2e-4`) when global placement diverges |
| `MAX_ROUTE_LAYER`      | no (default: M7)   | Top signal-routing layer; `M5` when hardening a tile (with the tile PDN) so M6/M7 stay free for the parent; `M4` on the `smic-n3` stack                                  |
| `MIN_CLK_LAYER`        | no (default: M4)   | Lowest clock-routing layer; must lie below `MAX_ROUTE_LAYER`, so `M3` for a tile capped at `M4`                                                                          |
| `CLK_UNCERTAINTY_PS`   | no (default: 0)    | Clock uncertainty in picoseconds                                                                                                                                         |
| `CORNER`               | no (default: TT)   | Liberty corner of every stage: `TT`, `FF` or `SS` (RVT cells)                                                                                                            |
| `PNR_STEP`             | no (default: all)  | `all` = full clean run; a stage name re-runs only that stage                                                                                                             |
| `PNR_THREADS`          | no (default: 0)    | OpenROAD thread count; `0` = all cores                                                                                                                                   |
| `PNR_REPAIR`           | no (default: 1)    | `0` skips design and timing repair (routability-only run: no buffering/sizing, single global route)                                                                      |
| `ALLOW_CONGESTION`     | no (default: 0)    | `1` lets global routing hand a plan with residual overflow to detailed routing instead of stopping; for a design that misses by a few tiles                              |
| `DROUTE_END_ITER`      | no (default: -1)   | Stops detailed routing after that many iterations and keeps the layout as it stands, violations included; `-1` runs to completion                                        |
| `MACRO_DIRS`           | no                 | Run dirs of hardened blocks to bind as hard macros                                                                                                                       |
| `MACRO_CHANNEL`        | no                 | Gap in µm between macro columns; read by the project floorplan file (wider = easier routing, larger die)                                                                 |
| `MACRO_CHANNEL_Y`      | no                 | Gap in µm between adjacent macro rows; defaults to `MACRO_CHANNEL`                                                                                                       |
| `FLOORPLAN`            | no                 | Project TCL placing the macros (`place_macro` per instance)                                                                                                              |
| `PDN`                  | no                 | PDN strategy override (macro runs default to `pdn_macro.tcl`); the `smic-n3` stack has its own tile and macro files                                                      |
| `PINS`                 | no                 | Project TCL of `set_io_pin_constraint` rules (edges, order), sourced at floorplan and kept by the checkpoints                                                            |
| `PIN_LAYERS_HOR`       | no (default: M4)   | Pin layers for the left/right edges; a space-separated list doubles the pin slots                                                                                        |
| `PIN_LAYERS_VER`       | no (default: M5)   | Pin layers for the top/bottom edges; a space-separated list doubles the pin slots; `M3` for a tile capped at `M4`                                                        |
| `PIN_ARGS`             | no                 | Extra `place_pins` flags, e.g. `"-min_distance 2 -min_distance_in_tracks -corner_avoidance 2"`                                                                           |
| `IO_DELAY_PCT`         | no (default: 0)    | Input/output delay on the data ports, percent of the period; set it when hardening a block for a parent                                                                  |
| `SDC`                  | no                 | Project TCL of extra constraints sourced after the generated ones (e.g. per-port I/O budgets)                                                                            |

The flow is six stages, each an independent `openroad` process chained through ODB checkpoints: `1_floorplan`, `2_place`, `3_cts`, `4_route`, `5_final`, `6_gds` (KLayout merge). ICG clock gates from synthesis are placed, routed and balanced by CTS.

Outputs go to `projects/<PROJECT>/imp/<OUT_DIR>/`: the layout (`output/design.def/.odb/.gds`), the routed `output/netlist.v` and parasitics `output/netlist.spef` consumed by the `post-pnr-*` flows, the hard-macro abstracts (`output/abstract.lef`, `output/timing_model.lib`), per-stage checkpoints/logs, and the reports (per-stage timing/area, `route_drc.rpt` — must be empty — plus critical paths, WNS/TNS, clock skew, power, design area).

Any database of a run opens in the OpenROAD GUI with `make open-odb OUT_DIR=<pnr_dir> [ODB=<name>]`: `ODB` is the file name under `output/` without its extension, `design` by default, or a stage checkpoint such as `2_place` or `4_route`.

#### Hierarchical place-and-route (hard macros)

1. Harden each block: `make pnr TOP_LEVEL=<block> ... MAX_ROUTE_LAYER=M5 PDN=scripts/pnr/pdn_tile.tcl [PINS=<file>] [SDC=<file>]`. The block then obstructs M1–M5 only and exposes its M5 straps as power pins, leaving M6 for the parent's power mesh over the macros and M7 (and above) for its routing; `PINS` fixes which edge each bus lands on and `SDC` gives the inputs a delay budget for the parent's wires (combinational blocks are fine — CTS skips itself).
2. Synthesize the parent with empty stubs: `make syn TOP_LEVEL=<top> BLACKBOX_MODULES="<block> ..." LINK_BLACKBOXES=0 ...`.
3. Implement the parent: `make pnr ... MACRO_DIRS="<block_dir> ..." FLOORPLAN=<file> [MACRO_CHANNEL=<um> MACRO_CHANNEL_Y=<um>] [PINS=<file>]`, where the floorplan file places each macro (`place_macro -macro_name <inst> -location {x y} -orientation R0`) and the pin file can read the placed macros to align the boundary pins with them.

On the `smic-n3` metal stack (`BEOL=smic-n3`) the first coarse layer is M4 instead of M5, so everything sits one layer lower. Harden a block with `MAX_ROUTE_LAYER=M4 MIN_CLK_LAYER=M3 PIN_LAYERS_VER=M3 PDN=scripts/pnr/pdn_tile_smic-n3.tcl`: it obstructs M1–M4 only and exposes horizontal M4 straps as power pins, tied to the cell rails by vertical M3 straps, since M4 runs parallel to the rails. Implement the parent with `PDN=scripts/pnr/pdn_macro_smic-n3.tcl`, whose vertical M5 straps run over the macros and drop onto their M4 pins, and with `MAX_ROUTE_LAYER` up to `M10`. The default macro PDN is the ASAP7 one, so on this stack `PDN` has to be given. The template's [example project](https://github.com/simone-machetti/rtl-sandbox-template/blob/main/projects/example/README.md) runs both recipes.

The `post-pnr-*` steps take the same `MACRO_DIRS`: STA uses the blocks' timing models, simulation compiles their routed netlists, and DPA analyzes the blocks in full — `power_summary.rpt` is the true total and `power_macros.rpt` breaks out each macro's in-system power. Note: `route_drc.rpt` may show a few `Lef58EolKeepOut` markers at macro pins — false positives of the abstract (the merged GDS metal is continuous there).

### Post-place-and-route static timing analysis (OpenSTA)

```bash
make post-pnr-sta TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<pnr_dir> [MACRO_DIRS="dir ..."] [CORNER=<TT|FF|SS>]
```

Same interface and reports as `make post-syn-sta`, but `NETLIST_DIR` points at a `make pnr` run: the routed `netlist.v` is linked and `netlist.spef` is read, so timing is parasitics-accurate with propagated clocks.

### Post-place-and-route gate-level simulation

```bash
make post-pnr-sim TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<pnr_dir> \
    [TB=<testbench>] [PARAMS="KEY=VAL ..."] [VCD=1] [MACRO_DIRS="dir ..."] \
    [SIM_RTL=1] [DEFINES="KEY=VAL ..."] [SW_DIR=<dir>] [SW="file ..."] [SIM_ARGS="arg ..."]
```

Same interface and testbench conventions as `make post-syn-sim`, `SIM_RTL=1` included, (including the `POST_SYN_SIM` compile-time flag), but simulates the routed netlist from a `make pnr` run. Pass `VCD=1` to dump the `activity.vcd` consumed by `make post-pnr-dpa`.

### Post-place-and-route dynamic power analysis (OpenSTA)

```bash
make post-pnr-dpa TOP_LEVEL=<top_level> CLK_PERIOD_NS=<val> OUT_DIR=<name> NETLIST_DIR=<pnr_dir> VCD_DIR=<vcd_dir> \
    [TB=<testbench>] [VCD_SCOPE=<path>] [MACRO_DIRS="dir ..."] [CORNER=<TT|FF|SS>]
```

Same interface as `make post-syn-dpa`, `VCD_SCOPE` included, but `NETLIST_DIR` points at a `make pnr` run: the routed netlist and `netlist.spef` are read, so power is parasitics-accurate. With `MACRO_DIRS`, the hardened blocks are analyzed in full and `power_macros.rpt` reports each macro's in-system power.

### Experiment automation

Project-specific automation — synthesis sweeps, result extraction, and chart/table generation — lives under `projects/<PROJECT>/scripts/`. These are plain, self-contained scripts, **run directly** rather than through `make`:

```bash
bash projects/<PROJECT>/scripts/<sweep>.sh # drive a batch of make syn/sim runs
```

Each script embeds or reads the data it needs and chooses where to write its results; see the project's own README for the experiments it provides.

### Cleanup

```bash
make clean-sim OUT_DIR=<name> # remove one simulation run
make clean-imp OUT_DIR=<name> # remove one synthesis/P&R/STA/DPA run
make clean-all                # remove all sim/ and imp/ directories
```

### Make-level parameters reference

| Parameter              | Make targets                    | Values                            | Description                                                                                                 |
| ---------------------- | ------------------------------- | --------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `PROJECT`              | all                             | project name                      | Required. Project under `projects/` to operate on (no default)                                              |
| `BEOL`                 | pnr                             | stack name (default: `asap7`)     | Metal stack of the run, `$PDK_HOME/beol/<name>`; `asap7` = the stock stack of the cell library              |
| `TOP_LEVEL`            | all except init and clean-*     | module name                       | RTL module to build/simulate; can be any module in the hierarchy                                            |
| `TB`                   | sim, post-*-sim, post-*-dpa     | testbench module name             | Testbench to run (default `tb_$(TOP_LEVEL)`)                                                                |
| `CLK_PERIOD_NS`        | all except init and clean-*     | e.g. `1.0`                        | Clock period in nanoseconds (for `syn`: the ABC delay target, default `1.0`)                                |
| `CORNER`               | all but sim and post-*-sim      | `TT` (default), `FF`, `SS`        | Liberty corner every timing and power step reads (ASAP7 RVT, LVT and SLVT sets)                             |
| `SETUP_MARGIN_PCT`     | syn, post-syn-sta               | percent (default: `0`)            | Setup clock uncertainty as a share of the period (swap step and post-syn STA; lowers ABC's delay target)    |
| `DERATE`               | syn, post-syn-sta               | factor (default: `1.0`)           | Late derate on cell and net delays (swap step and post-syn STA; lowers ABC's delay target)                  |
| `OUT_DIR`              | all except clean-all            | directory name                    | Output subdirectory under `sim/` or `imp/`                                                                  |
| `NETLIST_DIR`          | pnr, post-syn-*, post-pnr-*     | e.g. `syn_<top>`                  | Netlist run to consume (`make syn` for pnr/post-syn-*, `make pnr` for post-pnr-*)                           |
| `VCD_DIR`              | post-syn-dpa, post-pnr-dpa      | e.g. `sim_<top>`                  | Directory containing `activity.vcd` from the matching gate-level simulation                                 |
| `VCD_SCOPE`            | post-syn-dpa, post-pnr-dpa      | default `<TB>/dut`                | Instance of the netlist in the VCD, `/`-separated                                                           |
| `PARAMS`               | sim, syn, post-*-sim            | `"KEY=VAL ..."`                   | Project-specific RTL elaboration parameters                                                                 |
| `VCD`                  | sim, post-*-sim                 | `0` (default), `1`                | Enable Verilator tracing and dump `activity.vcd`                                                            |
| `SIM_RTL`              | post-syn-sim, post-pnr-sim      | `0` (default), `1`                | Simulate the netlist inside the RTL design of `TOP_LEVEL`                                                   |
| `BUILD_JOBS`           | sim, post-syn-sim, post-pnr-sim | count (default: `0` = every core) | Parallel compile jobs for Verilator; lower it on large gate-level netlists to bound the compile memory      |
| `DEFINES`              | sim, sim-build, syn, post-*-sim | `"KEY=VAL ..."`                   | Project-specific preprocessor defines                                                                       |
| `SW_DIR`               | sw, sim, sim-run, post-*-sim    | folder (default: `none`)          | Folder of the program under `sw/`; `sim` and `sim-run` build it first and hand it to the testbench          |
| `SW`                   | sw, sim, sim-run, post-*-sim    | `"file ..."` (default: `none`)    | Source files of `SW_DIR` to build, without extension; `none` = every file of the folder                     |
| `SW_INCLUDES`          | sw, sim, sim-run, post-*-sim    | `"folder ..."` (default: `none`)  | Folders under `sw/` added to the include path of the program                                                |
| `SIM_ARGS`             | sim, sim-run, post-*-sim        | `"arg ..."` (default: `none`)     | Arguments passed to the simulator when it runs                                                              |
| `MARCH`                | sw, sim, sim-run, post-*-sim    | default: `rv32imac_zicsr`         | Architecture of the compiler (`-march`)                                                                     |
| `MABI`                 | sw, sim, sim-run, post-*-sim    | default: `ilp32`                  | ABI of the compiler (`-mabi`)                                                                               |
| `SW_PREFIX`            | sw, sim, sim-run, post-*-sim    | default: `riscv-none-elf-`        | Prefix of the cross-compiler tools                                                                          |
| `SW_CFLAGS`            | sw, sim, sim-run, post-*-sim    | default: `-O2 -g -mcmodel=medany` | Compiler options                                                                                            |
| `KEEP_HIERARCHY`       | syn, post-syn-dpa               | `0` (default), `1`                | Preserve module boundaries in the netlist                                                                   |
| `KEEP_MODULES`         | syn, post-syn-dpa               | `"mod ..."` (default: `none`)     | Preserve only the listed module boundaries and flatten everything below them                                |
| `BLACKBOX_MODULES`     | syn, post-syn-dpa               | `"mod ..."` (default: `none`)     | Do not elaborate the listed modules; link their netlists from an earlier run                                |
| `LINK_BLACKBOXES`      | syn                             | `1` (default), `0`                | `0` keeps blackboxed modules as empty stubs for hierarchical P&R                                            |
| `CORE_UTIL`            | pnr                             | percent (default: `40`)           | Core utilization for the floorplan; die area derives from it                                                |
| `ASPECT_RATIO`         | pnr                             | ratio (default: `1.0`)            | Core height/width ratio                                                                                     |
| `CORE_MARGIN`          | pnr                             | µm (default: `2`)                 | Margin between core area and die edge                                                                       |
| `PLACE_DENSITY`        | pnr                             | 0–1 (default: `0.60`)             | Global placement target density                                                                             |
| `CELL_PAD`             | pnr                             | sites (default: `0`)              | Placement padding per cell; `1` for congested blocks, with `PLACE_DENSITY` raised to cover the padded area  |
| `INIT_DENSITY_PENALTY` | pnr                             | value (default: `none`)           | Initial density penalty of global placement; `none` = tool default. Raise it slightly if placement diverges |
| `MAX_ROUTE_LAYER`      | pnr                             | layer (default: `M7`)             | Top signal-routing layer; `M5` when hardening a tile keeps M6/M7 free for the parent                        |
| `MIN_CLK_LAYER`        | pnr                             | layer (default: `M4`)             | Lowest clock-routing layer; `M3` for a tile capped at `M4` on the `smic-n3` stack                           |
| `CLK_UNCERTAINTY_PS`   | pnr                             | ps (default: `0`)                 | Clock uncertainty applied to the clocks                                                                     |
| `PNR_STEP`             | pnr                             | `all` (default) or a stage name   | `all` = full clean run; a stage name re-runs that stage from the previous checkpoint                        |
| `PNR_THREADS`          | pnr                             | `0` (default) or thread count     | OpenROAD thread count; `0` = all cores. Fewer route threads lower the memory peak                           |
| `PNR_REPAIR`           | pnr                             | `1` (default), `0`                | `0` = routability-only run: skips design/timing repair, keeps the netlist unbuffered                        |
| `ALLOW_CONGESTION`     | pnr                             | `0` (default), `1`                | `1` = continue to detailed routing with residual global-route overflow instead of stopping                  |
| `DROUTE_END_ITER`      | pnr                             | count (default: `-1` = no cap)    | Stop detailed routing after that many iterations, keeping the partial layout and its DRC report             |
| `MACRO_DIRS`           | pnr, post-pnr-*                 | `"dir ..."` (default: `none`)     | Hardened-block run dirs to bind as hard macros                                                              |
| `MACRO_CHANNEL`        | pnr                             | µm (default: `10`)                | Gap between adjacent macro columns, used by the project floorplan file                                      |
| `MACRO_CHANNEL_Y`      | pnr                             | µm (default: `MACRO_CHANNEL`)     | Gap between adjacent macro rows, used by the project floorplan file                                         |
| `FLOORPLAN`            | pnr                             | path (default: `none`)            | Project-owned macro-placement TCL sourced after the floorplan                                               |
| `PDN`                  | pnr                             | path (default: `none`)            | PDN strategy override (macro runs default to `scripts/pnr/pdn_macro.tcl`)                                   |
| `PINS`                 | pnr                             | path (default: `none`)            | Project-owned pin-constraint TCL sourced at floorplan (kept by the checkpoints)                             |
| `PIN_LAYERS_HOR`       | pnr                             | layers (default: `M4`)            | Pin layers for the left/right edges (space-separated list allowed)                                          |
| `PIN_LAYERS_VER`       | pnr                             | layers (default: `M5`)            | Pin layers for the top/bottom edges (space-separated list allowed)                                          |
| `PIN_ARGS`             | pnr                             | flags (default: `none`)           | Extra flags passed through to `place_pins`                                                                  |
| `IO_DELAY_PCT`         | pnr, post-*-sta, post-*-dpa     | percent (default: `0`)            | Input/output delay on the data ports as a percentage of the period (hardening budget)                       |
| `SDC`                  | pnr, post-*-sta, post-*-dpa     | path (default: `none`)            | Project-owned constraint additions sourced after the generated constraints                                  |
| `ODB`                  | open-odb                        | name (default: `design`)          | Database under `output/` to open in the GUI, without the `.odb` extension                                   |

## License

Copyright 2026 Simone Machetti. Released under the [Apache License 2.0](LICENSE); every source file carries an `SPDX-License-Identifier: Apache-2.0` line in its header. The KLayout streaming script `scripts/pnr/def2stream.py` is copied verbatim from [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts) and keeps its BSD-3-Clause license, as noted in its header. The EDA tools and the ASAP7 PDK are not part of this repository and come under their own licenses.
