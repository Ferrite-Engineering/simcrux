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
| `DFF_MS` | `master_slave` | Its `ff` has `clocked_on_also`: a master-slave flip-flop clocked on two edges, which a single-edge model would get wrong |
| `DFF2` | `bank` | Two `ff` groups in one cell |

`DFF_MS` and `DFF2` were added at review on 2026-12-31, derived by hand from
the Liberty Reference Manual's `ff` group (`clocked_on_also` names the slave
clock of a master-slave flip-flop) before the generator's check was written.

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

## x and z

Added at review on 2026-12-30, derived by hand from the rules the Liberty
Reference Manual leaves open and the generator states (an unknown that may
change the state makes it x; one that cannot leaves it alone), never from the
generator's output. The steps continue each cell's sequence above.

`DFF`, a clock through x (after step 5: CLK=0, D=1, Q=0):

6. CLK=x: Q=x (0 to x may have been a rising edge, and Q differs from D).
7. CLK=1: Q=x (x to 1 may have been one too).
8. CLK=0, then CLK rises: Q=1 (a clean edge captures D).
9. CLK=0, then CLK=x: Q=1 (Q already equals D, so an edge would change
   nothing). CLK=1: Q=1.
10. D=0, then CLK=x (1 to x): Q=1. CLK=0 (x to 0): Q=1 (neither can have been
    a rising edge).

`DFFRS`, an asynchronous input at x or z (after step 10: CLK=1, RN=SN=1,
Q=1):

11. CLK=0. RN=x: Q=x, QN=x (the clear may be active).
12. RN=1: Q=x, QN=x (a release never captures).
13. D=0, then CLK rises: Q=0, QN=1.
14. CLK=0. SN=z: Q=x, QN=x (z on an input reads as x). SN=1: Q=x.
15. D=1, then CLK rises: Q=1, QN=0.

`LATCH`, an enable at x (after step 3: G=1, D=0, Q=0):

4. G=0, then D=1: Q=0. G=x: Q=x (the latch may be open, and Q differs
   from D).
5. G=0: Q=x (closed, holding the unknown). G=1: Q=1.
6. G=0, then G=x: Q=1 (Q equals D, so opening would change nothing).

`ICG`, an input no table row matches (after step 4: CLK=1, GATE=0):

5. CLK=0, then GATE=x: GCLK=0. No row of the table matches GATE=x, so M0 is
   x; GCLK is `CLK M0`, and CLK=0 makes it 0.
6. CLK=1: GCLK=x (the `H - : - : N` row holds the unknown M0).
7. CLK=0, then GATE=1: GCLK=0. CLK=1: GCLK=1.

## The PDK-model oracle's fixed sequences

The live test's per-cell oracle on the three PDK libraries (design §7.1 step
2) compares every generated module with the PDK's own model after every input
change. It needs no expected values, so its sequences are written here by pin
role, as the design asks, and drawn from each cell's Liberty: a flip-flop's
`clocked_on` pins are the clock, its `clear` and `preset` pins the
asynchronous inputs, its `next_state` pins (other than the state variables)
the data, scan and enable inputs; a latch's `enable` and `data_in` pins; a
clock gate's `clock_gate_clock_pin`, `clock_gate_enable_pin` and
`clock_gate_test_pin`. "Active" and "idle" values are found by evaluating
each expression, so an active-low reset is driven low to assert it. Every
step changes one pin, or the data pins together while the clock and the
asynchronous inputs hold still, and is compared 10 ns later; the order is
fixed:

`ff` cells, clock idle (its `clocked_on` false) unless a step says otherwise,
both asynchronous inputs inactive:

1. Capture and hold, for every value of the data pins (D, scan data, scan
   enable, data enable: every combination): the data pins set with the clock
   idle; the clock's active edge; the data pins inverted while the clock is
   active (no capture); the inactive edge (hold).
2. Each asynchronous input alone, with the clock idle, from each state
   (0 and 1, captured first): asserted, then released.
3. Both asserted, then clear released first; both asserted again, then
   preset released first.
4. Each asynchronous input released while the clock is active: capture the
   other value first, clock idle; assert; clock active; release (no capture);
   clock idle; clock active (the next edge captures).

`latch` cells, both asynchronous inputs inactive:

1. Enable active; data through every combination (transparent); enable
   inactive; data through every combination again (held); enable active.
2. The asynchronous sequences of `ff` steps 2 and 3 with the enable
   inactive, and step 4 with the enable active in place of the clock.

Clock gates:

1. For every value of the enable and test pins: clock low; the pins set;
   clock high; each pin toggled and restored while the clock is high; clock
   low.

A state table that is not a clock gate has no named roles; its fixed sequence
is the next one alone.

The walk from all inputs at 0 to the first step, and back to 0 after the
last, is one pin at a time. Every cell with storage or a state table then
also takes, from every input combination (up to eight inputs, visited in
Gray-code order so each move is one pin), each single input flipped and
restored; after that every cell takes the 1,200-step pseudo-random walk of
single input changes of the original oracle. A cell whose pin roles cannot be found prints `NOROLE`, and one whose
sequence did not finish prints no `SEQ` line; either fails the test, so no
sequential cell is left to the random walk alone.
