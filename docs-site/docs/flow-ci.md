# CI gate for implementation runs, from 1.2

From SimCrux 1.2, the standalone `simcrux` binary has a `flow` family of
subcommands that runs a project's flow entries, reads runs, gates them against
thresholds and exports them, with no window and no display server. This page has
the commands, the exit-code table and ready-made recipes. It is part of
[Implementation flow](flow.md).

<!-- vocabulary-guard: disclaimer begin -->
Results are findings, not signoff.
<!-- vocabulary-guard: disclaimer end -->

Every `simcrux flow` subcommand is open core and free. None of them transmits
telemetry, and `-h` or `--help` anywhere on the line prints the usage and exits
`0` before any file or tool is touched. `simcrux flow --version` prints
`simcrux <version>`.

## The commands {#commands}

```
simcrux flow run    [--entry <name>]... [--allow-project-tooling] [--json] [<project>]
simcrux flow ingest <run-dir|report.json>... [--paths <n>] [--json]
simcrux flow gate   <run-dir|report.json>
                    [--fail-on-wns <ns>] [--fail-on-hold-wns <ns>] [--fail-on-fmax-below <MHz>]
                    [--fail-on '<metric><op><value>']... [--baseline <file>]
                    [--sarif <out>] [--junit <out>] [--json]
simcrux flow export <run-dir|report.json> --format json|junit|sarif|html --out <file>
                    [--paths <n>]
simcrux flow gls    <run-dir> [--entry <name>] [--test <name>]... [--netlist nl|pnl]
                    [--strict-x] [--clock <port>] [--allow-project-tooling]
                    [--junit <out>] [--json]
simcrux-pro flow gls --sdf <corner> <run-dir> [the options of simcrux flow gls]
```

- **`flow run`** runs the project's `flow:` entries (`simcrux.yaml` in the
  current directory by default), all of them or the ones named with `--entry`.
  Each entry prints `flow/<name>: <verdict>` and its run directory. An entry
  name that does not exist is a usage error. The keys that choose a program
  need `--allow-project-tooling`, as for [any project](flow.md#flow-block).
  `Ctrl+C` or a termination signal cancels the run, kills its whole process
  tree, and exits `130` or `143`.
- **`flow ingest`** lists the runs under the paths you give and writes nothing.
  See [Ingesting runs](flow-ingest.md#cli).
- **`flow gate`** reads one run and decides whether it passes.
- **`flow export`** writes one run as JSON, JUnit XML, SARIF or a self-contained
  HTML page, and exits `0`.
- **`flow gls`** reruns a LibreLane run's tests at gate level and compares the
  ports with RTL. It is free, and its exit codes (the same family, read for a
  gate-level run) are on [Gate-level simulation](flow-gate-level.md#cli).
  <span class="tier tier-pro">Pro</span> `simcrux-pro flow gls --sdf` adds the
  delays of the run's SDF file, with no timing checks; see [Delay-annotated
  simulation](flow-gate-level.md#sdf) for its label and exit codes.

Results go to stdout and diagnostics to stderr. `--json` prints one document on
stdout with the exit code and its label.

## The JSON document {#json}

`flow ingest --json` prints one `simcrux-flow/1` document per run (in `runs`),
and `flow export --format json` writes the same document for one run: the kind,
the verdict, the reader, the steps, the metrics, the WNS and its derivation for
a nextpnr run, `timing_paths` (how many paths the run's report lists), and,
from SimCrux 2.1, `worst_paths`: the run's worst timing paths with their
mapping to your RTL, the paths and mapping the
[Flow Runs panel](flow-runs.md#paths) shows, in its order, worst first.

`--paths <n>` sets how many: 10 by default, `0` for none. A negative or
fractional count is a usage error (exit `64`), and so is `--paths` on
`flow ingest` without `--json` or on `flow export` with any other format, where
nothing lists paths. `flow gate --json` lists no paths.

Each entry of `worst_paths` has, in this order:

| Member | What it is |
|---|---|
| `rank` | The path's place in the tool's report, from 1 |
| `clock` | The clock that captures the path, else the one that launches it; absent when there is neither |
| `startpoint`, `endpoint` | The cells, as the tool names them |
| `delay_ns` | The path delay the tool reported |
| `slack_ns` | The slack, only when the tool reports one: a LibreLane run's OpenSTA listing does; a nextpnr report does not, and SimCrux derives none |
| `fidelity` | How near the path maps to your RTL, the weaker of its two ends: `register`, `statement`, `span` (shown as **Block** in the panel) or `unmapped`. See [the fidelity labels](flow-runs.md#mapping) |
| `startpoint_mapping`, `endpoint_mapping` | Where each end lands: its `fidelity`, the `register` when one is named, and `spans` when known |
| `segments` | Each segment's `type` (the tool's own word), its `from` and `to` cells, the `net` of a routing segment, its `delay_ns` and its `mapping` |

A span has the `file` as synthesis recorded it, which can be an absolute path on
the machine that ran synthesis, its `start_line`, and its `start_col`,
`end_line` and `end_col` when recorded. The first span of a register mapping is
the register's declaration. A run whose netlist is not there lists its paths
with every mapping `unmapped`.

The paths are the ones the report you name lists, whatever the file is called.
The command line knows no project, so it never reads a flow entry's
[`netlist:`](projects-and-simulators.md#flow-netlist) setting: a nextpnr run
maps through the run directory's `synth.json`, else the one top-level `*.json`
there that reads as a Yosys netlist. A run whose netlist only `netlist:` names
is mapped in the panel and lists `unmapped` here; copy the netlist into the run
directory as `synth.json` to map it from the command line.

For example, the worst path of an iCE40 nextpnr run of a 24-bit adder, cut to
one of its 53 segments:

```json
{
  "rank": 1,
  "clock": "clk$SB_IO_IN_$glb_clk",
  "startpoint": "src_a_SB_DFF_Q_23_DFFLC",
  "endpoint": "sum_q_SB_DFF_Q_DFFLC",
  "delay_ns": 16.419000029563904,
  "fidelity": "register",
  "startpoint_mapping": {
    "fidelity": "register",
    "register": "src_a",
    "spans": [{"file": "path_adder.v", "start_line": 10, "start_col": 14, "end_line": 10, "end_col": 19}]
  },
  "endpoint_mapping": {
    "fidelity": "register",
    "register": "sum_q",
    "spans": [
      {"file": "path_adder.v", "start_line": 12, "start_col": 14, "end_line": 12, "end_col": 19},
      {"file": "path_adder.v", "start_line": 16, "start_col": 14, "end_line": 16, "end_col": 27}
    ]
  },
  "segments": [
    {
      "type": "routing",
      "from": "src_a_SB_DFF_Q_23_DFFLC",
      "to": "sum_q_SB_DFF_Q_24_D_SB_LUT4_O_LC",
      "net": "src_a[0]",
      "delay_ns": 1.7610000371932983,
      "mapping": {"fidelity": "register", "register": "src_a", "spans": [{"file": "path_adder.v", "start_line": 10, "start_col": 14, "end_line": 10, "end_col": 19}]}
    }
  ]
}
```

The SARIF that `flow gate --sarif` and `flow export --format sarif` write maps a
nextpnr run's worst path per clock the same way, so its finding points at the
same register and line.

## Thresholds {#thresholds}

`flow gate` with no threshold passes when the run's verdict is **Met** and
fails when it is **Violated**. With thresholds, or a baseline, they decide
**instead of** the verdict: a nextpnr run that missed its clock target still
passes `--fail-on-fmax-below 50` when it reached 60 MHz.

| Option | Fails the run when |
|---|---|
| `--fail-on-wns <ns>` | The worst setup slack (`timing__setup__wns`, the minimum across corners) is below the limit. `--fail-on-wns 0` fails any negative slack. |
| `--fail-on-hold-wns <ns>` | The worst hold slack (`timing__hold__wns`) is below the limit |
| `--fail-on-fmax-below <MHz>` | The achieved clock (`fmax__achieved__mhz`) is below the limit |
| `--fail-on '<metric><op><value>'` | The comparison holds. `op` is one of `<`, `<=`, `==`, `>=`, `>`, for example `--fail-on 'route__drc_errors>0'`. Repeatable. Quote it, so the shell does not read `>` as a redirect. |
| `--baseline <file>` | A metric that matters has got worse than in the baseline. The file is a flat metrics document, or a `flow export --format json` document, whose `metrics` object is used. |

For a nextpnr run the slack is a period slack, `1000/constraint - 1000/achieved`
nanoseconds per clock, and `--json` names the derivation. A threshold whose
metric the run does not have makes the run **could not be evaluated** (exit `2`),
and that outranks a threshold that failed. A run that stopped, did not run or is
unrecognized cannot be gated at all.

`--sarif <out>` and `--junit <out>` write the findings as the gate runs. The SARIF
file can be opened in [LintCrux](https://docs.lintcrux.app/opening-flow-sarif).

## Exit codes {#exit-codes}

| Code | Name | Meaning |
|---|---|---|
| `0` | met | Every threshold is met, or there are none and the flow verdict is Met |
| `1` | violated | A threshold or the flow verdict is violated. Findings are printed. |
| `2` | could not evaluate | The flow stopped before it produced the metric, the report is missing, or a threshold's metric is absent. For `flow run` or `flow ingest` over several runs, any run that could not be read wins over a violated one. |
| `3` | organization threshold violated | An organization's signed policy threshold failed, apart from your own. Only `simcrux-pro flow gate` and the desktop app's `--ci` return it; `simcrux flow` never does. |
| `64` | usage | An unknown flag, a missing value or path, an unknown entry or subcommand |
| `65` | data error | A report or metrics file exists but cannot be converted |
| `77` | license required | `simcrux-pro flow compare`, `flow baseline write` or `flow gls --sdf` was refused for want of a Pro license, or a named license file could not be read. `simcrux flow` never returns it. |
| `130`, `143` | interrupted | Canceled with `Ctrl+C` or a termination signal. The run's process trees were killed. |

The codes are disjoint on purpose: a pipeline can tell "the design has
findings" (`1`) from "the flow could not be evaluated" (`2`) from "the command
line was wrong" (`64`). When one invocation has both a violation and something it
could not evaluate, it exits `2`.

The usage code for `simcrux flow` is `64`, where the older `simcrux --ci`, the
importers and `export-dashboard` keep their `2` (see
[Command line & CI](cli.md#exit-codes)). Both are stable.

### Organization thresholds, `3` {#org}

<span class="tier tier-enterprise">Enterprise</span> A signed policy file can
set [`flowGateThresholds`](administration.md#flow-thresholds), checked beside
yours and never in place of them. `simcrux-pro flow gate` and a `--ci` run of the
desktop app evaluate them and exit `3` when one fails. The order, highest first,
is `2`, then `3`, then `1`: a gate that could not evaluate is never turned into
`3`, and an organization violation outranks your own, so a pipeline can tell the
organization's rule from your threshold. `0` is returned only when both are met.

The same `flow gate` line can therefore exit `1` in `simcrux` and `3` in
`simcrux-pro` when the only failing threshold is the organization's. The open
`simcrux` binary reads no organization policy, so a pipeline that must enforce
one calls `simcrux-pro flow gate` or the desktop app's `--ci`.

### The desktop app's `--ci` {#ci}

`simcrux project.yaml --ci` runs flow entries as tests, with the exit codes on
[Command line & CI](cli.md#exit-codes): a **Violated**, **Stopped** or
**Did not run** entry is a failed test that counts toward `--fail-threshold`.
Exit `3` is added only when an organization's flow threshold fails, over a run
whose own code was `0` or `1`.

## Recipes {#recipes}

Match `0`, `1`, `2` and `3` explicitly and treat anything else as unexpected, so
a new code can never pass as a green job.

A shell step, for any CI system:

```bash
set +e
simcrux flow gate runs/blinky_ecp5/simcrux-20261021T120000Z --fail-on-wns 0
code=$?
case "$code" in
  0) echo "gate: met" ;;
  1) echo "gate: findings, a threshold or the flow verdict is violated"; exit 1 ;;
  2) echo "gate: could not evaluate the run"; exit 1 ;;
  3) echo "gate: an organization threshold failed"; exit 1 ;;
  *) echo "gate: unexpected, code $code"; exit 1 ;;
esac
```

A GitHub Actions job that runs the entry, gates it, and keeps the evidence:

```yaml
jobs:
  fpga:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@v4
      - name: Run the flow entry
        shell: bash
        run: |
          set +e
          simcrux flow run --entry blinky_ecp5 simcrux.yaml
          code=$?
          case "$code" in
            0) echo "run: met" ;;
            1) echo "run: findings, an entry is violated; the gate below decides" ;;
            2) echo "run: could not evaluate"; exit 1 ;;
            3) echo "run: an organization threshold failed"; exit 1 ;;
            *) echo "run: unexpected, code $code"; exit 1 ;;
          esac
      - name: Gate the run and write the SARIF
        shell: bash
        run: |
          set +e
          run=$(ls -d runs/blinky_ecp5/*/ | tail -n 1)
          simcrux flow gate "$run" --fail-on-wns 0 --sarif flow.sarif --junit flow.xml
          code=$?
          case "$code" in
            0) echo "gate: met" ;;
            1) echo "gate: findings"; exit 1 ;;
            2) echo "gate: could not evaluate"; exit 1 ;;
            3) echo "gate: an organization threshold failed"; exit 1 ;;
            *) echo "gate: unexpected, code $code"; exit 1 ;;
          esac
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: flow-findings
          path: |
            flow.sarif
            flow.xml
            runs/
```

The runner needs Yosys and nextpnr on `PATH`, for example from an
[OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) unpacked in an
earlier step, and the `simcrux` binary from
[Command line & CI](cli.md#two-front-doors).
