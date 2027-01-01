# Gate-level fixtures: provenance

Fixtures for functional gate-level simulation on LibreLane netlists and on
the research MAC. Consumers: the gate-level runner and its port comparator,
the cell-model resolver, the gate-level triage, the SDF gate, and the
netlist-equivalence recipe beside them in `../../formal/eqy_flow/`.
`GLS-GATE.md` records the gate measured on them; `SDF-GATE.md` the delay
annotation gate.

## Tools and date

Measured 2026-10-22 on an Apple M4 Mac mini (darwin arm64) with OSS CAD Suite
2026-10-21: Icarus Verilog 14.0 (devel) s20260301-631-gce9868196, Verilator
5.053 devel rev v5.052-521-g6388139f7, Yosys 0.70+186 (3718f7f13), EQY
v0.70-1-gfb8b211. LibreLane 3.0.16 runs (Classic flow) on sky130A
(`sky130_fd_sc_hd`, open_pdks `8afc8346a57fe1ab7934ba5a6056ea8b43078e71`),
gf180mcuD and ihp-sg13g2 from ciel, as recorded in
`../librelane/PROVENANCE.md`.

## Files

| Path | What | Origin |
|---|---|---|
| `path_adder/tb_path_adder.v` | self-checking testbench for the adder | written here; expectations restate the RTL |
| `picorv32/tb_picorv32.v` | self-checking testbench for PicoRV32 with a hand-encoded RV32I program | written here; expectations from the program's meaning |
| `*/gls_portdump.v` | a second top that dumps the DUT's ports | written here from each RTL top's port list |
| `harness/gls_bind.v` | binds the port dump into `tb` (Verilator) | written here |
| `harness/gls_power.v` | ties `final/pnl`'s supply ports from outside | written here |
| `mac/dut.v`, `mac/tb.v`, `mac/net.v` | the research MAC, its testbench and its Yosys netlist (sky130_fd_sc_hd) | copied unchanged from the gate-level research fixtures |
| `mac/net_splitports.v` | `net.v` with its bus ports split | `yosys`: `read_liberty -lib <tt lib>; read_verilog net.v; hierarchy -top dut; splitnets -ports; write_verilog -noattr -noexpr -nohex -nodec` |
| `mac/vcd/{rtl,gate}.vcd`, `{rtl_x,gate_x}.vcd` | Icarus port dumps, without and with `XPROBE` | `iverilog -g2012 -s tb -s gls_portdump [-DXPROBE] -DOUT=... [-DFUNCTIONAL -DUNIT_DELAY=#1]` then `vvp -n` |
| `mac/vcd/verilator_{rtl,gate}.vcd` | Verilator port dumps (the whole model is traced) | `verilator --binary --timing --trace -Wno-BLKANDNBLK --top-module tb ... gls_bind.v` |
| `resetless/rl.v`, `resetless/tb.v` | a register with an RTL initial value, and a self-checking testbench that checks nothing before the first edge | written here; the expectation restates the RTL |
| `resetless/rl.nl.v` | `rl.v` as synthesis would write it on sky130_fd_sc_hd: one `dfxtp_1`, which has no reset | hand-written structural netlist |
| `resetless/rl_renamed.nl.v` | the same netlist with its output port renamed `qq`, so the testbench's `.q(q)` binds nothing | hand-edited copy of `rl.nl.v` |
| `gls.expected.json` | the recorded outcomes, per design and simulator | hand-written from the RTL, the testbenches and the tools' own output records |
| `picorv32/tb_picorv32.v` (`HALF_PERIOD`, `IN_DELAY`), `picorv32/gls_portdump.v` (`GLS_SDF`) | the period, the input delay after the edge and the SDF annotation for the SDF gate; undefined, the testbench and dump are the functional gate's | written here |
| `sdf/icarus/*.log` | every `SDF ...` line `vvp` printed annotating PicoRV32's `nom_tt_025C_1v80` SDF and the three committed adder runs' nominal SDFs, the SDF's path replaced by `<sdf>` | `tool/flow/gate_level/sdf_gate.py sweep` and `annotate` (the lines as printed) |
| `sdf/mac_0p5ns.sdf` | the research MAC's synthetic SDF: 0.5 ns on every path, one 0.7 ns interconnect | `tool/flow/gate_level/gen_sdf.py mac/net.v sdf/mac_0p5ns.sdf 0.5 0.7`, byte-identical to the research file |
| `sdf/sdf_gate.expected.json` | the SDF gate's recorded outcomes | hand-written from `SDF-GATE.md`'s measurements |
| `sdf/picorv32_sweep.json`, `sdf/mac_sweep.json` | the measurement records of the two sweeps | `tool/flow/gate_level/sdf_gate.py sweep` (periods 25 to 4 ns) and `mac` (40 to 5 ns), unedited |

The adder's netlist, power-aware netlist and SDF are not copied here: the
committed trimmed run `../librelane/3.0.16/sky130A_met/run/final/{nl,pnl,sdf}`
is the fixture (and `gf180mcuD_met`, `ihp-sg13g2_met` beside it for the other
PDKs). PicoRV32's run, plain and with Yosys clock gating
(`../librelane/designs/picorv32/config_cg.yaml`), is regenerated weekly by the
LibreLane job of `flow-live.yml` and handed to its gate-level job; it is not
committed (`final/nl` alone is 3 MB, `final/pnl` 7 MB).

The MAC's text dumps (`tb.v` writes one line per cycle to `` `OUT ``) were
compared byte for byte with the research run's at RTL and gate level, with
and without `XPROBE`: identical.

## Command

```
python3 -I tool/flow/gate_level/regen_gate_level.py --suite <oss-cad-suite> --out <dir> \
    [--run picorv32=<run dir>] [--run picorv32_cg=<run dir>] [--pdk-root <dir>] [--case <name>]... \
    [--models pdk|liberty]... [--simcrux <bundle>/bin/simcrux]
```

It re-measures and writes `<dir>/gate_level.json`; it never writes into the
fixtures. `test/static/flow_gate_level_live_test.dart` runs it and compares
with `gls.expected.json` and `../../formal/eqy_flow/recipe.expected.json`.
`test/static/flow_gate_level_fixtures_test.dart` checks the committed files
without any tool.

## Where each expectation comes from

- **path_adder:** the testbench's model restates the RTL with the same
  uninitialised registers, so a four-state simulator expects x for ever (no
  reset, `src_b` feeds back on itself) and a two-state simulator expects the
  zero-start sequence; never from a simulator's output.
- **PicoRV32:** each checked word follows from the program (sum of 1 to 10 is
  55, `55 << 3` is 440, `~55`, `-56 >>> 2 = -14`, byte and halfword stores
  into zeroed words, `0x12345678 & 0x00012345 = 0x240`, and so on); `trap`
  must stay 0.
- **MAC:** `tb.v` has no verdict. What the VCD checks expect follows from the
  RTL: the asynchronous reset starts asserted, so the RTL is x until the first
  edge while reset gate flops are 0; under `XPROBE` the RTL product `x*0` is x
  and the accumulator keeps it.
- **resetless:** the RTL register starts at 0 by its initial value, the
  `dfxtp_1` cell has no reset and starts at x, so before the first clock edge
  the RTL port `q` is known and the gate-level one is not: a real difference by
  the rule (gate X where the RTL is known), at 10 ns, while the testbench,
  which checks only after each edge, passes on both. `rl_renamed.nl.v` binds
  neither the testbench nor the port dump, whatever the simulator.
- **`differs_by_platform`** (in `gls.expected.json`,
  `sdf/sdf_gate.expected.json` and `../../formal/eqy_flow/recipe.expected.json`):
  facts that hold on the darwin capture and not
  on the netlist LibreLane's Linux x64 build writes, each with why. They come
  from the flow-live run of 2026-10-28 (its `librelane-picorv32-runs`
  artifact) re-measured on the Apple M4 with the darwin arm64 build of the
  same OSS CAD Suite: the regenerator's mutant, simulated alone, the
  regenerator with `--case picorv32` on that run and on the darwin one, and
  `sdf_gate.py sweep --period 25 --period 6`. They gave the Linux job's
  numbers on its run and the recorded ones on the darwin run, which is what
  shows the netlists differ and the tools agree.
- **Outcomes in `gls.expected.json`:** pass or fail per run is the
  testbench's own `TEST PASSED` and exit status; difference counts are
  `gls_compare.py`'s classification of the simulators' VCDs, a measurement
  tool that shares no code with SimCrux.

## Models generated from the Liberty

- **The fixture library** `test/fixtures/liberty_models/cells.lib` is
  hand-written (no vendor text): sixteen cells covering `function` with the
  space-as-AND form, `three_state`, `ff` on either edge with clear, preset and
  `clear_preset_var`s, `latch`, a clock gate's state table, a table that
  contradicts its clock-gate type, an edge-sensitive table, an output without
  a function, an `ff_bank`, cells with no signal output and
  `power_down_function`. Its `README.md` gives every truth table, sequence and
  the expected unmodellable list, derived by hand from the Liberty strings
  before the generator existed; `test/fixtures/liberty_models/tb_cells.v`
  holds the same values as checks. Its "x and z" steps (an asynchronous input
  at x or z, a clock or enable through x, a state-table input no row matches)
  were added at review on 2026-12-30, derived by hand from the rules stated
  there, and its "The PDK-model oracle's fixed sequences" section writes the
  oracle's per-cell sequences by pin role.
- **The per-cell oracles** (`test/static/liberty_cell_models_live_test.dart`)
  read each library's Liberty and its PDK models from the PDK's own tree
  (ciel layout under `PDK_ROOT` or `~/.ciel`), rename every generated module
  to `lcm_gen_<cell>` and compile it beside the PDK model:
  `iverilog -g2012 -s tb -DFUNCTIONAL -DUNIT_DELAY=#1 <PDK models> gen.v tb.v`.
  The bench's sequences for a sequential cell come from that cell's Liberty
  `ff`, `latch` and clock-gate pin attributes, never from either model.
  The Yosys oracle reads the Liberty without `-lib`
  (`read_liberty -ignore_miss_func -ignore_miss_dir -ignore_miss_data_latch`),
  then the generated modules and `proc`, and runs `equiv_make <cell>
  lcm_gen_<cell>` and `equiv_status -assert` over every cell Yosys models, in
  three groups: the combinational cells after `equiv_simple`; the three-state
  cells after `techmap` maps Yosys's `$tribuf` to `EN ? A : 1'bz` (the
  multiplexer the generated assign reads as) and `equiv_simple -undef`, so z
  must meet z; the `ff` and `latch` cells after `clk2fflogic`, `equiv_simple
  -seq 2` and `equiv_induct`. For that last group the test rewrites only the
  generated module's storage block, from the cell's own Liberty `ff` or
  `latch` group, into `always @(posedge <clock> or posedge <set> or posedge
  <reset>)` or `always @*` with the `clear_preset_var` value while both
  asynchronous inputs are active; every assign the generator wrote (clock,
  next state, data, enable, clear, preset, outputs) is proved as written.
- **The gate-level cases** ran `simcrux flow gls <run> --models liberty` and
  `--models pdk` on the same runs and testbenches, then `gls_compare.py` on
  each pair of port dumps; the `pnl` compile and floating-supply cases and the
  MAC text dumps were run with `iverilog` and `vvp` directly on the generated
  file the planner wrote. Since 2027-01-01 the regenerator measures them too
  (`--models liberty --simcrux <built CLI>`: the models from `simcrux flow
  models` on the run's Liberty for `DEFAULT_CORNER`, with the run's named
  physical cells as `--physical`), and the `liberty` block of
  `gls.expected.json` holds their outcomes, written by hand from the table in
  `GLS-GATE.md` ("Gate-level cases, sky130A"), never from the regenerator's
  output. `x_bits_as_pdk` asks for the PicoRV32 x-asymmetry bit count to be
  the PDK models' on the same netlist in the same run.
