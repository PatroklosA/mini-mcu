# Pre-synthesis simulation

The first step of the pipeline: proving the RTL functionally correct before anything downstream spends effort on it, and producing the switching-activity traces power analysis will later consume.

## Inputs and outputs

**Inputs**

- RTL files `.sv` and `.v` (`projects/<project>/rtl/`), all compiled, packages first in dependency order
- Testbench `.sv` (`projects/<project>/tb/tb_<top>.sv`), and optionally a C++ top next to it (`tb/tb_<top>.cpp`)
- Lint waivers `.vlt`
- Program sources (`projects/<project>/sw/`), with `SW_DIR`
- Make parameters: `PROJECT`, `TOP_LEVEL`, `CLK_PERIOD_NS`, `OUT_DIR` (required); `TB`, `PARAMS`, `DEFINES`, `VCD`, `BUILD_JOBS`, `SIM_ARGS`, and for the program `SW_DIR`, `SW`, `SW_INCLUDES`, `MARCH`, `MABI`, `SW_PREFIX`, `SW_CFLAGS` (optional)

**Outputs**

- Simulation binary + logs (`compile.log`, `run.log`)
- Program images, with `SW_DIR` (`sw/<name>.elf`, `.dump`)
- Switching activity `.vcd` (with `VCD=1`)

## Theory

Two families of logic simulators exist. **Event-driven** simulators (the classic commercial tools) schedule every signal change as an event, support the full IEEE 4-state semantics (`0/1/X/Z`) and delay annotation. **Compiled/cycle-oriented** simulators translate the design into optimized C++ and evaluate it clock by clock — orders of magnitude faster, at the cost of restricted semantics. Verilator is the leading open-source member of the second family; in its modern `--timing` mode it also handles delays and event controls in *testbench* code (`#(...)` waits, `@(posedge ...)`), which is what allows a plain SystemVerilog bench to drive it without a C++ harness.

A **VCD** (value change dump) records every transition of the traced signals over time. It is both a debugging artifact (waveform viewing) and, in this flow, the input to dynamic power analysis: transition counts per net are exactly what power estimation needs ([04_post_syn_dpa.md](04_post_syn_dpa.md)). Tracing is expensive — it can dominate runtime and produce very large files — hence off by default.

The testbench convention this flow assumes: a self-checking bench named `tb_<top_level>` that instantiates the design, generates stimuli, checks responses against a golden model, ends with `$finish`, and (for the power path) names its DUT instance `dut` and dumps `activity.vcd` under `` `ifdef VCD ``.

## Implementation walkthrough

The step is two scripts, each behind its own target: `scripts/sim/build.sh` compiles the simulator (`make sim-build`) and `scripts/sim/run.sh` runs it (`make sim-run`). `make sim` does both. The split lets one build serve many runs: what a run reads when it starts, such as a program, can change without recompiling.

`scripts/sim/build.sh`, block by block:

```bash
set -euo pipefail

PROJ="${REPO_HOME}/projects/${SEL_PROJECT}"
SIM="${PROJ}/sim/${SEL_OUT_DIR}"
```

Strict bash mode (any failing command aborts the run, pipes included) and the run directory, resolved from the exported make parameters.

```bash
g_flags=()
if [ "${SEL_PARAMS}" != "none" ]; then
    for param in ${SEL_PARAMS}; do
        g_flags+=("-G${param}")
    done
fi

d_flags=()
if [ "${SEL_DEFINES}" != "none" ]; then
    for define in ${SEL_DEFINES}; do
        d_flags+=("-D${define}")
    done
fi
```

Elaboration parameters and preprocessor defines. Each `KEY=VAL` from `PARAMS` becomes a Verilator `-GKEY=VAL`, overriding a top-level SystemVerilog `parameter` — how one testbench/top pair serves a whole family of design sizes. Each `KEY=VAL` from `DEFINES` becomes a `-DKEY=VAL`: the way to configure a design whose settings live in packages, which a parameter of the top cannot reach.

```bash
inc_flags=()
while IFS= read -r d; do
    inc_flags+=(-I"$d")
done < <(find "${PROJ}/rtl" -type d | sort)

vlt_files=()
while IFS= read -r f; do
    vlt_files+=("$f")
done < <(find "${PROJ}/rtl" -name "*.vlt" | sort)
```

Every directory under `rtl/` becomes an include path, and any `.vlt` files are collected: Verilator *configuration* files carrying lint waivers and tracing rules, keeping pragma noise out of the RTL itself.

```bash
gls_files=()
gls_flags=()
if [ -n "${SEL_GLS_FILELIST:-}" ]; then
    gls_files=("${SEL_GLS_FILELIST}")
    gls_flags=(-DPOST_SYN_SIM --x-initial fast --x-assign fast --output-split 20000
               -Wno-SPECIFYIGN -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNDRIVEN
               -f "${SEL_GLS_FILELIST}")
fi

src_files=()
while IFS= read -r f; do
    src_files+=("$f")
done < <(python3 "${REPO_HOME}/scripts/sim/sources.py" "${PROJ}/rtl" "${gls_files[@]}")
```

The source list. Verilator finds a module on its own only in a file of the same name, and needs a package compiled before whatever uses it. `sources.py` therefore lists every `.sv` and `.v` file under `rtl/`, with the files that hold packages first, ordered so that each package comes after the packages it refers to. A project needs no file list.

The gate-level part is empty in a normal run. A gate-level simulation of a block inside the RTL design (`make post-syn-sim SIM_RTL=1`, see [02_post_syn_sim.md](02_post_syn_sim.md)) sets `SEL_GLS_FILELIST` to its list of cell models and netlists: the build reads it, adds the gate-level options, and `sources.py` leaves out the RTL files that define a module the netlist also defines.

```bash
main_flags=(--binary)
if [ -f "${PROJ}/tb/${SEL_TB}.cpp" ]; then
    main_flags=(--cc --exe --build "${PROJ}/tb/${SEL_TB}.cpp")
fi
```

The main loop of the simulator. By default it is generated (`--binary`: a standalone executable, no hand-written C++). A project that needs its own, for example to connect the simulation to a program outside it, puts a C++ top next to the testbench, `tb/<testbench>.cpp`, and the simulator is built with that file.

```bash
trace_flags=()
if [ "${SEL_VCD:-0}" = "1" ]; then
    trace_flags=(--trace --trace-max-array 0 --trace-max-width 0 --output-split 20000 -DVCD)
    if [ -n "${SEL_GLS_FILELIST:-}" ]; then
        trace_flags+=(--trace-underscore)
    fi
fi
```

Tracing is opt-in. `--trace` compiles VCD instrumentation in; the two `-max` options remove Verilator's default width/array tracing limits (wide datapaths would otherwise silently vanish from the dump); `--output-split` splits the generated C++ into smaller files so the C compiler copes with instrumented large designs; `-DVCD` activates the bench's dump block.

```bash
verilator \
    -sv \
    --build-jobs "${SEL_BUILD_JOBS}" \
    "${main_flags[@]}" \
    --timing \
    "${trace_flags[@]}" \
    -Wall \
    -Wno-fatal \
    -DCLK_PERIOD_NS="${SEL_CLK_PERIOD_NS}" \
    "${g_flags[@]}" \
    "${d_flags[@]}" \
    "${inc_flags[@]}" \
    "${vlt_files[@]}" \
    "${src_files[@]}" \
    "${gls_flags[@]}" \
    --top-module "${SEL_TB}" \
    "${PROJ}/tb/${SEL_TB}.sv" \
    -Mdir "${SIM}/build/obj_dir" \
    -o "${SIM}/build/simv" \
    | tee "${SIM}/output/compile.log"
```

The single compile-and-build call: SystemVerilog mode, parallel C++ build (`--build-jobs 0` = all cores), `--timing` (support the bench's delay/event constructs), full lint (`-Wall`) demoted to warnings (`-Wno-fatal` — the flow's RTL is expected lint-clean, but a warning must not block a run), the clock period handed to the bench as a define, and the testbench as the top module.

`scripts/sim/run.sh`:

```bash
run_args=()
if [ "${SEL_SW_DIR}" != "none" ]; then
    run_args+=("+SW_BUILD_DIR=${SIM}/sw" "+SW=${SEL_SW_NAME}")
fi

if [ "${SEL_SIM_ARGS}" != "none" ]; then
    for arg in ${SEL_SIM_ARGS}; do
        run_args+=("${arg}")
    done
fi
```

The arguments of the run. With `SW_DIR` the Makefile has first built a program (`scripts/sw/run.sh`, see the root README), and the testbench receives the folder of its images and its name as plusargs. `SIM_ARGS` passes any further argument through, for the testbench or the C++ top.

```bash
cd "${SIM}/output"

exec "${SIM}/build/simv" "${run_args[@]}" "$@" \
    | tee "${SIM}/output/run.log"
```

Runs the simulation in the output folder of the run, so every file it writes (`activity.vcd`, traces) lands there, teeing the bench's output to `run.log`.

## Design space

- **Simulator choice.** Event-driven simulators (Icarus open-source; Questa/VCS/Xcelium commercial) offer 4-state X-propagation semantics and SDF back-annotation, at far lower speed. Verilator's 2-state model means uninitialized-signal bugs may hide; the flow accepts this for speed and revisits X-behavior at gate level ([02_post_syn_sim.md](02_post_syn_sim.md)).
- **Tracing format.** FST (Verilator's `--trace-fst`) is far smaller than VCD and loads faster in viewers — but the power-analysis step consumes VCD, so VCD stays the flow's interchange format.
- **Scope-limited tracing** (dumping only the DUT rather than everything) trades debug visibility for speed/size; the bench's `$dumpvars` target controls it.
- **Verification depth.** The flow's convention is directed + constrained-random self-checking benches; the natural extensions are seed management for regression randomization, functional coverage, and assertion use — all orthogonal to the flow plumbing.

## Knobs

| Knob            | Where | Default          | Effect / tradeoff                                               |
| --------------- | ----- | ---------------- | --------------------------------------------------------------- |
| `TB`            | make  | `tb_<top_level>` | Selects an alternative bench for the same top                   |
| `CLK_PERIOD_NS` | make  | 1.0              | Bench clock period (functional runs rarely care; power runs do) |
| `PARAMS`        | make  | none             | Elaboration parameters → design size/configuration              |
| `VCD`           | make  | 0                | Activity dump for power analysis; large runtime and file cost   |
| `DEFINES`       | make  | none             | Preprocessor defines → configuration held in packages           |
| `SW_DIR`, `SW`  | make  | none             | Program built first and handed to the testbench                 |
| `SIM_ARGS`      | make  | none             | Arguments of the run, for the testbench or the C++ top          |

## Notes and caveats

- Verilator is 2-state by default: X-related bugs (missing resets) can pass here and surface only in gate-level simulation.
- The `--trace-max-*` overrides matter: without them, signals wider than 256 bits or deep arrays are silently absent from the VCD — and silently unannotated in power analysis later.
- The simulator runs in the output folder of the run, so the VCD lands there — a bench must call it `activity.vcd` for the power steps to find it.
- `PARAMS`, `DEFINES`, `VCD` and `CLK_PERIOD_NS` are compiled into the simulator: `make sim-run` cannot change them.
- `-Wno-fatal` keeps warnings advisory; the repository's expectation is that RTL lints clean with `-Wall` regardless.

## Commercial perspective

The same step under commercial tools (Questa/VCS/Xcelium) differs mainly in semantics (4-state, SDF-annotatable, UVM ecosystems) rather than in flow position. A common industrial pattern mirrors this repo exactly: Verilator for fast functional regression, an event-driven simulator for X-accurate and back-annotated runs.

Source: [build.sh](../../sim/build.sh) — [run.sh](../../sim/run.sh) — [sources.py](../../sim/sources.py) — Reference: [asic_flow.md](../../asic_flow.md) — Index: [index.md](../index.md)
