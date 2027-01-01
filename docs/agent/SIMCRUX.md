# SimCrux for coding agents

SimCrux runs simulation and formal regressions from a `simcrux.yaml` (Icarus,
Verilator, GHDL, cocotb, SymbiYosys and EQY tasks, the RISC-V suites) and
answers from the command line or over the Model Context Protocol. This file is
for an agent, and for the person who configures one: when to call SimCrux, how
to read what it returns, and how to cite it so a person can check the answer.

## Starting the server

```
simcrux mcp --root <project directory>
```

The server speaks MCP over stdin and stdout. Every path a tool receives must be
inside `--root` (the working directory when omitted). Before `run` starts, the
`simcrux.yaml` is read the way the run reads it, and every file it reads on the
way (included project files, `.f` filelists) and every file and directory it
names (sources, include directories, `.sby` and `.eqy` files, the RISC-V
corpora, flow configurations, constraints and a nextpnr entry's
`include_dirs`, where the results go) must be inside the root too. A path
outside it, a symbolic link that leads outside it, or a network path is
refused, and nothing is run. A source file's own `` `include `` is read by the
simulator or by Yosys, which the check does not see.

The server opens no listening socket. Its only network traffic is a usage
count: for each tool call, the tool's name, its outcome and how long it took,
never an argument, a path or a name from your design. The count is sent only
when usage sharing is on in the SimCrux desktop app on that machine
(**Send anonymous usage statistics** under Settings > Privacy), and never when
the `CI` environment variable is set.

Only `run` writes: the `results.ndjson` and `results.summary.json` where the
config puts them, as `simcrux --ci` writes them for the same config, and the
work folders of its tests in the project's own `.simcrux/scratch` folder,
beside the `simcrux.yaml`. A test's work folder holds its logs and its
waveform, so a WaveCrux server started with the same `--root` can open the
waveform `run` reports, and a `wavecrux://` link to it stays valid. When
SimCrux makes `.simcrux/scratch`, it writes a `.gitignore` holding `*` into
it, so nothing in it is committed; the project's own `.gitignore` is never
changed. From the command line, `simcrux run` does the same when given
`--root <project directory>`; without it, and with `--ci`, the work folders go
to SimCrux's own scratch in the system temporary directory. A log is read only
inside the root or SimCrux's own scratch. The simulators are the ones on
`PATH`.

The server offers no way to run what a project file names
(`--allow-project-tooling`), to write an export, to change how many failing
tests' folders are kept, or to move the gate (`--fail-threshold`,
`--fail-on-vacuous`): a person does those from the command line. A project
that needs project tooling fails to load, and the document names the flag.

SimCrux Pro's command line serves the same four tools with the same inputs,
and a fifth, `compare`. It starts the same way, `mcp --root <project
directory>`, and also takes `--license-file <path>`.

Under a Pro license its `trend` also gives the test's flakiness class, and
`compare` compares a run with a baseline run. It reads the license again on
every `trend` and `compare` call: the `--license-file` given, then the
`SIMCRUX_LICENSE_FILE` variable, then the organization's policy file. Below
Pro, `trend` answers the history and says it left the class out, and
`compare` answers `licence_error` and compares nothing.

Each tool is also a command, with the same inputs as flags and the same output
with `--json`:

```
simcrux run simcrux.yaml --json
simcrux results results.ndjson --status fail --json
simcrux test results.ndjson alu/sub_fail --json
simcrux trend alu/sub_fail runs/*.ndjson --json
```

A tool's text is byte for byte what the command writes, so a script and an
agent read the same document. `simcrux --ci <config> --json` is a different,
older document (`{"totals": ...}`) and does not change. A `--ci` run that
selects no test exits 2, as `run` answers `input_error` (`run.no_tests`).

## When to call it

- **Before you say that the tests pass.** Run the regression, and report the
  outcome and the totals the document gives.
- **After you change RTL or a testbench.** Run again; compare with an earlier
  run's `results.ndjson` through `results`, or follow one test through `trend`.
- **When a test fails.** `test` gives its failure message, the log line it came
  from, the end of its log, the seed and the parameters it ran with.
- **When a run was made elsewhere** (a CI job, a colleague). Read its
  `results.ndjson` with `results`; nothing is run again.
- **Before you say a change broke nothing** (SimCrux Pro). `compare` the new
  run's `results.ndjson` with a baseline run's: it names every test that
  passed in the baseline and does not pass now.

## The tools

| Tool | Returns | Limits |
|---|---|---|
| `run` | Runs the config and returns the run, its totals and each test: status, failure message, log, waveform, failures first | `limit`: default 100, at most 1000; `filter`: only tests whose id contains it; `max_parallel` |
| `results` | The same for a run already written, read from its `results.ndjson` | `limit` as `run`; `status`: only tests with these statuses |
| `test` | One test of a run: its row, `seed`, `parameters`, `kill_signal`, `first_failure` and the end of its log | `lines`: default 100, at most 1000, and at most 64 KiB |
| `trend` | One test's history across `results.ndjson` files, newest first: status and runtime in each; from SimCrux Pro under a Pro license, its flakiness class | `runs`: at most 200 |
| `compare` | SimCrux Pro only. A run against a baseline run: tests newly failing, newly passing, slower or faster by 20% or more, added and removed, each cited | `baseline` and `results`: two `results.ndjson` files |

`run` is long. A client that sends a progress token gets
`notifications/progress` (tests finished of tests submitted), and canceling the
call stops the run and kills its simulators; a canceled call is not answered.
A SymbiYosys or EQY project imported with `simcrux import-sby` or
`simcrux import-eqy` runs as tests, one per task, so its results come through
`run`, `results` and `test`.

## Reading a document

Every answer is one JSON object with eight members, always present, in this
order:

| Member | Meaning |
|---|---|
| `schema_version` | `1` |
| `tool` | `{"name": "simcrux", "version": ...}` |
| `command` | `run`, `results`, `test`, `trend` or (SimCrux Pro) `compare` |
| `outcome` | `completed` or `failed_gate` when there is an answer; otherwise `usage_error`, `input_error`, `engine_error` or `licence_error` |
| `engines` | Empty: each test row names its `simulator` |
| `design` | `null` |
| `body` | The answer, or `null` when there is none |
| `diagnostics` | Errors that say why there is no answer or why the gate failed, and warnings that qualify an answer |

**The `outcome` is the authority.** The tool result's `isError` is true
exactly when there is no answer.

| Outcome | Exit code | Means |
|---|---|---|
| `completed` | 0 | Every test passed (a `vacuous` one too, and its row says `vacuous`) |
| `failed_gate` | 1 | A test is `fail`, `timeout` or `unknown`. **An `unknown` test is a failed test**: SimCrux could not tell whether it passed. For `compare`: a test that passed in the baseline does not pass in the run |
| `usage_error` | 64 | A bad input or a path outside the root; nothing ran |
| `input_error` | 65 | A config that does not load, a filter that selected no test, a config that only lists flow runs to show and has no test (`run.ingest_only`; read those runs with `simcrux flow ingest` and gate one with `simcrux flow gate`), a file that is not a `results.ndjson`, a test the run does not have |
| `engine_error` | 3 | **No test produced a result** (each is `unknown`, `cancelled`, `skipped` or never ran its simulator), the run was canceled, or a submitted test never reported |
| `licence_error` | 77 | A license file the server or the command was given cannot be read (`licence.unreadable`), or, from SimCrux Pro, `compare` below a Pro license (`licence.tier_required`); nothing was compared |

**An `engine_error` is never a pass,** and neither is a `failed_gate`. Say what
the document says: name the failing tests, and for an `engine_error` say that
the run did not produce results and why.

**Warnings qualify an answer.** `engine.missing`: some tests never ran their
simulator (it is not installed or not on `PATH`); their rows fail and say
nothing about the design. `results.incomplete`: the file has no summary line,
so its run did not finish and tests may be missing. `licence.withheld` on
`trend`: the flakiness class needs SimCrux Pro and was left out; the history
stands. From SimCrux Pro, `licence.source` notes beside it say why the license
found did not admit it (expired, another product's). `log.missing`: SimCrux removed the log (it keeps failing tests' work
folders, and every test's under `capture: always`, the oldest removed first).

**Read the config's load warnings on `run`.** `config.unknown_key`: the
`simcrux.yaml` (or a file it includes) has a key SimCrux does not read, so the
run went ahead without it. The `location` is the key's file and line, and the
message says where it is and the known key it is nearest to (`suite f, test
p: unknown key include_dir; did you mean include_dirs?`). A test whose key was
dropped ran without that setting, so its result may not mean what the file
says: fix the key and run again before citing it. `config.warning`: SimCrux
ignored a setting on purpose (a project file may not choose a simulator
binary, or a sweep ran once under the license found); the message says which
and why.

**Logs do not last.** A failing test's log lives in its work folder (over MCP
in the project's `.simcrux/scratch`, from the command line in SimCrux's own
scratch), and every SimCrux run of a project, from the command line or the
server, keeps only the newest 50 failing tests' folders across that project's
runs (the `--keep-failures` default; a project is its config file's path, so
another project or another checkout keeps its own, and never prunes this
one's). A later run of the same project can therefore remove the log an
earlier document cites: cite a log soon after the run, or copy it out of the
scratch folder. A passing test run with `waveform: {capture: always}` keeps
its folder and its log the same way, whether or not it wrote a waveform; kept
passing folders are removed before any failing one, so they never cost a
failure its place.

**Verilator waveforms.** A Verilator test's waveform is the dump its own
testbench opens with `$dumpfile` / `$dumpvars`; under the default policy no
workaround is needed in the testbench. With Verilator 5.050 or newer and no
lz4 library on the host, a test whose project set no `format:` is recorded as
VCD and its log says `Recording this waveform as VCD instead`; one whose
project set `format: fst` fails to compile with a message naming lz4. Report
that message as the failure; it is the host, not the design.

**Gate-level simulation** is a command, not a tool: `simcrux flow gls
<run-dir> --test <name> --json` reruns tests against a LibreLane run's
netlist. The cell models are the PDK's own unless the entry's `gls:` block
says `models: liberty` or the command passes `--models liberty`; then they
are generated from the run's Liberty, and each test's `models` and
`models_liberty` (the Liberty file's name) say so. A test with `reason`
`cells_unmodelled` did not run because the netlist uses cells the generated
models cannot simulate; `unmodelled_cells` names the first ten with a reason
token each (`no_function`, `statetable_edge`, `statetable_disagrees`, `bank`,
`function_unparseable`, `x_function`, `bus_pin`, `master_slave`,
`positional`, `cell_not_in_liberty`), and `unmodelled_more` counts the rest
when there are more than ten. `master_slave` is a flip-flop or latch with a
second clock or enable (`clocked_on_also`, `enable_also`, `data_in_also`);
`positional` is a cell the netlist connects by position, whose port order
the generated model cannot promise.
Report that as not run, never as a pass, and never substitute an empty module
for a cell to get a result. A `models_missing` test may carry `reason_detail`:
`sdf_needs_pdk_models` means generated models were asked for with a delay
file, which they cannot take; `liberty_not_recorded` that the run names no
Liberty for its default corner; `liberty_unreadable` that its Liberty does
not parse. None of the three is fixed by setting a PDK root; without a
`reason_detail`, a model or Liberty file was not found.
`simcrux flow models <liberty> --out <file> --json` writes the models alone
and lists the cells it could not model (exit 1 when there are some, 64 when
no Liberty file is at the path, 65 when the Liberty does not parse, 2 when
the output file cannot be written).

**Citing a passing proof.** Under `capture: always`, a passing SymbiYosys row
names its log in `stdout_path` and `location.file`, and that log holds the
proof's own summary line (`summary: successful proof by k-induction.`, or
`successful proof by PDR`, then `DONE (PASS, rc=0)`): cite that line. Beside
the log, the task's folder (named after `formal.task`, else the `.sby` file)
holds SymbiYosys's own `logfile.txt` and `status`. Without `capture: always`
a passing test keeps no folder, so the only citable record of the proof is
its row (`status: pass`, `formal.verdict` in `metrics`).

**One results file per config.** A run writes `results.ndjson` beside its
config unless the config's `output.results_path` names another file, so two
configs in one folder write the same file. The second run replaces the first
run's results and says so (a `results.replaced` warning, and on stderr); give
each config its own `results_path` to keep both.

**Tests.** `totals` and `run.total` count every test of the run; `tests` lists
up to `limit` of them, failures first (`fail`, `timeout`, `unknown`,
`cancelled`, then `vacuous`, `skipped`, `cover`, `pass`, each by id). When
`truncated` is true, read the rest with `results` on `results_path`, filtering
by `status`. `did_execute` is false for a test whose simulator never ran.

**History.** `trend` leaves out runs in which the test's simulator never ran,
and a warning counts them. Its `flakiness` is `null` here; SimCrux Pro gives
the class under a Pro license: `class` (`stable`, `intermittent`, `flaky`,
`highlyFlaky` or `consistentlyFailing`), the `score`, the pass-to-fail `flips`
and the `window` of runs it was read from. It is a rule over the history (one
flip with the newest run failing is `consistentlyFailing`, a regression, not
flakiness), never a judgment; a history with no pass and no fail has none,
and a `trend.no_class` note says so.

**Comparisons** (SimCrux Pro). `compare` counts every test by `kind`, and
lists each one that changed with its status and runtime in both runs and a
`location` in the run (in the baseline for a removed test). `has_regression`
is true, and the outcome `failed_gate`, when a test that passed in the
baseline (`pass`, `vacuous` or `cover`) does not pass in the run; an
`unknown` test there is a failure here too. A file with no test is
`input_error`, since there is nothing to compare.

The schemas of every body are in this repository under `spec/mcp/schemas/`,
with a golden document for every outcome each tool can produce under
`spec/mcp/goldens/`.

## Implementation flow runs

The server has no flow tool. From the command line,

```
simcrux flow ingest <run directory> --json
```

reads a LibreLane or nextpnr run and prints one `simcrux-flow/1` document per
run, with its `verdict` (`met`, `violated`, `stopped`, `not_run` or
`unrecognised`), `wns_ns` and `fmax_mhz` when the run has them, and
`worst_paths`: the run's worst timing paths, as the desktop app's Flow Runs
panel lists them, worst first. `--paths <n>` sets how many (10 by default, 0
for none). `simcrux flow export <run> --format json --out <file>` writes the
same document. Results are findings, not signoff.

Each path gives its `rank`, `clock`, `startpoint` and `endpoint` cells,
`delay_ns`, and `slack_ns` only when the tool reported one (OpenSTA does;
nextpnr's report does not, and SimCrux derives none). `fidelity` says how
precisely the path maps to the RTL: `register` (a source register, by name),
`statement` (a line that assigns one), `span` (a block of several lines) or
`unmapped`. `endpoint_mapping`, `startpoint_mapping` and each segment's
`mapping` give that fidelity, the `register` when one is named, and `spans`:
the `file` as synthesis recorded it, `start_line`, and `start_col`,
`end_line` and `end_col` when recorded. A span is where synthesis says the
logic came from, which is evidence, not proof of the exact line.

The paths are the ones the run's own report lists, whatever the report file
is called. A nextpnr run maps them through the run directory's synthesised
netlist: `synth.json`, else the one top-level `*.json` there that reads as a
Yosys netlist (none, or several, lists every path `unmapped`). The command
line knows no project, so it never reads a flow entry's `netlist:` setting
as the desktop app does: a run whose netlist only that setting names maps in
the app and lists `unmapped` here. Copy or link the netlist into the run
directory as `synth.json` to map it from the command line.

**Cite a timing path by its endpoint span as `file:line`,** from the first
span of `endpoint_mapping`, with the register it names and the fidelity.
Never call a path at `statement` or `span` fidelity a register, and never
call an `unmapped` one located.

## Citing

**Cite a test by its log as `file:line`,** from its `location`: `file` is its
log and `line` the log line its failure message came from, when the message
appears in the log. Every agent host, terminal and editor makes `file:line`
clickable. Give the test as `suite/test` and its status. A test's `waveform`
is a place, the file at time 0, which a person opens in WaveCrux with
`wavecrux://open?file=<file>&t=0`, the file percent-encoded. Over MCP the
waveform is inside the root, so open and cite it where `run` reports it; there
is no need to copy it. Report what the
document says: every status comes from the simulator and SimCrux's pass/fail
detectors, and SimCrux adds no verdict of its own.

## Project keys

**`signals_of_interest:`** (at `defaults:`, a suite or a test, the nearest
list winning whole) names the signals the app's Open in WaveCrux puts on the
canvas for a test, in order, the first one selected; without it the whole
`top:` scope goes. Each entry is a signal path or glob written from the
testbench down (`tb.dut.pc`, `tb.dut.reg_*`); the app adds Verilator's `TOP`
scope itself. It changes no run and no document: adding it to a project a
person asked you to help debug is fine, but say so, and never list a signal
the trace does not have. The loader refuses a value that is not a list, an
empty list, an empty entry and a name listed twice, as an `input_error`.

## Never

- Never edit a test, a testbench, a threshold or a `simcrux.yaml` to make a
  run pass. A failing test is a person's to waive.
- Never report a `failed_gate` or an `engine_error` as a pass, an `unknown`
  test as anything but failed, or a page of tests as all of them.
- Never treat a flakiness class as leave to ignore a failing test. A
  `flaky` test that failed still failed.
