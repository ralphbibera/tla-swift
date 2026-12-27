#!/usr/bin/env python3
"""Differential check for async Swift programs.

Generates random actor programs with awaits, enumerates every schedule in a small
reference interpreter, and compares the final user-visible states with the states
reachable in the TLA-swift model. A schedule missed by the checker shows up as a
missing final state; a schedule the checker invented shows up as an extra one.
"""
import random
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TLA = ROOT / '.build/debug/tla'
MAX_CALLS = 2


class Program:
    def __init__(self, pid, functions, initial):
        self.pid = pid
        self.functions = functions  # name -> {'public': bool, 'segments': [(ops, end)]}
        self.initial = initial  # dict field -> int
        self.order = list(functions)

    def swift(self):
        lines = ['actor Box {']
        for name, value in self.initial.items():
            lines.append(f'  var {name}: Int = {value}')
        for name, function in self.functions.items():
            prefix = '' if function['public'] else 'private '
            result = ' -> Int' if function.get('returns') else ''
            lines.append(f'  {prefix}func {name}() async{result} {{')
            for ops, end in function['segments']:
                for op in ops:
                    if isinstance(op, tuple):
                        if op[0] == 'asyncLet':
                            lines.append(f'    async let {op[1]} = {op[2]}()')
                        elif op[0] == 'task':
                            lines.append(f'    Task {{ await {op[1]}() }}')
                        else:
                            raise AssertionError(op)
                    else:
                        lines.append(f'    {op}')
                kind = end[0]
                if kind == 'await':
                    _, callee, target = end
                    lines.append(f'    let {target} = await {callee}()' if target else f'    await {callee}()')
                elif kind == 'awaitLet':
                    _, name, target = end
                    lines.append(f'    let {target} = await {name}' if target else f'    await {name}')
                elif kind == 'scopeEnd':
                    pass
                elif kind == 'return' and end[1] is not None:
                    lines.append(f'    return {end[1]}')
            lines.append('  }')
        lines.append('}')
        lines.append('let box = Box()')
        return '\n'.join(lines) + '\n'


FIELD_OPS = [
    'x = 1 - x', 'y = 1 - y', 'x = y', 'y = x', 'x = 0', 'x = 1', 'y = 0', 'y = 1',
]
LOCAL_OPS = ['let t = x', 'let t = y']
LOCAL_USE = ['x = t', 'y = t', 'x = 1 - t', 'y = 1 - t']


def random_ops(rng, count, allow_local=False):
    ops = []
    local = False
    for _ in range(count):
        if allow_local and not local and rng.random() < 0.35:
            op = rng.choice(LOCAL_OPS)
            local = True
        elif allow_local and local and rng.random() < 0.35:
            op = rng.choice(LOCAL_USE)
        else:
            op = rng.choice(FIELD_OPS)
        ops.append(op)
    return ops


def build_async_let_program(pid, seed):
    rng = random.Random(seed)
    initial = {'x': rng.randint(0, 1), 'y': rng.randint(0, 1)}
    functions = {}
    child_ops = random_ops(rng, rng.randint(1, 2))
    child_field = rng.choice(['x', 'y'])
    functions['child'] = {
        'public': False, 'returns': True,
        'segments': [(child_ops, ('return', child_field))],
    }
    pre_ops = random_ops(rng, rng.randint(0, 2), allow_local=True)
    post_ops = random_ops(rng, rng.randint(0, 2), allow_local=True)
    awaited = rng.random() < 0.65
    if awaited:
        use = rng.choice(['x = v', 'y = v', 'x = 1 - v', 'y = 1 - v'])
        functions['take'] = {
            'public': True, 'returns': False,
            'segments': [
                ([('asyncLet', 'a', 'child', 0)] + pre_ops, ('awaitLet', 'a', 'v')),
                (post_ops + [use], ('return', None)),
            ],
        }
    else:
        functions['take'] = {
            'public': True, 'returns': False,
            'segments': [
                ([('asyncLet', 'a', 'child', 0)] + pre_ops + post_ops,
                 ('scopeEnd', 'a', None)),
            ],
        }
    return Program(pid, functions, initial)


def build_task_program(pid, seed):
    rng = random.Random(seed)
    initial = {'x': rng.randint(0, 1), 'y': rng.randint(0, 1)}
    functions = {}
    functions['pause'] = {
        'public': False, 'returns': False,
        'segments': [([], ('return', None))],
    }
    child_ops = random_ops(rng, rng.randint(1, 2), allow_local=True)
    functions['child'] = {
        'public': False, 'returns': False,
        'segments': [(child_ops, ('return', None))],
    }
    pre_ops = random_ops(rng, rng.randint(0, 2), allow_local=True)
    post_ops = random_ops(rng, rng.randint(0, 2), allow_local=True)
    functions['take'] = {
        'public': True, 'returns': False,
        'segments': [
            ([('task', 'child', 0)] + pre_ops, ('await', 'pause', None)),
            (post_ops, ('return', None)),
        ],
    }
    return Program(pid, functions, initial)


def build_program(pid, seed):
    rng = random.Random(seed)
    initial = {'x': rng.randint(0, 1), 'y': rng.randint(0, 1)}
    functions = {}

    pause_ops = random_ops(rng, rng.randint(0, 1))
    functions['pause'] = {
        'public': False, 'returns': False,
        'segments': [(pause_ops, ('return', None))],
    }

    use_return = rng.random() < 0.35
    if use_return:
        field = rng.choice(['x', 'y'])
        functions['read'] = {
            'public': False, 'returns': True,
            'segments': [([], ('return', field))],
        }

    step_ops = random_ops(rng, rng.randint(0, 2), allow_local=True)
    step_after = random_ops(rng, rng.randint(0, 2), allow_local=True)
    functions['step'] = {
        'public': False, 'returns': False,
        'segments': [
            (step_ops, ('await', 'pause', None)),
            (step_after, ('return', None)),
        ],
    }

    before = random_ops(rng, rng.randint(0, 2), allow_local=True)
    after = random_ops(rng, rng.randint(0, 2), allow_local=True)
    if use_return and rng.random() < 0.5:
        functions['take'] = {
            'public': True, 'returns': False,
            'segments': [
                (before, ('await', 'read', 'v')),
                (after + (['x = v'] if rng.random() < 0.5 else ['y = v']), ('return', None)),
            ],
        }
    elif rng.random() < 0.5:
        functions['take'] = {
            'public': True, 'returns': False,
            'segments': [
                (before, ('await', 'step', None)),
                (after, ('return', None)),
            ],
        }
    else:
        tail = random_ops(rng, rng.randint(0, 2), allow_local=True)
        functions['take'] = {
            'public': True, 'returns': False,
            'segments': [
                (before, ('await', 'pause', None)),
                (after, ('return', None)),
            ],
        }
        functions['put'] = {
            'public': True, 'returns': False,
            'segments': [
                (tail, ('return', None)),
            ],
        }
    return Program(pid, functions, initial)


def empty_frames(program):
    frames = {}
    for name in program.functions:
        for slot in range(MAX_CALLS):
            frames[(name, slot)] = {
                'state': 0, 'parent': 0, 'callee_slot': 0, 'next': 0,
                'waiting': False, 'threw': False, 'locals': {}, 'ret': 0,
                'futures': {}, 'await_future': None, 'await_target': None,
            }
    return frames


def local_expr(expr, fields, locals):
    if expr.lstrip('-').isdigit():
        return int(expr)
    if expr in ('x', 'y'):
        return fields[expr]
    return locals.get(expr, 0)


class Blocked(Exception):
    pass


def apply_ops(ops, fields, locals, spawn=None):
    for op in ops:
        if isinstance(op, tuple):
            if spawn is None:
                raise AssertionError(op)
            spawn(op)
            continue
        if op.startswith('let '):
            rest = op[4:]
            name, expr = [part.strip() for part in rest.split('=')]
            locals[name] = local_expr(expr, fields, locals)
        else:
            name, expr = [part.strip() for part in op.split('=', 1)]
            rhs = expr.strip()
            if rhs.startswith('1 - '):
                value = 1 - local_expr(rhs[4:], fields, locals)
            else:
                value = local_expr(rhs, fields, locals)
            fields[name] = value


def clone_frames(frames):
    return {
        key: {
            **frame, 'locals': dict(frame['locals']), 'futures': dict(frame['futures'])
        }
        for key, frame in frames.items()
    }


def key_of(program, fields, frames):
    return (
        tuple(fields[name] for name in sorted(program.initial)),
        tuple(
            (name, slot, frame['state'], frame['parent'], frame['callee_slot'],
             frame['next'], frame['waiting'], frame['ret'],
             tuple(sorted(frame['locals'].items())),
             tuple(sorted(frame['futures'].items())),
             frame['await_future'], frame['await_target'])
            for (name, slot), frame in sorted(frames.items())
        ),
    )


def spawn_operation(program, fields, frames, parent_name, parent_slot, frame, op):
    kind = op[0]
    if kind == 'asyncLet':
        _, future, callee, child_slot = op
        child = frames[(callee, child_slot)]
        if child['state'] != 0:
            raise Blocked()
        child['state'] = 1
        child['parent'] = token(program, parent_name, parent_slot)
        child['callee_slot'] = 0
        child['next'] = 0
        child['waiting'] = False
        child['threw'] = False
        frame['futures'][future] = (callee, child_slot)
    elif kind == 'task':
        _, callee, child_slot = op
        child = frames[(callee, child_slot)]
        if child['state'] != 0:
            raise Blocked()
        child['state'] = 1
        child['parent'] = 0
        child['callee_slot'] = 0
        child['next'] = 0
        child['waiting'] = False
        child['threw'] = False
    else:
        raise AssertionError(op)


def run_segment(program, fields, frames, name, slot, segment_index):
    function = program.functions[name]
    if segment_index >= len(function['segments']):
        return False
    ops, end = function['segments'][segment_index]
    frame = frames[(name, slot)]
    try:
        apply_ops(
            ops, fields, frame['locals'],
            spawn=lambda op: spawn_operation(
                program, fields, frames, name, slot, frame, op))
    except Blocked:
        return False
    kind = end[0]
    if kind == 'await':
        _, callee, target = end
        callee_frame = frames[(callee, slot)]
        if callee_frame['state'] != 0:
            return False
        callee_frame['state'] = 1
        callee_frame['parent'] = token(program, name, slot)
        callee_frame['callee_slot'] = 0
        callee_frame['next'] = 0
        callee_frame['waiting'] = False
        callee_frame['threw'] = False
        frame['callee_slot'] = slot
        frame['next'] = segment_index + 1
        frame['waiting'] = True
        if target:
            frame['locals']['_await_target'] = target
        return True
    if kind in ('awaitLet', 'scopeEnd'):
        _, future, target = end
        if future not in frame['futures']:
            return False
        frame['next'] = segment_index + 1
        frame['waiting'] = True
        frame['await_future'] = future
        frame['await_target'] = target
        return True
    if kind == 'return':
        expr = end[1]
        if expr is not None:
            frame['ret'] = local_expr(expr, fields, frame['locals'])
        frame['waiting'] = False
        frame['state'] = 0 if frame['parent'] == 0 else 2
        return True
    raise AssertionError(kind)


def finish_return_target(frame, callee_frame):
    target = frame['locals'].pop('_await_target', None)
    if target:
        frame['locals'][target] = callee_frame['ret']


def successors(program, fields, frames):
    result = []
    for name, function in program.functions.items():
        if function['public']:
            for slot in range(MAX_CALLS):
                frame = frames[(name, slot)]
                if frame['state'] != 0:
                    continue
                next_fields = dict(fields)
                next_frames = clone_frames(frames)
                nf = next_frames[(name, slot)]
                nf['state'] = 1
                nf['parent'] = 0
                nf['callee_slot'] = 0
                nf['next'] = 0
                nf['waiting'] = False
                nf['threw'] = False
                if run_segment(program, next_fields, next_frames, name, slot, 0):
                    result.append((next_fields, next_frames))
        for slot in range(MAX_CALLS):
            frame = frames[(name, slot)]
            if frame['state'] != 1 or frame['waiting']:
                continue
            next_fields = dict(fields)
            next_frames = clone_frames(frames)
            if run_segment(program, next_fields, next_frames, name, slot, frame['next']):
                result.append((next_fields, next_frames))
    for name in program.functions:
        for slot in range(MAX_CALLS):
            frame = frames[(name, slot)]
            if frame['state'] != 1 or not frame['waiting']:
                continue
            if frame['await_future']:
                callee, callee_slot = frame['futures'].get(frame['await_future'], (None, None))
                if callee is None:
                    continue
                callee_frame = frames[(callee, callee_slot)]
                if callee_frame['state'] != 2:
                    continue
                next_fields = dict(fields)
                next_frames = clone_frames(frames)
                nf = next_frames[(name, slot)]
                cf = next_frames[(callee, callee_slot)]
                nf['locals'][frame['await_future']] = cf['ret']
                if frame['await_target']:
                    nf['locals'][frame['await_target']] = cf['ret']
                cf['state'] = 0
                cf['parent'] = 0
                nf['waiting'] = False
                nf['await_future'] = None
                nf['await_target'] = None
                if nf['next'] < len(program.functions[name]['segments']):
                    if not run_segment(
                        program, next_fields, next_frames, name, slot, nf['next']):
                        continue
                else:
                    nf['state'] = 0 if nf['parent'] == 0 else 2
                result.append((next_fields, next_frames))
                continue
            for callee, _ in program.functions.items():
                callee_frame = frames[(callee, slot)]
                if callee_frame['state'] != 2:
                    continue
                if callee_frame['parent'] != token(program, name, slot):
                    continue
                next_fields = dict(fields)
                next_frames = clone_frames(frames)
                nf = next_frames[(name, slot)]
                cf = next_frames[(callee, slot)]
                finish_return_target(nf, cf)
                cf['state'] = 0
                cf['parent'] = 0
                nf['waiting'] = False
                if nf['next'] < len(program.functions[name]['segments']):
                    if not run_segment(
                        program, next_fields, next_frames, name, slot, nf['next']):
                        continue
                else:
                    nf['state'] = 0 if nf['parent'] == 0 else 2
                result.append((next_fields, next_frames))
    return result


def token(program, name, slot):
    return program.order.index(name) * MAX_CALLS + slot + 1


def reference_final_states(program):
    fields = dict(program.initial)
    frames = empty_frames(program)
    initial_key = key_of(program, fields, frames)
    queue = [(fields, frames)]
    seen = {initial_key}
    finals = set()
    while queue:
        fields, frames = queue.pop()
        if all(frame['state'] == 0 for frame in frames.values()):
            finals.add(tuple(fields[name] for name in sorted(program.initial)))
        for next_fields, next_frames in successors(program, fields, frames):
            key = key_of(program, next_fields, next_frames)
            if key in seen:
                continue
            seen.add(key)
            queue.append((next_fields, next_frames))
    return finals, len(seen)


def parse_dump(text, initial):
    blocks = re.split(r'^State \d+:\n', text, flags=re.M)[1:]
    finals = set()
    for block in blocks:
        pieces = re.split(r'\n?/\\ ', block)
        variables = {}
        for piece in pieces:
            piece = piece.strip()
            if not piece:
                continue
            if '=' not in piece:
                continue
            name, value = piece.split('=', 1)
            variables[name.strip()] = value.strip()
        idle = True
        for name, value in variables.items():
            if name.startswith('asyncFrame_'):
                match = re.search(r'state\s*\|\->\s*(\d+)', value)
                if not match or int(match.group(1)) != 0:
                    idle = False
                    break
        if not idle:
            continue
        record = variables.get('box')
        if not record:
            continue
        fields = re.search(r'\[(.*)\]', record, re.S)
        if not fields:
            continue
        values = {}
        for name, value in re.findall(r'(\w+)\s*\|\->\s*(-?\d+)', fields.group(1)):
            values[name] = int(value)
        if all(name in values for name in initial):
            finals.add(tuple(values[name] for name in sorted(initial)))
    return finals


def check_program(program):
    swift = program.swift()
    expected, explored = reference_final_states(program)
    with tempfile.TemporaryDirectory(prefix='tla-async-diff-') as directory:
        source = Path(directory) / 'program.swift'
        source.write_text(swift)
        dump = Path(directory) / 'states'
        run = subprocess.run(
            [str(TLA), '-dump', str(dump), str(source)],
            capture_output=True, text=True, timeout=120)
        if run.returncode not in (0, 12):
            return False, program, {
                'error': f'checker exit {run.returncode}',
                'output': (run.stdout + run.stderr)[-800:],
                'expected': expected,
            }
        dump_path = Path(str(dump) + '.dump')
        if not dump_path.exists():
            return False, program, {'error': 'no state dump', 'expected': expected}
        actual = parse_dump(dump_path.read_text(), program.initial)
    if actual != expected:
        return False, program, {
            'missing': sorted(expected - actual),
            'invented': sorted(actual - expected),
            'expected': sorted(expected),
            'actual': sorted(actual),
            'explored': explored,
        }
    return True, program, {'states': sorted(expected), 'explored': explored}


def main():
    arguments = sys.argv[1:]
    mode = 'await'
    if arguments and arguments[0].startswith('--mode='):
        mode = arguments[0].split('=', 1)[1]
        arguments = arguments[1:]
    total = int(arguments[0]) if len(arguments) > 0 else 200
    start = int(arguments[1]) if len(arguments) > 1 else 500000
    builder = {
        'await': build_program,
        'async-let': build_async_let_program,
        'task': build_task_program,
    }[mode]
    failures = 0
    total_final_states = 0
    for offset in range(total):
        pid = start + offset
        seed = pid * 104729 + 31
        program = builder(pid, seed)
        ok, _, detail = check_program(program)
        if not ok:
            failures += 1
            print('FAIL', pid, detail)
            if failures >= 5:
                break
        else:
            total_final_states += len(detail['states'])
    print(f'SUMMARY mode={mode} programs={total - failures if failures < 5 else offset + 1} failures={failures} final_states={total_final_states}')
    if failures:
        sys.exit(1)


if __name__ == '__main__':
    main()
