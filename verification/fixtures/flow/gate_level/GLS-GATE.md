# G8: functional gate-level simulation on real LibreLane netlists, measured

**Result: Icarus passes and Verilator fails. Outcome: `verilator_fails_icarus_passes`.**
Functional gate-level simulation ships for Icarus only in 1.2; a Verilator
test's gate-level request runs both its RTL and its gate run under Icarus,
never a comparison across simulators.

The rule was fixed before the measurement and is applied as written. On
LibreLane's sky130A runs of the small design and of the 500-plus flip-flop
mapping-gate design, rerun a self-checking testbench against `final/nl` with
the cell models found from the run's own records. **Pass:** the RTL testbench
binds the netlist unchanged, the models resolve, and Icarus (`-DFUNCTIONAL
-DUNIT_DELAY=#1`) and Verilator (`--binary --timing`) each report 0 real
differences, every difference classified (x-asymmetry apart). **Verilator
fails, Icarus passes:** gate-level simulation ships Icarus-only. **Ports do
not bind:** a generated port adapter is researched first. The threshold does
not move.

| Check | path_adder (73 flip-flops) | PicoRV32 (1,597 flip-flops) |
|---|---|---|
| RTL testbench binds `final/nl` unchanged | yes (`clk`, `d`, `q`) | yes (27 ports, buses kept: `mem_addr[31:0]`, `trace_data[35:0]`) |
| Cell models found from `resolved.json` | yes | yes |
| Icarus: testbench at RTL / gate | passed / passed | passed / passed (14 of 14 checks, 527 cycles) |
| Icarus: real differences | **0** of 201 samples | **0** of 528 samples |
| Icarus: x-asymmetry | 0 | 39,344 bits on 528 samples, 8 ports |
| Verilator: testbench at RTL / gate | passed / passed (200 known checks) | passed / passed |
| Verilator: real differences | 0 of 201 samples | **78 bits on 19 samples** (`mem_la_wdata[10]`, `pcpi_rs2[10]`) |

The clock-gated variant of PicoRV32 (below) gives the same Icarus result: the
testbench passes at gate level and 0 real differences, the same 39,344
x-asymmetry bits.

## Designs and testbenches

Both designs are the LibreLane fixture set's own
(`../librelane/designs/`), run with LibreLane 3.0.16 (Classic flow) on sky130A,
`sky130_fd_sc_hd`, PDK `8afc8346a57fe1ab7934ba5a6056ea8b43078e71` from ciel.

- **path_adder** (`path_adder/tb_path_adder.v`). The design has no reset and
  `src_b` feeds back on itself, so in a four-state simulator `q` is x for
  ever, at RTL and at gate level alike, and a two-state simulator starts every
  register at zero. The testbench's reference model restates the RTL with the
  same uninitialised registers and checks with `!==`, so it expects x where
  the RTL means x. Under Icarus it checks 200 samples, none of them known;
  under Verilator 200 known samples. The netlist is the committed trimmed run,
  `../librelane/3.0.16/sky130A_met/run/final/nl/path_adder.nl.v`, with its
  `final/pnl` and `final/sdf/` beside it.
- **PicoRV32** (`picorv32/tb_picorv32.v`). A 4 KB memory holds a hand-encoded
  RV32I program (each word's assembly is in the comment beside it) that clears
  the register file, sums 1 to 10 in a loop, shifts, inverts, stores bytes and
  halfwords and loads them back signed and unsigned, compares, calls a leaf
  routine and returns, and takes and falls through branches. Every stored
  word's expected value follows from the program's meaning (55, 440, ~55,
  -56 >>> 2, ...); the testbench checks 14 of them and that `trap` stays 0.
  The mapping-gate design's views are regenerated weekly by `flow-live.yml`,
  not committed.

## Commands

From the repository root, with an OSS CAD Suite and the runs at hand:

```
python3 -I tool/flow/gate_level/regen_gate_level.py --suite <oss-cad-suite> --out <dir> \
    --run picorv32=<work>/3.0.16/g1/design/runs/g1 \
    --run picorv32_cg=<work>/3.0.16/g1_cg/design/runs/g1_cg
```

It runs, per design and simulator, the RTL and the gate run of the same
testbench and compares their port dumps with
`tool/flow/gate_level/gls_compare.py`. With `--models pdk --models liberty
--simcrux <bundle>/bin/simcrux` (a CLI from `tool/build_cli.sh`) it also
reruns every simulation with models generated from the run's Liberty
("Models generated from the Liberty" below). The exact tool lines (`<models>` is
the run's `CELL_VERILOG_MODELS`: `primitives.v` then `sky130_fd_sc_hd.v`):

```
iverilog -g2012 -s tb -s gls_portdump -DFUNCTIONAL -DUNIT_DELAY=#1 -DGLS_VCD="gate.vcd" \
    tb_<design>.v gls_portdump.v <models> final/nl/<top>.nl.v -o gate.vvp
vvp -n gate.vvp
verilator --binary --timing --trace -Wno-fatal -Wno-lint -Wno-style -Wno-BLKANDNBLK \
    --top-module tb -DFUNCTIONAL -DUNIT_DELAY=#1 -DGLS_VCD="gate.vcd" \
    tb_<design>.v gls_portdump.v <models> final/nl/<top>.nl.v ../harness/gls_bind.v
```

The RTL runs are the same lines with the RTL file in place of the models and
the netlist, and without the two defines.

Tools: OSS CAD Suite 2026-10-21 (darwin-arm64): Icarus Verilog 14.0 (devel)
s20260301-631-gce9868196, Verilator 5.053 devel rev v5.052-521-g6388139f7,
Yosys 0.70+186, EQY v0.70-1-gfb8b211. Measured 2026-10-22 on an Apple M4.

## Where the cell models come from

From the run's own `resolved.json`, no search:

| Field | Value on these runs |
|---|---|
| `PDK_ROOT` | `<home>/.ciel/ciel/sky130/versions/8afc8346a57fe1ab7934ba5a6056ea8b43078e71` |
| `PDK` | `sky130A` |
| `STD_CELL_LIBRARY` | `sky130_fd_sc_hd` |
| `CELL_VERILOG_MODELS` | `<PDK_ROOT>/sky130A/libs.ref/sky130_fd_sc_hd/verilog/primitives.v`, `.../sky130_fd_sc_hd.v` |
| `DEFAULT_CORNER`, `LIB` | `nom_tt_025C_1v80`; `LIB["*_tt_025C_1v80"]` is `.../lib/sky130_fd_sc_hd__tt_025C_1v80.lib` (for the equivalence recipe) |

The manager layout is **ciel's**: `PDK_ROOT` in the run is the versioned
directory itself, `~/.ciel/ciel/<family>/versions/<open_pdks commit>`, with
the variant (`sky130A/`) beneath it; there is no enabled-version symlink in
the path the run records. A run copied from another machine records that
machine's path; the models are then found by rebasing onto
`<PDK_ROOT or ~/.ciel>/ciel/<family>/versions/<the recorded commit>`, which is
what the weekly job does. volare was not installed and was not measured.

## The power-aware netlist (`final/pnl`)

`final/pnl/<top>.pnl.v` adds `inout VPWR, VGND` top ports and connects every
cell's `VPWR`, `VGND`, `VPB`, `VNB`. Measured on PicoRV32 under Icarus:

- without `USE_POWER_PINS` it does not compile (`port "VGND" is not a port of
  FILLER_0_102`, every cell, exit 52 on path_adder);
- with `USE_POWER_PINS` and the RTL testbench unchanged the supply ports
  float and every output is x: the testbench fails (timeout after 4,004
  cycles, `trap` x, 16 errors);
- with `USE_POWER_PINS` and a second top that ties the supply from outside
  (`harness/gls_power.v`: `force tb.uut.VPWR = 1'b1; force tb.uut.VGND =
  1'b0`) it passes, with the same classification as `nl` (0 real, 39,344
  x-asymmetry bits). Neither the testbench nor the netlist is edited.

So `pnl` needs `USE_POWER_PINS` and a generated supply tie; `nl` needs
neither and is the default.

## Differences, per simulator

**Icarus.** No real difference on either design. PicoRV32's x-asymmetry is
all RTL x against gate 0 or 1: outputs the RTL never assigns with its
default parameters (`pcpi_insn`, `trace_data`, `eoi`, `pcpi_valid`,
`trace_valid`: x in the RTL, tied to 0 by synthesis), `mem_addr[1:0]` before
the first fetch, and `mem_la_wdata`/`pcpi_rs2` while the RTL's `(* full_case
*)` write-data mux has an unknown select. path_adder: x on both sides at every
sample, so nothing differs.

**Verilator.** A two-state simulator has no x. Where the four-state RTL is x,
Verilator's RTL shows 0 and the netlist shows what its gates compute, so the
classifier sees both known and unequal: 78 real bits on samples 297 to 315,
`mem_la_wdata[10]` and its alias `pcpi_rs2[10]`. Icarus shows x-asymmetry on
those same samples (RTL x, gate `...0100 0000 0000`). The testbench passes in
both, but by the rule's own classification Verilator reports real
differences, so Verilator fails. Verilator also leaves ports it reduced to
constants out of its trace (7 of PicoRV32's 27 ports at gate level, among
them `pcpi_insn`, `pcpi_valid`, `trace_valid` and the tied inputs; 3 at RTL),
so those ports are not compared at all under Verilator.

## One-gate mutants, simulated

The mutants the equivalence check uses (the first `and2_2` turned into an
`or2_2`) were simulated too, to show what the comparison sees:

- **path_adder** (`_165_`): Icarus sees nothing (x on both sides, as for the
  correct netlist); Verilator's testbench fails (47 errors) and the
  comparison finds 46 samples with real differences.
- **PicoRV32** (`_04946_`): Icarus's testbench still passes, but the
  comparison finds 8 real bits on 8 samples that the correct netlist does not
  have; Verilator 86 real bits against its baseline 78.

So the port comparison catches a fault the self-checking testbench misses,
and a design that never leaves x under four-state simulation (the adder)
cannot be judged by Icarus at all.

**On the Linux tool build's netlist.** The weekly rerun measures the PicoRV32
run that LibreLane's Linux x64 build writes, and that netlist is not the
darwin one: the same release, configuration and PDK give 50,417 cells against
50,339, with 75 cell types in different numbers. Its first `and2_2` is
another gate, `_04951_`. Measured on the netlist of the flow-live run of
2026-10-28: the correct netlist classifies as on darwin (Icarus 0 real bits;
Verilator 78 on 19 samples), and that mutant is not observable at any port
with this program: Icarus 0 real bits, Verilator 78, its baseline. The darwin
arm64 Icarus and Verilator builds give the same numbers on that netlist, so
the netlists differ and the simulators agree. `gls.expected.json` therefore
names the mutant's real bits under Icarus in the case's `differs_by_platform`:
the weekly rerun still checks both testbench verdicts of the mutant and leaves
its bit count out, and the darwin outcome above stays the record.

## gf180mcuD and ihp-sg13g2

Measured on the adder only (the committed `gf180mcuD_met` and
`ihp-sg13g2_met` runs). The models resolve from `CELL_VERILOG_MODELS`
(`gf180mcu_fd_sc_mcu7t5v0.v` then `primitives.v`; `sg13g2_stdcell.v`) and the
netlists bind. Icarus runs both (x for ever, as on sky130). Verilator's gate
runs fail the testbench: 105 and 132 samples with real differences, where
the gf180 flip-flop UDP raises `MULTIDRIVEN` and the IHP models' `specify`
blocks are ignored. The equivalence check proves both netlists against the
RTL, so the failure is in the simulation of the models, not in the netlists.
Unmeasured for a verdict: these PDKs ship bannered.

## Dumping the ports without editing the testbench

- **Icarus:** a second top, `iverilog -s tb -s gls_portdump`, whose
  `$dumpvars(0, tb.uut.<port>, ...)` lists the RTL top's ports
  (`<design>/gls_portdump.v`). The VCD holds those ports only.
- **Verilator:** a second top is not usable: without `--top-module` every
  unreferenced module becomes a top (`-Wno-MULTITOP`), which for a gate-level
  build means every cell of the library. What works is `--top-module tb` plus
  a `bind` file, `bind tb gls_portdump u_gls_portdump();`
  (`harness/gls_bind.v`). Verilator ignores the signal list and traces the
  whole model, so the comparison keeps only the DUT scope's port names. A
  comment that begins with "Verilator" is read as a pragma
  (`BADVLTPRAGMA`), so the bind file's comment avoids the word at its start.
- **Verilator and asynchronous reset cells:** the MAC netlist's `dfrtp` flops
  stop the build with `%Error-BLKANDNBLK` in the cell library's UDP
  (`primitives.v:352`); `-Wno-BLKANDNBLK` builds it and the result matches
  the RTL. The LibreLane designs have no such cells.

## The MAC case

The research MAC (`mac/`: `dut.v`, an 8x8 multiply-accumulate, a counter and
a reset-less register; `tb.v`; `net.v`, its Yosys netlist on sky130_fd_sc_hd)
re-run here with the same suite. `tb.v` is not self-checking: it writes one
text line per cycle to `` `OUT `` (and drives `a = x`, `b = 0` for three
cycles under `-DXPROBE`). The text dumps are byte-identical to the research
ones at RTL and gate level, with and without `XPROBE`. Committed port VCDs in
`mac/vcd/`: Icarus `rtl`, `gate`, `rtl_x`, `gate_x`; Verilator
`verilator_rtl`, `verilator_gate`.

- Without `XPROBE`: 0 real; x-asymmetry on the first sample only (the RTL's
  asynchronous-reset registers are x until the first edge, the gate flops are
  already reset). Verilator: 0 differences.
- With `XPROBE`: 0 real; `parity` x-asymmetric on 199 samples (the RTL `x*0`
  stays x in the accumulator; the gates compute 0).
- `mac/net_splitports.v` is `net.v` after `splitnets -ports` (same cells; only
  the bus ports split into bits). The unchanged testbench does not bind it:
  `port "a" is not a port of uut` (Icarus exit 8). It is the port-shape case.

## Models generated from the Liberty

**Result: measured on sky130A.** `models: liberty` (`--models liberty`)
simulates the netlist against functional models that
`lib/services/flow/gate_level/liberty_cell_models.dart` writes from the run's
own Liberty for its default corner, instead of the PDK's
`CELL_VERILOG_MODELS`. The rule was fixed before the build and is applied as
written: a family's generated models are **measured** when, with the same
testbenches, port dumps and `gls_compare.py` as above, every case gives the
testbench verdict the PDK's own models give, 0 real differences and the same
x-asymmetry bit count, the power-aware netlist behaves as with the PDK
models, and every per-cell check below passes for the family's library.
gf180mcuD and ihp-sg13g2 stay bannered whatever their numbers: only the adder
exists for them, and Icarus cannot judge it. Verilator is recorded, never
gated. sky130A is measured on the gate-level cases below and the per-cell
checks for sky130_fd_sc_hd: no unmodellable cell, the Yosys proof of every
cell Yosys models, and the PDK-model oracle, whose fixed sequences decide
the sequential cells (design §7.1 step 2).

### Per cell, every cell of three libraries

`test/static/liberty_cell_models_live_test.dart` (tag `oss-cad-live`), on
sky130_fd_sc_hd (tt_025C_1v80, 428 cells), gf180mcu_fd_sc_mcu7t5v0
(tt_025C_5v00, 229) and sg13g2_stdcell (typ_1p20V_25C, 84):

| Check | sky130_fd_sc_hd | gf180mcu_fd_sc_mcu7t5v0 | sg13g2_stdcell |
|---|---|---|---|
| Cells that cannot be modelled | none | none | none |
| Combinational cells proved equal to Yosys `read_liberty` (`equiv_make`, `equiv_simple`, `equiv_status -assert`) | 334, all | 145, all | 54, all |
| Three-state cells proved equal, high impedance included (Yosys's `$tribuf` mapped to `EN ? A : 1'bz`, `equiv_simple -undef`) | 13, all | 14, all | 6, all |
| `ff` and `latch` cells proved equal by induction (`clk2fflogic`, `equiv_simple -seq 2`, `equiv_induct`), the storage block rewritten for Yosys | 63 (45 `ff`, 18 `latch`; 6 with clear and preset), all | 48 (36, 12; 12), all | 14 (9, 5; 1), all |
| Every cell with storage or a state table through the fixed sequences of `test/fixtures/liberty_models/README.md` ("The PDK-model oracle's fixed sequences": capture and hold for every data value, each asynchronous input alone from each state, both released in each order, a release with the clock active, every enable and test value of a clock gate), then every single-pin flip from every input combination, against the PDK model (`-DFUNCTIONAL`) under Icarus, outputs equal with x and z after each step | 69 cells, 0 differences | 54 cells, 0 differences | 16 cells, 0 differences |
| Every cell with an output against the PDK model: every input combination (combinational, up to ten inputs), then 1,200 single-input changes of a seeded pseudo-random walk | 0 differences | 0 differences | 0 differences |

The fixed sequences replaced, on 2026-12-30 at review, an oracle that gave
every sequential cell only the random walk, which neither guaranteed nor
measured that the named transitions were hit. A cell whose pin roles cannot be
read from its Liberty, or whose sequence does not finish, fails the test; none
does. The fixed sequences catch a release of clear or preset while the clock
is high that captures (a deliberate fault: the capture test reduced to "the
clock is 1") on all three libraries, at the steps that release with the clock
active. The PDK oracle drives no x or z; the x and z behaviour is the fixture
README's "x and z" steps, derived by hand and run by `tb_cells.v`.

The clock gates Yosys skips (`dlclkp`, `sdlclkp`, `icgtn`, `icgtp`, `lgcp`,
`slgcp`) are written from their level-sensitive state tables, each checked
against its `clock_gating_integrated_cell` type for every input and state
before it is written. The PDK-model oracle decides the sequential cells:
Yosys proves over its own `$dffsr` and `$dlatch` semantics and cannot see an
event-ordering error. It catches each deliberate fault tried on the
generator (three-state polarity swapped, `clear_preset_var1` and `2` swapped,
clear and preset made edge-only, a state table's hold read as low, AND written
as OR) on all three libraries.

The Yosys proofs of the `ff` and `latch` cells (added 2027-01-01) cover every
cell Yosys models; only the clock gates are left to the PDK-model oracle.
The generated event-driven block (`always @(lcm_ck or lcm_clr or ... or
lcm_kick)` with an edge test inside) is not a form Yosys maps to a flip-flop,
so for the miter alone the test rewrites that one block, from the cell's own
Liberty `ff` or `latch` group, into `always @(posedge <clock> or posedge
<set> or posedge <reset>)` or `always @*`, with the `clear_preset_var` value
while both asynchronous inputs are active; the generator's assigns of the
clock, next state, data, enable, clear, preset and output expressions are
proved as written, and the shipped models are unchanged. The proofs hold on
the OSS CAD Suites of 2026-10-13 (Yosys 0.69+286) and 2026-11-12 (Yosys
0.70+385), and fail on each deliberate fault tried, on all three libraries:
the three-state polarity swapped in the generator (13, 14 and 6 `$equiv`
cells unproven, one per three-state cell), the generated clock expression
inverted (156, 108 and 32 unproven), a latch's data inverted (61, 36 and 17),
and, in the rewritten block, the both-active value swapped (12, 24 and 2:
IQ and Q of exactly the cells with clear and preset). No cell needed reading against the Liberty by hand, and no Yosys
defect was met.

### Gate-level cases, sky130A

Measured 2026-12-30 on an Apple M4 with OSS CAD Suite 2026-10-13 (Icarus
Verilog 14.0 (devel) s20260301-578), through `simcrux flow gls` and
`gls_compare.py`, on the trimmed path_adder run and the PicoRV32 runs (plain
and clock-gated, 41 `dlclkp_1`) of the `flow-live.yml` run of 2026-12-28
(Linux x64 LibreLane 3.0.16, sky130A open_pdks `8afc8346`):

| Case | PDK's own models | Generated models |
|---|---|---|
| path_adder | equal; 0 real, 0 x-asymmetry | equal; 0 real, 0 x-asymmetry |
| PicoRV32 | passes; 0 real of 528 samples; 39,344 x-asymmetry bits | passes; 0 real of 528; **39,344** x-asymmetry bits |
| PicoRV32 clock-gated | passes; 0 real of 528; 39,344 bits | passes; 0 real of 528; **39,344** bits |
| PicoRV32 `pnl`, supply tied (`gls_power.v`) | passes, as `nl` | passes; 0 real; 39,344 bits, as `nl` |
| PicoRV32 `pnl`, no power define | does not compile | does not compile (`port "VGND" is not a port of ANTENNA_1`, exit 80) |
| PicoRV32 `pnl`, supplies floating | fails: timeout after 4,004 cycles, 16 errors | fails: timeout after 4,004 cycles, 16 errors |
| MAC, text dump without `XPROBE` | as the RTL | byte-identical to the RTL's |
| MAC, text dump with `XPROBE` | `parity` 0 where the RTL is x | byte-identical to the PDK models' dump |

The MAC under `simcrux flow gls --models liberty` classifies as above with the
PDK models: X-asymmetry only, 0 real, the probe X-asymmetric on 199 samples.
That case found one fault before it passed: a level-sensitive clear held from
time zero was missed until the first clock edge (the `always` block was not
yet waiting when the reset value arrived), so the gate was x where the PDK
model's UDP is already reset and the plain test came out `equal` instead of
X-asymmetric. Every storage block now also evaluates once after time zero.

gf180mcuD and ihp-sg13g2, path_adder under Icarus with generated models:
equal, 0 real, 0 x-asymmetry (x for ever on both sides, as with the PDK
models). Bannered.

Since 2027-01-01 the weekly job re-measures every case above through the
regenerator: `regen_gate_level.py --models pdk --models liberty --simcrux
<built CLI>` writes the models with `simcrux flow models` (the run's Liberty
for `DEFAULT_CORNER`, the run's named fill, decap, tap and endcap cells as
`--physical`) and runs the same testbenches, port dumps and
`gls_compare.py`, and `flow_gate_level_live_test.dart` checks the outcomes
against the `liberty` block of `gls.expected.json`, written by hand from this
table; on PicoRV32 the x-asymmetry bit count must equal the PDK models' on
the same netlist in the same run. Measured that way on 2027-01-01 on the
same runs, with the 2026-10-13 and 2026-11-12 suites: the same Icarus
verdicts and counts for path_adder on the three PDKs, PicoRV32 and the
clock-gated PicoRV32 (0 real of 528, 39,344 x-asymmetry bits), the `pnl`
outcomes (no compile without the define, the floating-supply testbench
failing, tied passing with 0 real) and the MAC's classification (x-asymmetry
on 1 sample, the probe on 199, 0 real). The MAC text dumps are not compared
there: the regenerator compares port dumps.

### Verilator, recorded

On the OSS CAD Suite of 2026-11-12 (Verilator 5.055 devel rev
v5.054-183-g9040f8666), `regen_gate_level.py --case path_adder` with the PDK's
own sky130 models: the testbench passes at RTL and gate level, 0 real
differences of 201 samples. The 2026-10-13 suite (Verilator 5.053 rev
v5.052-385) fails the same netlist and models with 94 real samples, and the
2026-10-21 suite above passed it, so the difference is the Verilator revision,
not the models.

The generated models under Verilator, through the regenerator
(`--models liberty`, the same Verilator flags and `gls_bind.v` as above),
measured 2027-01-01 on an Apple M4 on the OSS CAD Suites of 2026-10-13
(Verilator 5.053 rev v5.052-385) and 2026-11-12 (Verilator 5.055 rev
v5.054-183), with the same result on both:

| Case | Testbench at RTL / gate | Real differences |
|---|---|---|
| path_adder, sky130A | passed / passed | 0 of 201 samples |
| path_adder, gf180mcuD | passed / passed | 0 of 201 |
| path_adder, ihp-sg13g2 | passed / passed | 0 of 201 |
| PicoRV32 | passed / passed | 78 bits on 19 samples (`mem_la_wdata[10]`, `pcpi_rs2[10]`) |
| PicoRV32 clock-gated | passed / passed | 78 bits on 19 samples |

So gf180mcuD and ihp-sg13g2 simulate under Verilator with generated models,
where their own models fail (the flip-flop UDP's `MULTIDRIVEN`, the ignored
`specify` blocks), and sky130 passes on both suites, where its own models
fail on the older one. PicoRV32's 78 bits are the two-state artefact recorded
above for the PDK models (the RTL's x is 0 in a two-state simulator, the
gates compute a value). Recorded, never gated: gate-level simulation stays
Icarus-only.

### What generated models are not

No timing arcs: `models: liberty` with a delay file is refused
(`models_missing`, `sdf_needs_pdk_models`). A netlist that instantiates a cell
the generator could not model, or a cell neither the Liberty nor the run's
`FILL_CELLS`, `DECAP_CELLS`, `WELLTAP_CELL` and `ENDCAP_CELL` name, runs
nothing: every test is `not_run` with `cells_unmodelled`, and the result names
the cells. A cell is never simulated as an empty module in place of its
logic.

## Hand-offs

- Gate-level triage builds on these fixtures: the PicoRV32 x-asymmetry
  pattern (full_case mux, never-assigned outputs) and the MAC `x*0` case are
  the worked examples.
- SDF annotation: `final/sdf/<corner>/<top>__<corner>.sdf` is committed for
  path_adder under `../librelane/3.0.16/sky130A_met/run/final/sdf/`
  (OpenSTA, nine corners); PicoRV32's is regenerated weekly. The SDF gate
  measures annotation there.
