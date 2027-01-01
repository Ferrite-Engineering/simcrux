#!/usr/bin/env python3
# Copyright 2026 Ferrite Engineering LLC
# SPDX-License-Identifier: Apache-2.0
"""Measure kepler-formal RTL-to-netlist equivalence on real LibreLane runs, on
the cases of verification/fixtures/formal/eqy_flow/RECIPE-GATE.md, and write
what the engine reported to one JSON file.

Usage:
  kepler_gate.py --python <python with kepler_formal> --out <dir>
      [--run picorv32=<run dir>] [--run picorv32_cg=<run dir>]
      [--rtl picorv32=<file>] [--option name=json]... [--case <name>]...

--python is an interpreter that imports kepler_formal (a venv made with
`pip install kepler-formal`); this script needs nothing but the standard
library. Each check runs in its own process under that interpreter with a
wall-clock budget of 600 s (the per-partition budget of the EQY gate, here for
a whole check), and is killed when it runs over.

The recipe takes only the run's own records, as the EQY recipe does:
reference = the design's RTL loaded as SystemVerilog with the run's top;
implementation = final/nl/<top>.nl.v with the Liberty file at DEFAULT_CORNER
from resolved.json, after the run's FILL_CELLS, DECAP_CELLS, WELLTAP_CELL and
ENDCAP_CELL instances are removed from a copy (they have no Liberty entry).
Sequential equivalence (SEC), the engine's defaults otherwise; --option
overrides one VerificationOptions field (value as JSON), for a variant. The
one-gate mutant is the first and2 cell turned into the or2 of the same drive
(netlist_mutant.py).

Captures only. It never writes an expectation; the hand-written outcome is in
RECIPE-GATE.md.
"""

import argparse
import dataclasses
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
LL = os.path.join(REPO, 'verification', 'fixtures', 'flow', 'librelane')
DESIGNS = os.path.join(LL, 'designs')
BUDGET_S = 600

CASES = {
    'path_adder': ('path_adder', os.path.join(LL, '3.0.16', 'sky130A_met', 'run')),
    'path_adder_gf180mcuD': ('path_adder', os.path.join(LL, '3.0.16', 'gf180mcuD_met', 'run')),
    'path_adder_ihp-sg13g2': ('path_adder', os.path.join(LL, '3.0.16', 'ihp-sg13g2_met', 'run')),
    'picorv32': ('picorv32', None),
    'picorv32_cg': ('picorv32', None),
}

# An and2 into the or2 of the same drive; the pins match in each library.
MUTANT_CELLS = {
    'sky130A': ('sky130_fd_sc_hd__and2_2', 'sky130_fd_sc_hd__or2_2'),
    'gf180mcuD': ('gf180mcu_fd_sc_mcu7t5v0__and2_1', 'gf180mcu_fd_sc_mcu7t5v0__or2_1'),
    'ihp-sg13g2': ('sg13g2_and2_1', 'sg13g2_or2_1'),
}


def one_check(spec_path):
    """Run inside the kepler_formal interpreter: one SEC check, to result.json."""
    spec = json.load(open(spec_path))
    out = spec['out']
    import kepler_formal
    from kepler_formal import VerificationOptions, load_design, verify_designs

    rec = {'kepler_formal': getattr(kepler_formal, '__version__', None)}
    t0 = time.time()

    def done(**extra):
        rec.update(extra)
        rec['wall_s'] = round(time.time() - t0, 2)
        with open(os.path.join(out, 'result.json'), 'w') as f:
            json.dump(rec, f, indent=2, default=str)
        return 0

    try:
        ref = load_design(spec['rtl'], format='systemverilog', top=spec['top'])
        rec['load_rtl_s'] = round(time.time() - t0, 2)
        t1 = time.time()
        impl = load_design(spec['netlist'], format='verilog', top=spec['top'],
                           liberty=spec['liberty'])
        rec['load_netlist_s'] = round(time.time() - t1, 2)
    except Exception as e:  # a load the engine refuses is a result, recorded
        return done(load_error=f'{type(e).__name__}: {e}')
    opts = dict(mode='sec', log_file=os.path.join(out, 'kepler.log'),
                output_dir=os.path.join(out, 'run'),
                design1_sources=spec['rtl'], design2_sources=[spec['netlist']])
    opts.update(spec.get('options', {}))
    t2 = time.time()
    try:
        r = verify_designs(ref, impl, options=VerificationOptions(**opts))
    except Exception as e:
        return done(verify_error=f'{type(e).__name__}: {e}',
                    verify_s=round(time.time() - t2, 2))
    rec['verify_s'] = round(time.time() - t2, 2)
    d = dataclasses.asdict(r)
    d['status'] = r.status.value
    wave, tb = d.pop('waveform'), d.pop('testbench')
    if wave:
        with open(os.path.join(out, 'cex.vcd'), 'w') as f:
            f.write(wave)
        d['waveform_file'] = 'cex.vcd'
    if tb:
        with open(os.path.join(out, 'replay_tb.sv'), 'w') as f:
            f.write(tb)
        d['testbench_file'] = 'replay_tb.sv'
    return done(result=d)


def resolve(run_dir):
    """Liberty at DEFAULT_CORNER and the physical-only cells, from resolved.json."""
    sys.path.insert(0, HERE)
    import regen_gate_level  # the EQY gate's resolver: same records, same rebasing
    return regen_gate_level.resolve_models(run_dir, None)


def strip_physical(text, physical):
    removed = {}
    for cell in physical:
        rx = re.compile(r'^[ \t]*' + re.escape(cell) + r'\s+\S+\s*\(.*?\);[ \t]*\n', re.M | re.S)
        text, n = rx.subn('', text)
        removed[cell] = n
    return text, removed


def check(python, work, label, rtl, top, liberty, netlist, options):
    out = os.path.join(work, label)
    os.makedirs(out, exist_ok=True)
    spec = os.path.join(out, 'spec.json')
    with open(spec, 'w') as f:
        json.dump({'rtl': [rtl], 'top': top, 'liberty': [liberty], 'netlist': netlist,
                   'out': out, 'options': options}, f, indent=2)
    t0 = time.time()
    proc = subprocess.Popen([python, '-I', os.path.abspath(__file__), '--one', spec],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                            start_new_session=True)
    try:
        so, se = proc.communicate(timeout=BUDGET_S)
        timed_out = False
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, 9)
        so, se = proc.communicate()
        timed_out = True
    rec = {'wall_s': round(time.time() - t0, 1), 'process_exit': proc.returncode,
           'timed_out': timed_out}
    with open(os.path.join(out, 'stderr.txt'), 'w') as f:
        f.write((so or '') + (se or ''))
    rj = os.path.join(out, 'result.json')
    if timed_out or not os.path.exists(rj):
        return rec
    r = json.load(open(rj))
    rec.update({k: v for k, v in r.items() if k != 'result'})
    res = r.get('result') or {}
    for k in ('status', 'exit_code', 'reason', 'bound', 'covered_outputs', 'total_outputs',
              'proven_outputs', 'waveform_file', 'testbench_file'):
        if res.get(k) not in (None, ''):
            rec[k] = res[k]
    if res.get('skipped_observed_outputs'):
        rec['skipped_outputs'] = len(res['skipped_observed_outputs'])
        rec['first_skip'] = res['skipped_observed_outputs'][0][:400]
    if res.get('mismatches'):
        rec['mismatches'] = res['mismatches'][:8]
    return rec


def main():
    if len(sys.argv) == 3 and sys.argv[1] == '--one':
        return one_check(sys.argv[2])
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--python', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--run', action='append', default=[])
    ap.add_argument('--rtl', action='append', default=[])
    ap.add_argument('--option', action='append', default=[])
    ap.add_argument('--case', action='append', default=[])
    a = ap.parse_args()
    runs = {c: r for c, (_, r) in CASES.items() if r}
    for item in a.run:
        name, _, path = item.partition('=')
        runs[name] = os.path.abspath(path)
    rtl_of = {t: os.path.join(DESIGNS, t, f'{t}.v') for t in ('path_adder', 'picorv32')}
    for item in a.rtl:
        name, _, path = item.partition('=')
        rtl_of[name] = os.path.abspath(path)
    options = {}
    for item in a.option:
        name, _, value = item.partition('=')
        options[name] = json.loads(value)
    wanted = a.case or [c for c in CASES if c in runs]
    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)
    results = {'options': options, 'budget_s': BUDGET_S, 'cases': {}}
    for case in wanted:
        if case not in runs:
            sys.stderr.write(f'no run for {case}\n')
            return 64
        top = CASES[case][0]
        models = resolve(runs[case])
        work = os.path.join(out, case)
        os.makedirs(work, exist_ok=True)
        text, removed = strip_physical(
            open(os.path.join(runs[case], 'final', 'nl', f'{top}.nl.v')).read(),
            models['physical'])
        netlist = os.path.join(work, f'{top}.nl.v')
        with open(netlist, 'w') as f:
            f.write(text)
        entry = {'pdk': models['fields']['PDK'],
                 'liberty': os.path.basename(models['liberty']),
                 'physical_removed': removed, 'missing': models['missing']}
        entry['correct'] = check(a.python, work, 'correct', rtl_of[top], top,
                                 models['liberty'], netlist, options)
        cells = MUTANT_CELLS.get(models['fields']['PDK'])
        m = cells and re.search(r'^\s*' + re.escape(cells[0]) + r'\s+(\S+)\s*\(', text, re.M)
        if case != 'picorv32_cg' and m:
            mutant = os.path.join(work, f'{top}.mutant.nl.v')
            p = subprocess.run([sys.executable, '-I', os.path.join(HERE, 'netlist_mutant.py'),
                                netlist, mutant, m.group(1), cells[0], cells[1]],
                               capture_output=True, text=True)
            entry['mutation'] = (p.stdout + p.stderr).strip()
            if p.returncode == 0:
                entry['mutant'] = check(a.python, work, 'mutant', rtl_of[top], top,
                                        models['liberty'], mutant, options)
        results['cases'][case] = entry
        print(case, entry['correct'].get('status'),
              (entry.get('mutant') or {}).get('status'), flush=True)
    text = json.dumps(results, indent=2, sort_keys=True)
    text = text.replace(out, '<out>').replace(REPO, '<repo>').replace(
        os.path.expanduser('~'), '<home>')
    with open(os.path.join(out, 'kepler_gate.json'), 'w') as f:
        f.write(text + '\n')
    print(os.path.join(out, 'kepler_gate.json'))
    return 0


if __name__ == '__main__':
    sys.exit(main())
