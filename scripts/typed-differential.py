#!/usr/bin/env python3
"""Differential test: random models run with the typed tier and with only the general engine."""
import argparse
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TLA = ROOT / '.build/debug/tla'
COUNT_RE = re.compile(r'(\d+) states generated, (\d+) distinct states found')
DEPTH_RE = re.compile(r'depth of the complete state graph search is (\d+)')


def string_expr(rng):
    return rng.choice(['"a"', '"b"', '"c"'])


def condition(rng, quantifier=False):
    options = [
        'n < 3', 'n = 0', 'b', '~b', 'w = "a"', 'w /= "b"', 'r.a <= 1',
        'r.a = 0', 'f[0] = 0', 'f[1] = 1', '0 \\in s', '1 \\in s',
        's /= {}', '\\A x \\in s: x \\in 0..1',
    ]
    if quantifier:
        options.append('k = 0')
    return rng.choice(options)


def int_expr(rng, quantifier=False):
    choices = [
        '(n + 1) % 3',
        '(n + 2) % 3',
        'IF b THEN (n + 1) % 3 ELSE n',
        'CHOOSE z \\in 0..2 : z = (n + 1) % 3',
        'n',
    ]
    if quantifier:
        choices.append('(n + k) % 3')
    return rng.choice(choices)


def bool_expr(rng):
    return rng.choice([
        '~b', 'IF n = 0 THEN ~b ELSE b', 'n < 2', 'n = 0', 'b',
        'IF w = "a" THEN TRUE ELSE FALSE',
    ])


def string_assign(rng):
    return rng.choice([
        'IF w = "a" THEN "b" ELSE IF w = "b" THEN "c" ELSE "a"',
        string_expr(rng),
        'IF b THEN "a" ELSE w',
    ])


def record_assign(rng):
    return rng.choice([
        '[r EXCEPT !.a = (r.a + 1) % 3]',
        '[r EXCEPT !.c = IF w = "a" THEN "b" ELSE "a"]',
        'r',
    ])


def function_assign(rng, quantifier=False):
    if quantifier and rng.random() < 0.5:
        return '[f EXCEPT ![k] = (f[k] + 1) % 2]'
    return rng.choice([
        '[f EXCEPT ![0] = (f[0] + 1) % 2]',
        '[f EXCEPT ![1] = IF b THEN 1 ELSE 0]',
        'f',
    ])


def set_assign(rng):
    return rng.choice([
        'IF 0 \\in s THEN s \\ {0} ELSE s \\cup {0}',
        'IF 1 \\in s THEN s \\ {1} ELSE s \\cup {1}',
        'IF b THEN s \\cup {0} ELSE s \\ {0}',
        's',
    ])


def generate_model(rng, index):
    deadlock = rng.random() < 0.05
    false_invariant = rng.random() < 0.12
    quantifier_guard = rng.random() < 0.2
    branch_count = rng.randint(2, 4)
    branches = []
    for branch_index in range(branch_count):
        quantified = rng.random() < 0.18
        guards = []
        if deadlock:
            guards.append('n = 99')
        elif branch_index == 0:
            guards.append('b \\/ ~b')
        else:
            for _ in range(rng.randint(1, 2)):
                guards.append(condition(rng, quantified))
        lines = []
        if quantified:
            lines.append('  \\E k \\in 0..1:')
            prefix = '    '
        else:
            prefix = '  '
        for guard in guards:
            lines.append(prefix + '/\\ (' + guard + ')')
        body = [
            f"n' = ({int_expr(rng, quantified)})",
            f"b' = ({bool_expr(rng)})",
            f"w' = ({string_assign(rng)})",
            f"r' = ({record_assign(rng)})",
            f"f' = ({function_assign(rng, quantified)})",
            f"s' = ({set_assign(rng)})",
        ]
        for item in body:
            lines.append(prefix + '/\\ ' + item)
        branches.append('A' + str(branch_index + 1) + ' ==\n' + '\n'.join(lines))
    init_n = rng.choice(['n = 0', 'n = 1'])
    init_w = rng.choice(['w = "a"', 'w = "b"'])
    init_s = rng.choice(['s = {0}', 's = {1}'])
    init = (
        'Init ==\n'
        f'  /\\ {init_n}\n'
        '  /\\ b = TRUE\n'
        f'  /\\ {init_w}\n'
        '  /\\ r = [a |-> 0, c |-> "a"]\n'
        '  /\\ f = [i \\in 0..1 |-> 0]\n'
        f'  /\\ {init_s}'
    )
    set_constraint = '\\A x \\in s: x \\in 0..1'
    if false_invariant:
        invariant = rng.choice([
            f'Inv == /\\ ({set_constraint}) /\\ ~(n = 2 /\\ b = TRUE)',
            f'Inv == /\\ ({set_constraint}) /\\ s /= {{0, 1}}',
            f'Inv == /\\ ({set_constraint}) /\\ ~(w = "c" /\\ r.a = 2)',
        ])
    else:
        invariant = rng.choice([
            f'Inv == ({set_constraint})',
            f'Inv == /\\ ({set_constraint}) /\\ n <= 2',
            'Inv == /\\ (\\A x \\in s: x \\in 0..1) /\\ ((n <= 2) \\/ b)',
        ])
    next_expr = 'Next == \\/ ' + ' \\/ '.join('A' + str(i + 1) for i in range(branch_count))
    source = (
        '---- MODULE M ----\n'
        'EXTENDS Integers\n'
        'VARIABLES n, b, w, r, f, s\n'
        + init + '\n\n'
        + '\n\n'.join(branches) + '\n\n'
        + next_expr + '\n\n'
        + invariant + '\n'
        '====\n'
    )
    config = 'INIT Init\nNEXT Next\nINVARIANT Inv\n'
    return source, config


def normalize(text):
    lines = []
    for line in text.splitlines():
        line = re.sub(r'\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}', '<time>', line)
        line = re.sub(r'Finished in \d+s at .*', 'Finished in <duration>', line)
        line = re.sub(r'seed -?\d+', 'seed <seed>', line)
        line = re.sub(r'\[pid: \d+\]', '[pid]', line)
        line = re.sub(r'TLC2 Version .*', 'TLC2 Version', line)
        lines.append(line)
    return '\n'.join(lines)


def run_model(work, source, config, typed):
    model = work / 'M.tla'
    cfg = work / 'M.cfg'
    model.write_text(source)
    cfg.write_text(config)
    metadir = work / ('meta-typed' if typed else 'meta-general')
    if metadir.exists():
        shutil.rmtree(metadir)
    env = os.environ.copy()
    env.pop('TLA_VERIFY_FAST', None)
    env.pop('TLA_VERIFY_FASTPATH', None)
    env['TLA_TYPED_DIAGNOSTICS'] = '1'
    if not typed:
        env['TLA_DISABLE_TYPED'] = '1'
    else:
        env.pop('TLA_DISABLE_TYPED', None)
    proc = subprocess.run(
        [str(TLA), '-noGenerateSpecTE', '-config', str(cfg), '-metadir', str(metadir), str(model)],
        cwd=work, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        timeout=20,
    )
    accepted = 'TLA_TYPED_ACCEPTED' in proc.stderr
    stdout = normalize(proc.stdout)
    counts = COUNT_RE.search(proc.stdout)
    depth = DEPTH_RE.search(proc.stdout)
    trace_lines = []
    lines = stdout.splitlines()
    for i, line in enumerate(lines):
        if 'The behavior up to this point is:' in line:
            trace_lines = lines[i:]
            break
    return {
        'exit': proc.returncode,
        'stdout': stdout,
        'stderr': proc.stderr,
        'generated': counts.group(1) if counts else None,
        'distinct': counts.group(2) if counts else None,
        'depth': depth.group(1) if depth else None,
        'trace': '\n'.join(trace_lines),
        'accepted': accepted,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--count', type=int, default=2000)
    parser.add_argument('--seed', type=int, default=20261227)
    parser.add_argument('--start', type=int, default=0)
    args = parser.parse_args()
    rng = random.Random(args.seed)
    work = Path(tempfile.mkdtemp(prefix='tla-typed-diff-'))
    failures = []
    accepted = 0
    typed_failures = 0
    try:
        for index in range(args.count):
            source, config = generate_model(rng, index)
            if index < args.start:
                continue
            try:
                typed = run_model(work, source, config, True)
                general = run_model(work, source, config, False)
            except subprocess.TimeoutExpired:
                failures.append((index, 'timeout', source, config))
                continue
            if typed['accepted']:
                accepted += 1
            keys = ('exit', 'generated', 'distinct', 'depth', 'trace', 'stdout')
            if any(typed[key] != general[key] for key in keys):
                if typed['accepted']:
                    typed_failures += 1
                failures.append((index, {
                    'typed_accepted': typed['accepted'],
                    'typed': {key: typed[key] for key in keys},
                    'general': {key: general[key] for key in keys},
                    'source': source,
                }, source, config))
            if (index + 1) % 200 == 0:
                print(f'{index + 1}/{args.count}: {accepted} typed, {len(failures)} differences')
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print(f'checked {args.count} models; typed accepted {accepted}; differences {len(failures)}')
    for failure in failures[:5]:
        print('DIFFERENCE', failure[0], failure[1] if isinstance(failure[1], str) else failure[1]['typed_accepted'])
        if not isinstance(failure[1], str):
            print(failure[1]['source'])
            print('typed', failure[1]['typed'])
            print('general', failure[1]['general'])
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
