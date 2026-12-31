# Liberty cell-model fixture

`cells.lib` is a hand-written Liberty library (no vendor text) for the
generator in `lib/services/flow/gate_level/liberty_cell_models.dart`. This file
was written before the generator, and every expectation below is derived by
hand from the Liberty strings and the Liberty Reference Manual's semantics,
never from the generator's output. The unit tests
(`test/services/flow/gate_level/liberty_cell_models_test.dart`) check the
structure and the unmodellable list; the live test
(`test/static/liberty_cell_models_live_test.dart`, tag `oss-cad-live`)
simulates every sequence below under Icarus against the generated module.

Grammar used (Liberty Reference Manual, `function` attribute): `!` before and
`'` after invert, `^` is XOR, `*`, `&` and white space between two operands
are AND, `+` and `|` are OR. `three_state` is true when the output is high
impedance. In an `ff`, `clocked_on` names the edge (`"CLK"` rising, `"!CLK"`
falling), `next_state` is captured on it, `clear` forces IQ to 0 and
`preset` to 1, asynchronously and by level; while both are active IQ takes
`clear_preset_var1` and IQN `clear_preset_var2`. A `latch` follows
`data_in` while `enable` is 1 and holds while it is 0. A `statetable` row is
`inputs : current state : next state`, with `-` a don't-care input and `N`
hold.

## Expected unmodellable cells

| Cell | Reason | Why |
|---|---|---|
| `ICG_BAD` | `statetable_disagrees` | Its table is transparent while `CLK` is high, which `latch_posedge` forbids: with `CLK` 1, `GATE` 0 and the latch holding 1, the table gives `M0` 0 and `GCLK` 0 where the type holds `GCLK` at 1 |
| `EDGE_ST` | `statetable_edge` | Its table has `R` and `~R` entries |
| `NOFUNC` | `no_function` | Output `Y` has neither `function` nor `state_function` |
| `BANK` | `bank` | An `ff_bank` group |

Every other cell is written: `INV`, `NAND2`, `XOR2`, `TBUF`, `DFF`, `DFFN`,
`DFFRS`, `LATCH`, `ICG`, `DECAP`, `ANTENNA`, `ISO`.

## Ports

Signal pins in Liberty order, then the `pg_pin`s `VPWR`, `VGND` only under the
power define. `DECAP` has no signal port. `ANTENNA` has the one input `A` and
no logic.

## Combinational cells (every input combination)

| Cell | Function | Truth table |
|---|---|---|
| `INV` | `!A` | A=0: Y=1; A=1: Y=0 |
| `NAND2` | `!(A B)`, the space is AND | AB=00: 1; 01: 1; 10: 1; 11: 0 |
| `XOR2` | `A^B` | 00: 0; 01: 1; 10: 1; 11: 0 |
| `TBUF` | `A`, `three_state : "!EN"` | EN=0: Y=z for A=0 and A=1; EN=1: Y=A |
| `ISO` | `A`, `power_down_function : "!VPWR + VGND"` | without the define Y=A; with it, VPWR=1 and VGND=0: Y=A; VPWR=0 (or VGND=1): Y=x |

## Sequential cells (in order; each line is the state after the step)

`DFF` (`clocked_on : "CLK"`, `next_state : "D"`):

1. CLK=0, D=1, then CLK rises: Q=1.
2. D=0 while CLK is high: Q=1 (no capture).
3. CLK falls: Q=1 (the inactive edge holds).
4. CLK rises: Q=0.
5. D=1, CLK falls: Q=0.

`DFFN` (`clocked_on : "!CLK"`): the same steps with the edges swapped.

1. CLK=1, D=1, then CLK falls: Q=1.
2. D=0, CLK rises: Q=1 (the inactive edge holds).
3. CLK falls: Q=0.

`DFFRS` (`clear : "!RN"`, `preset : "!SN"`, `clear_preset_var1 : L`,
`clear_preset_var2 : H`), clock idle low unless a step says otherwise:

0. A second instance with RN=0 and SN=1 from time zero and no clock edge:
   Q=0, QN=1 at once (clear is a level, so it holds from the start).
1. RN=1, SN=1, D=1, CLK rises then falls: Q=1, QN=0.
2. RN=0 (clear alone): Q=0, QN=1. RN=1 (released): Q=0, QN=1 (held).
3. SN=0 (preset alone): Q=1, QN=0. SN=1 (released): Q=1, QN=0 (held).
4. RN=0 and SN=0 (both): Q=0, QN=1 (the `clear_preset_var`s L and H).
5. RN=1 (clear released first, preset still active): Q=1, QN=0.
6. SN=1 (preset released): Q=1, QN=0 (held).
7. RN=0 and SN=0 again: Q=0, QN=1.
8. SN=1 (preset released first, clear still active): Q=0, QN=1.
9. RN=1 (clear released): Q=0, QN=1 (held).
10. D=1, CLK rises: Q=1. RN=0: Q=0. With CLK still high, RN=1: Q=0 (no
    capture on a release). CLK falls, then rises: Q=1 (the next edge
    captures).

`LATCH` (`enable : "G"`, `data_in : "D"`):

1. G=1, D=1: Q=1. D=0: Q=0 (open: follows D).
2. D=1: Q=1. G=0: Q=1. D=0: Q=1 (closed: holds).
3. G=1: Q=0.

`ICG` (`latch_posedge`; table `L L : - : L`, `L H : - : H`, `H - : - : N`;
`GCLK = CLK M0`):

1. CLK=0, GATE=0: GCLK=0. CLK=1: GCLK=0 (gated off).
2. CLK=0, GATE=1: GCLK=0. CLK=1: GCLK=1 (passes).
3. With CLK=1, GATE=0: GCLK=1 (the latch is closed while CLK is high).
4. CLK=0: GCLK=0; the latch takes GATE=0. CLK=1: GCLK=0.
