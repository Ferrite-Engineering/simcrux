# Waveforms & debug

When a test fails, the next thing you want is the waveform. SimCrux manages
waveform capture as part of the run (which tests dump, in what format, and
where) and hands a failing test's dump to WaveCrux in one click, with a
suggested set of signals.

## Capture policy {#policy}

Dumping every signal on every test is expensive, so SimCrux makes it a policy
with `waveform:` at the `defaults:`, suite or test level:

```yaml
defaults:
  waveform:
    capture: on_failure   # always | on_failure | on_demand | never
    format: fst           # fst | vcd | ghw
```

| `capture:` | Behavior today |
|---|---|
| `on_failure` (default) | The simulator is asked for a dump on every run. A failing test keeps its dump. |
| `always` | The simulator is asked for a dump on every run, and every test keeps its working directory, its logs and its dump: passing tests included, with or without a dump. |
| `on_demand` | No dump is requested. Use **Re-run with waveform** when you need one. |
| `never` | No dump is requested. |

A simulator cannot know it will fail before it runs, so `on_failure` dumps
every run and keeps the dump only where it matters:

- A **failing** test keeps its dump in its retained working directory.
  Retained directories are pruned automatically (the 50 most recent, 2 GiB at
  most) in the desktop app and under `simcrux --ci` alike, and an empty
  `.simcrux-keep` file pins a directory you want to survive pruning.
- A **passing** test's dump is moved, in the desktop app, into a small archive
  (the 25 most recent, 512 MiB at most) so **Open in WaveCrux** can still open
  it. Under `simcrux --ci` it is deleted with the test's working directory.

With `always`, every passing test keeps its working directory exactly as a
failing test does, in the app and under `--ci`: its logs, its dump when it
wrote one, and for a formal check the SymbiYosys task folder. A passing
`prove` writes no trace, and its folder is kept all the same, so its
`logfile.txt` and the result's log still hold the proof's summary line
(`successful proof by k-induction`, or by PDR). The same pruning applies, with
one difference: kept passing folders rank behind every failure, so they are
removed first and never cost a failing test's folder its place among the 50.
Pin anything you need to keep with `.simcrux-keep`.

## Format {#format}

`format:` selects the dump format; `fst` is the default.

- **GHDL** writes the dump itself (`--vcd=`, `--fst=`, or `--wave=` for GHW).
  `ghw` is GHDL-only.
- **Icarus** and **Verilator** testbenches must call `$dumpfile` / `$dumpvars`
  themselves. SimCrux only selects the format (`vvp -fst`, `verilator
  --trace-fst` or `--trace`) and records the newest `.fst` / `.vcd` in the
  working directory. The simulator writes the selected format into whatever
  file name the testbench gives `$dumpfile`, so `$dumpfile("wave.vcd")` under
  `fst` holds FST data; WaveCrux reads the file by its content. From 2.1 the
  Verilator main SimCrux generates turns tracing on before time 0, so the
  testbench needs no `` `ifdef VERILATOR `` block to make `$dumpvars` work.

SimCrux does not convert between formats.

### FST and lz4 on Verilator {#verilator-lz4}

From Verilator 5.050, an FST build compiles against the system **lz4**
library, and Verilator passes the compiler no path to it. On Apple Silicon
Homebrew, lz4 lives in `/opt/homebrew`, which the compiler does not search by
default. From 2.1, SimCrux handles this for FST builds on Verilator 5.050 and
newer:

1. If `pkg-config liblz4` answers, SimCrux passes its flags to the build
   (`-CFLAGS` and `-LDFLAGS`). `brew install lz4 pkg-config` is all a Mac
   needs.
2. Otherwise, if `lz4.h` is on `CPATH` or `CPLUS_INCLUDE_PATH`, or in
   `/usr/include` or `/usr/local/include`, the build goes ahead unchanged.
3. Otherwise, when your project left `format:` unset, the test is recorded as
   **VCD** instead, and the compile log says `Recording this waveform as VCD
   instead` with the reason. Nothing fails.
4. Otherwise, when your project wrote `format: fst`, SimCrux keeps your choice
   and the compile fails with a message naming lz4. Install lz4 and
   pkg-config, or make lz4 visible to the compiler (for example
   `CPATH=/opt/homebrew/include` and `LIBRARY_PATH=/opt/homebrew/lib` in the
   environment SimCrux starts from), or set `format: vcd`.

Earlier Verilator releases carry their own compressor and need none of this.

## Waveform path tracking {#path}

SimCrux records the dump path on each result and shows it in the Details
panel's **Waveform** field, next to the **Working dir**. You never have to
remember which build directory a given test wrote into: the result knows.

## Open in WaveCrux {#debug}

With a waveform captured, the Details panel's **Open in WaveCrux** action hands
that file to [WaveCrux](https://wavecrux.app), the suite's waveform viewer, over
the cross-probe (CXP) link, with a suggested signal list. WaveCrux must be running on the same
machine, and CXP enabled in both apps (**Settings → CXP Cross-Probe**, on by
default). SimCrux then reports what WaveCrux did, for example "Opened in
WaveCrux.", "WaveCrux is not connected", or "This test did not capture a waveform". The
full list of notices, and how the hand-off works, is on
[Cross-probe & the suite](integrations.md#deep-link).

### Where the cursor lands, from 2.1 {#cursor}

When a failing test's message names the time it failed at, **Open in
WaveCrux**, **Cross-probe to** and **Cross-Probe Selection** send that time
with the dump, and from WaveCrux 2.1 the cursor lands there. For example, a
PicoRV32 testbench that prints

```text
TEST FAILED: trap at 220 ns: illegal instruction 0x0ff0000f at pc 0x00000004
```

opens with the cursor at 220 ns. SimCrux reads the time when the message
names exactly one, with a unit (`fs`, `ps`, `ns`, `us`, `ms` or `s`), in forms
such as `at 220 ns`, `@ 220ns`, `time 220 ns`, `t=220ns`, or a `$display`
`%t` timestamp at the start of a line (`220 ns: ERROR ...`, `[220000 ps] ...`).
A number without a unit, two different times, or no time at all opens the dump
at time 0, as before: SimCrux never guesses. To print a unit with `%t`, set
one with `$timeformat`, for example `$timeformat(-9, 0, " ns", 0);`.

### Choosing the signals, from 2.1 {#signals-of-interest}

By default the suggestion is every signal under the test's `top:` scope, which
for a full testbench can be hundreds. To open on the few that explain a
failure, list them under `signals_of_interest:` at `defaults:`, a suite or a
test (the nearest list wins; see [Defaults & inheritance](projects-and-simulators.md#inheritance)):

```yaml
suites:
  cpu:
    tests:
      - name: illegal_insn
        top: tb
        signals_of_interest:
          - tb.dut.trap      # selected when WaveCrux opens
          - tb.dut.pc
          - tb.dut.insn
          - tb.dut.reg_*     # a glob: every signal whose path matches
```

WaveCrux places them in that order and selects the first that matches. Write
each path from the testbench down, as Icarus names it. Verilator puts the
whole model inside a `TOP` scope (`TOP.tb.dut.pc`), and SimCrux adds it for
you: it reads the VCD header to see whether the dump is wrapped. An FST header
is not read, so for every FST, whichever simulator wrote it (a cocotb test may
run Verilator), SimCrux sends each name both with and without `TOP.`, and
WaveCrux uses the one that matches. A name that matches nothing in the dump is
skipped.

The list must name at least one signal, each entry a non-empty string, none
twice; otherwise the project does not load, and the error names the key, the
suite or test, and the line. Formal rows ignore the list: their suggestion
comes from the scopes at the top of the counterexample trace (see below).

## Formal counterexamples, from 1.2 {#formal}

A [formal](formal.md) row has a waveform too: the counterexample (or cover
witness) trace SymbiYosys or EQY wrote for the failing property, which SimCrux
records on the row as it would a simulation dump. **Open in WaveCrux**,
**Cross-probe to** and **Cross-Probe Selection** send it to WaveCrux together
with the step the solver reported, counting the trace's initial state as step 0.
From WaveCrux 1.2 the cursor lands on that step. When no property states a step,
or the task checks more than one clock, the trace opens without one; SimCrux
never guesses.

An equivalence check sends one trace for each failing partition, and WaveCrux
groups its gold and gate scopes as a pair with the miter's comparison signals
first. The trace also carries the solver's own `smt_step` and `smt_clock`
counters. From WaveCrux 1.2 they are listed, in one unnamed root scope ahead of
the named scopes; earlier versions did not show a variable declared outside every
scope. See
[Receiving a formal trace](https://docs.wavecrux.app/automation-and-collaboration#cxp-formal).

## Re-run with waveform {#rerun}

If a test ran under `capture: on_demand` or `never` and then failed, you do not
have a dump yet. The Details panel's **Re-run with waveform** re-runs it with
`capture` forced to `always`; then click **Open in WaveCrux** on the fresh
result. This is the common path for projects that keep dumps off by default: a
waveform on demand for the one test you are chasing.

It runs only that test. **Re-run Selected Test** does the same with the test's
own capture policy.

## Open testbench source {#source}

**Open testbench source** opens the test's testbench in your editor at line 1: the source whose file name matches the `top` module (or `<top>_tb`), otherwise
the first source. Configure the editor in **Settings → Editors**: pick
**VS Code**, **Sublime Text**, **Vim** or **Emacs**, or write a **Custom**
command using the `{file}`, `{line}` and `{column}` placeholders.

## The failure-to-waveform loop {#loop}

1. **Run with on-failure dumping.** Keep the default `capture: on_failure` and
   run (++f5++). Testbenches must dump (`$dumpfile` / `$dumpvars`) for Icarus and
   Verilator.
2. **Select the failure.** Click the **Failures** preset and click the row. The
   Details panel shows a **Waveform** path if one was captured.
3. **No dump? Re-run with waveform.** If the test ran under `on_demand` or
   `never`, click **Re-run with waveform**.
4. **Open it in WaveCrux.** Click **Open in WaveCrux**. WaveCrux opens the dump
   with the suggested signals; trace the bug from there.

!!! tip "Worked example"
    The [Triage failures & open the waveform](cookbook-triage-failures.md) recipe
    walks this loop end to end.
