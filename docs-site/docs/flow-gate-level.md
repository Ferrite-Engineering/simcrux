# Gate-level simulation, from 1.2

From SimCrux 1.2, a LibreLane run's netlist can be simulated with the
regression tests you already have. SimCrux reruns the tests a flow entry names
against the run's gate-level netlist and the PDK's cell models, runs each one at
RTL and at gate level, and compares what the design's top-level ports do. This
page covers what it runs, what the three outcomes mean, how to start it from the
window or the command line, and what it does not do. It is part of
[Implementation flow](flow.md).

<!-- vocabulary-guard: disclaimer begin -->
Results are findings, not signoff.
<!-- vocabulary-guard: disclaimer end -->

Gate-level simulation is open core and free in every tier: running it, each
test's outcome and both counts, the reasons a test did not run, and the
waveform hand-off. The view of which port differs at which cycle, and the
[delay-annotated simulation](#sdf), are Pro analyses.

## What it runs {#what}

- **Functional simulation, under Icarus.** Every gate has a unit delay
  (`UNIT_DELAY=#1`) and the cell models are compiled with `FUNCTIONAL`. There
  are no timing checks and no delays from the run's SDF file, so a result says
  nothing about timing.
- **Icarus only in this release.** A test that runs under Verilator has its RTL
  and its gate-level run both rerun under Icarus. SimCrux says so before it
  starts, and the Simulator column of the rows reads `icarus`. The two runs of a
  test always use the same simulator, the same seed, the same defines and the
  same parameters, because a random sequence differs between simulators and a
  comparison across two would be noise.
- **The netlist as LibreLane wrote it.** `final/nl/<top>.nl.v` by default, or
  `final/pnl/<top>.pnl.v` with `netlist: pnl`, whose power pins SimCrux ties
  from a generated second top module. SimCrux never synthesizes and never
  reshapes a netlist.
- **Your testbench, unedited.** The design sources the run synthesized are
  replaced by the netlist and the cell models; the testbench sources are kept.
  A generated module, written into SimCrux's own scratch directory and never
  into the run or the project, dumps the design's top-level ports.
- **The cell models from the run's own record.** `CELL_VERILOG_MODELS` in the
  run's `resolved.json`, found in your ciel or volare PDK install, even for a
  run copied from another machine. A PDK version that differs from the run's is
  said on the row. SimCrux never downloads a model.

## Choosing the tests {#entry}

The `flow:` entry of a LibreLane run names the tests, by test name:

```yaml
flow:
  entries:
    - name: counter_sky130
      kind: librelane
      config: librelane/config.yaml
      gls:
        tests: [counter_smoke, counter_random]
        netlist: nl          # nl (default) or pnl
        strict_x: false      # true: X-asymmetry only fails the test
        clock: clk           # only when the design has more than one clock input
        models: pdk          # pdk (default) or liberty, from 2.1
```

SimCrux samples the comparison on the rising edge of the clock: the entry's
`clock`, else the run's own `CLOCK_PORT`, else the design's only input named
like a clock. With none or several to choose from the test does not run, and
the row says which inputs it found; name the clock in the entry.

## Running it {#run}

Select a LibreLane run in **View > Flow Runs** and choose **Tools > Run
Gate-Level Simulation** (or the button beside the run, or its context menu, or
the command palette). The tests appear in the results table as a run of their
own, with the trigger `gls` in the run history.

The Verdict cell of each row and its spoken name give the outcome and both
counts:

| Outcome | Meaning |
|---|---|
| **Equal** | The testbench passes at gate level and no port differs between RTL and gates. |
| **X-asymmetry only** | The only differences are places where the RTL was X (unknown) and the gates resolved to 0 or 1. Common and often harmless: an output the RTL never assigns, an `x * 0`, a mux with an unknown select. It passes unless `strict_x` is on, and the count is always shown. |
| **Differs** | The testbench fails at gate level, or a port is known on both sides and unequal, or the gates are X where the RTL is known (a register with no reset the RTL gave an initial value). On a completed run this is a finding, not an error. |
| **Did not run** | The comparison could not be made, and the row says why. |

A difference is counted per port per sample: one port that differs at one clock
edge is one difference. The comparison reads each port just before each rising
edge of the clock, never at the edge itself, where the RTL has already updated
and the unit-delay gates have not.

**Open Gate-Level Waveform in WaveCrux…** hands the port dump of the selected
result to WaveCrux. The inspector's Gate level section states which netlist was
simulated, the clock, the first difference and anything unusual about the PDK.

### Why a test did not run {#reasons}

| Reason | What to do |
|---|---|
| The test fails at RTL | Fix it first. A gate-level verdict on a failing test answers nothing, so it is not rerun. |
| The RTL did not build under Icarus | Gate-level simulation uses Icarus. A test written for Verilator may need changes to build there. |
| A VHDL test | The netlist is Verilog; mixed-language gate-level simulation is not supported. |
| The netlist's ports do not match the design | The testbench connects ports by name. A netlist whose bus ports were split into bits (a `splitnets -ports` step) cannot be bound; SimCrux does not reshape it. |
| The cell models were not found | Set the PDK root in Settings > Engines, or install the PDK with ciel. |
| No clock, or more than one | Name it in the entry's `gls: clock`. |
| The testbench's instance of the design was not found | The testbench must instantiate the design's top module by name. |
| Models generated from the Liberty have no timing arcs | `models: liberty` met the [delay-annotated simulation](#sdf). Use the PDK's own models (`models: pdk`) for that run. |
| The run records no Liberty file for its default corner | With `models: liberty` only. The run's `resolved.json` has no `LIB` entry that matches its `DEFAULT_CORNER`; use the PDK's own models for this run. |
| The run's Liberty file could not be read | With `models: liberty` only. Check the file the run names; the PDK's own models still work. |
| The netlist uses cells the generated models cannot simulate | With `models: liberty` only. The row names each cell and why; use the PDK's own models for this netlist. See [Models generated from the Liberty](#liberty-models). |

## Models generated from the Liberty {#liberty-models}

From SimCrux 2.1, `models: liberty` in the entry's `gls:` block (or
`--models liberty` on the command line) simulates the netlist against
functional models SimCrux writes from the run's own Liberty file instead of the
PDK's Verilog models. Vendor models are often written for commercial
simulators; these are plain Verilog that Icarus reads as it is.

- **Which Liberty.** The one the run used for its default corner: the `LIB`
  entry in `resolved.json` that matches `DEFAULT_CORNER`, found in your PDK
  install the same way as the cell models. The row and the inspector name the
  file.
- **What each cell becomes.** One module per cell, from its `function`,
  `three_state`, `ff`, `latch` and state-table groups, with no delays. Power
  pins are ports only under the run's power define, so `final/nl` and
  `final/pnl` both bind, and an output goes to X while its supply is down.
  Integrated clock gates are written from their state tables, checked against
  their clock-gate type first. The run's fill, decap, tap and endcap cells that
  the Liberty does not describe become empty modules with the library's supply
  pins.
- **Nothing is guessed.** A cell that cannot be modeled (an output with no
  function, an edge-sensitive state table, a cell bank, a master-slave
  flip-flop), a cell the netlist connects by position rather than by port
  name, or a cell neither the Liberty nor the run names stops the run before
  anything is simulated: every test is **Did not run**, and the row lists the
  cells with a reason for each, the first ten by name and the rest as a count.
  SimCrux never simulates an empty module in place of a cell's logic.
- **No delays.** Generated models have no timing arcs, so they cannot be used
  with the [delay-annotated simulation](#sdf).
- **Where it is measured.** On sky130A the generated models give the same
  results as the PDK's own on every measured design, and every cell of
  `sky130_fd_sc_hd`, `gf180mcu_fd_sc_mcu7t5v0` and `sg13g2_stdcell` was checked
  against the PDK's model. On every other PDK, gf180mcuD and ihp-sg13g2
  included, a result with generated models carries the "not yet measured"
  banner.

To write the models for any Liberty file and any simulator, with no run:

```
simcrux flow models <liberty> --out <file> [--power-define <name>]
                    [--physical <cell>]... [--json]
```

It lists the cells it could not model and exits `1` when there are some (the
file is still written for the others), `0` when there are none, and `2` when
the Liberty cannot be read.

## From the command line {#cli}

```
simcrux flow gls <run-dir> [--entry <name>] [--test <name>]...
                 [--netlist nl|pnl] [--strict-x] [--clock <port>]
                 [--models pdk|liberty]
                 [--project <simcrux.yaml>] [--allow-project-tooling]
                 [--junit <out>] [--json]
```

The tests come from `--test`, or from the entry's `gls: tests`. `--entry`
names the LibreLane entry whose block supplies the defaults. Without it, the
run's own entry is used: the one whose `runs/` (beside its config) holds the
run, told apart by tag prefix when two entries share a config folder. With one
LibreLane entry in the project it is chosen for you. **Run Gate-Level
Simulation** in the app picks the entry the same way.

| Exit code | Meaning |
|---|---|
| `0` | Every test that ran is equal, or X-asymmetry only without `--strict-x` (the count is still printed). |
| `1` | A test differs, or is X-asymmetry only under `--strict-x`. |
| `2` | No test could run: the netlist or models are missing, the ports do not bind, or every test fails at RTL. |
| `64` | The command line could not be honored. |
| `65` | A run record or port dump could not be read. |

`--json` and `--junit` carry each test's outcome and both counts, and which
cell models were used (`models`, and `models_liberty` for generated ones).
A test that did not run for `models_missing` carries `reason_detail` in
`--json` when the cause is not a missing PDK file (`sdf_needs_pdk_models`,
`liberty_not_recorded`, `liberty_unreadable`), and the text line shows it
after the reason. Results go to stdout, diagnostics to stderr, and nothing is transmitted.

## Delay-annotated simulation {#sdf}

**Delay-annotated simulation, no timing checks. Setup and hold violations are not detected.**

<span class="tier tier-pro">Pro</span> From SimCrux 1.2, SimCrux Pro can run the
same tests with the delays OpenSTA wrote for the run, in the file
`final/sdf/<corner>/<top>__<corner>.sdf`. The netlist is annotated with those
delays and simulated under Icarus, both at RTL and at gate level, and the ports
are compared as for the functional simulation. Everything above applies except
the unit delay.

The label above is shown first on every surface that shows a result, and it is
exact. The cell models' own setup and hold checks are parsed and not evaluated,
so a value captured too late in the cycle is a wrong value in the result, never
an X and never a message. A run of this kind tells you whether the design still
behaves like the RTL once the gates take time. It does not say whether the
design meets its constraints; that is static timing analysis, the flow's own
result, read on the [Flow Runs panel](flow-runs.md).

### What the result says

| Outcome | Meaning |
|---|---|
| **Matches RTL with delays** | The testbench passes and no port differs between RTL and the delay-annotated gates. A port that is X in the RTL and known in the gates is counted apart, as in the functional simulation. |
| **Behavior differs with delays** | The testbench fails, or a port is known on both sides and unequal, or the gates are X where the RTL is known. A finding about the run's behavior with these delays. |
| **No result** | The delays could not be annotated, so nothing was compared. |

Each result also states how much of the delay file was annotated: **full**,
**partial** (the items that were not annotated are named) or **failed** (no
result is shown). A partial annotation still gives an outcome, with what was
left out listed beside it.

### Drive inputs after the clock edge

The netlist's clock reaches the flip-flops through the clock tree, later than
the testbench's clock edge. An input that your testbench changes **at** the
clock edge therefore reaches some flip-flops before their clock does, and the
annotated netlist differs from the RTL at every period, whatever the period is.
The run's timing analysis assumed something else: that inputs arrive after the
edge, by the flow's input delay (LibreLane's `IO_DELAY_CONSTRAINT`, 20% of the
clock period by default).

So drive the testbench's inputs after the clock edge, as that input delay
assumes. The command line prints the same sentence with every run. On a
PicoRV32 testbench that changed its inputs at the edge, the annotated netlist
differed at both 25 ns and 100 ns; with the inputs moved 20% of the period after
the edge, the nominal period matched the RTL.

### Which delay file

SimCrux uses the run's nominal corner without asking. When the run has no
nominal corner, you choose once for the flow entry. SimCrux never picks a
"worst" corner for you.

### Which PDKs

| PDK | Annotation | What it means |
|---|---|---|
| sky130A | Full | Every path and interconnect in the delay file is annotated or named as skipped with its reason. |
| gf180mcuD | Partial | The unconditional paths of the `xor2_1` and `xnor2_1` cells are not annotated, because the cell models declare only conditional paths. They are named, and the rest is annotated. |
| ihp-sg13g2 | Failed | Icarus cannot parse a conditional delay that OpenSTA writes for the IHP library (a single `&` inside a `COND`). The file is not annotated and a delay file for this PDK gives no result today. |

These were measured on small adder runs of each PDK. The functional simulation
above is not affected.

### Running it

In SimCrux Pro, select a LibreLane run in **View > Flow Runs** and choose **Run
Gate-Level Simulation with Delays…** from the run's button or menu. The results
open on their own screen, led by the label, with each test's outcome, the
counts and the annotation.

A delay-annotated run is much slower than the functional one. A PicoRV32 run of
527 cycles took about 100 seconds of simulation, where the functional run took
half a second.

From a terminal:

```
simcrux-pro flow gls --sdf <corner> <run-dir> [the options of simcrux flow gls]
                     [--license-file <path>]
```

The label and the testbench sentence go to stderr before any result.
`--json` carries `"analysis": "delay_annotated_no_timing_checks"` and
`"timing_checks": false` on the document and on every test. `simcrux flow gls`
without `--sdf` is the free functional simulation above.

| Exit code | Meaning |
|---|---|
| `0` | The behavior matches RTL with delays |
| `1` | The behavior differs with delays (`behaviour_differs_with_delays` in `--json`) |
| `2` | No result: the delays could not be annotated, or no test could run |
| `64` | The command line could not be honored, including a corner the run has no delay file for |
| `65` | The delay file exists and cannot be read |
| `77` | The license does not include delay-annotated simulation |

A partial annotation exits on the behavior, `0` or `1`, with what was not
annotated on stderr and in `--json`.

## What it does not do {#limits}

- No timing in the free simulation: no setup or hold checks, and no delays from
  the run's SDF file. Delays are the Pro [delay-annotated simulation](#sdf), and
  even that has no timing checks. Static timing analysis is the flow's own
  result, read on the [Flow Runs panel](flow-runs.md).
- No Verilator, and no comparison across simulators.
- No synthesis and no netlist reshaping.
- On gf180mcuD and ihp-sg13g2 a result carries a banner: the models resolve and
  the netlist binds, but gate-level simulation is not yet measured on a design
  Icarus can judge there. Read such a result as unmeasured. The same holds for
  [generated models](#liberty-models) on every PDK but sky130A.
- No automatic switch to generated models when the PDK's own are missing:
  `models: liberty` is always your choice, so a result is never measured
  against models you did not pick.
