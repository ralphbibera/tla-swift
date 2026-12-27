#!/usr/bin/env python3
"""Differential smoke test: 50 fixed-seed Swift state programs against the CLI and swiftc."""
import hashlib, itertools, json, os, random, re, shutil, subprocess, sys, tempfile, time
from pathlib import Path
from collections import Counter

ROOT = Path(__file__).resolve().parent.parent
TLA = ROOT / '.build/debug/tla'
WORK = Path(tempfile.mkdtemp(prefix='tla-swift-differential-'))

class Program:
    def __init__(self, pid):
        self.pid = pid
        self.enums = []      # (name, [cases])
        self.enum_conformances = {}
        self.structs = []    # (name, [(field, type)])
        self.vars = []       # (name, type, init)
        self.funcs = []      # dict(name, params [(name,type)], ret, body, private, throws)
        self.invariants = [] # dict(name, expr)
        self.extra_top = []  # lines emitted before the program declarations
        self.features = []
        self.family = ''

    def tla_source(self):
        lines = list(self.extra_top)
        for name, cases in self.enums:
            conf = self.enum_conformances.get(name)
            lines.append(f"enum {name}{': ' + conf if conf else ''} {{")
            lines.append('  case ' + ', '.join(cases))
            lines.append('}')
        for name, fields in self.structs:
            lines.append(f'struct {name} {{')
            for fname, ftype in fields:
                lines.append(f'  var {fname}: {ftype}')
            lines.append('}')
        for name, typ, init in self.vars:
            lines.append(f'var {name}: {typ} = {init}')
        for fn in self.funcs:
            prefix = 'private ' if fn['private'] else ''
            if fn['private']:
                prefix = 'private '
            else:
                prefix = ''
            params = ', '.join(
                f'_ {pname}: {ptype}' + (f" = {fn.get('defaults', {}).get(pname)}" if pname in fn.get('defaults', {}) else '')
                for pname, ptype in fn['params'])
            throws = ' throws' if fn['throws'] else ''
            ret = f" -> {fn['ret']}" if fn['ret'] else ''
            lines.append(f"{prefix}func {fn['name']}({params}){throws}{ret} {{")
            for s in fn['body']:
                lines.append('  ' + s)
            lines.append('}')
        for inv in self.invariants:
            lines.append(f"func {inv['name']}() -> Bool {{ return {inv['expr']} }}")
        return '\n'.join(lines) + '\n'

    def swift_program(self):
        # Global declarations (protocols, generic types, extensions) first.
        lines = list(self.extra_top)
        lines.append(f'struct P{self.pid} {{')
        for name, cases in self.enums:
            conf = self.enum_conformances.get(name)
            lines.append(f"  enum {name}{': ' + conf if conf else ''} {{")
            lines.append('    case ' + ', '.join(cases))
            lines.append('  }')
        for name, fields in self.structs:
            lines.append(f'  struct {name} {{')
            for fname, ftype in fields:
                lines.append(f'    var {fname}: {ftype}')
            lines.append('  }')
        for name, typ, init in self.vars:
            lines.append(f'  static var {name}: {typ} = {init}')
        for fn in self.funcs:
            prefix = 'private static func ' if fn['private'] else 'static func '
            params = ', '.join(
                f'_ {pname}: {ptype}' + (f" = {fn.get('defaults', {}).get(pname)}" if pname in fn.get('defaults', {}) else '')
                for pname, ptype in fn['params'])
            throws = ' throws' if fn['throws'] else ''
            ret = f" -> {fn['ret']}" if fn['ret'] else ''
            lines.append(f"  {prefix}{fn['name']}({params}){throws}{ret} {{")
            for s in fn['body']:
                lines.append('    ' + s)
            lines.append('  }')
        for inv in self.invariants:
            lines.append(f"  static func {inv['name']}() -> Bool {{ return {inv['expr']} }}")
        lines.append('}')
        return '\n'.join(lines) + '\n'

def swift_values(typ, enums, structs):
    """Return Swift literal expressions for TLA domain values of typ."""
    if typ == 'Int':
        return [str(i) for i in range(-3, 4)]
    if typ == 'Bool':
        return ['false', 'true']
    if typ == 'String':
        return ['""', '"a"', '"b"']
    if typ.startswith('[') and typ.endswith(']'):
        inner = typ[1:-1]
        if ':' in inner:
            k, v = inner.split(':', 1)
            kv = swift_values(k.strip(), enums, structs)
            vv = swift_values(v.strip(), enums, structs)
            out = []
            for mask in range(1 << len(kv)):
                keys = [kv[i] for i in range(len(kv)) if mask & (1 << i)]
                for vals in itertools.product(vv, repeat=len(keys)):
                    pairs = ', '.join(f'{a}: {b}' for a, b in zip(keys, vals))
                    out.append('[' + pairs + ']')
            return out
        ev = swift_values(inner, enums, structs)
        out = [f'[{x}]' for x in ev]
        out.append('[]')
        if len(ev) <= 2:
            out.extend(f'[{a}, {b}]' for a, b in itertools.product(ev, repeat=2))
        return out
    if typ.startswith('Set<') and typ.endswith('>'):
        ev = swift_values(typ[4:-1], enums, structs)
        out = []
        for mask in range(1 << len(ev)):
            vals = [ev[i] for i in range(len(ev)) if mask & (1 << i)]
            out.append('Set([' + ', '.join(vals) + '])')
        return out
    if typ.startswith('Optional<') and typ.endswith('>'):
        inner = typ[9:-1]
        return ['nil'] + swift_values(inner, enums, structs)
    if typ.endswith('?'):
        inner = typ[:-1]
        return ['nil'] + swift_values(inner, enums, structs)
    for name, cases in enums:
        if typ == name:
            return ['.' + c for c in cases]
    for name, fields in structs:
        if typ == name:
            field_vals = [swift_values(ft, enums, structs) for _, ft in fields]
            out = []
            for combo in itertools.product(*field_vals):
                args = ', '.join(f'{fn}: {v}' for (fn, _), v in zip(fields, combo))
                out.append(f'{name}({args})')
            return out
    raise ValueError('no swift values for ' + typ)

def canon_expr(var, typ, enums, structs):
    if typ == 'Int':
        return f'String({var})'
    if typ == 'Bool':
        return f'({var} ? "1" : "0")'
    if typ == 'String':
        return f'String(reflecting: {var})'
    if typ.startswith('[') and typ.endswith(']'):
        inner = typ[1:-1]
        if ':' in inner:
            k, v = inner.split(':', 1)
            return f'({var}).map {{ canonDictKey($0.key) + ":" + canonDictValue($0.value) }}.sorted().joined(separator: ",")'
        return f'({var}).map {{ String(describing: $0) }}.joined(separator: ",")'
    if typ.startswith('Set<') and typ.endswith('>'):
        return f'({var}).map {{ String(describing: $0) }}.sorted().joined(separator: ",")'
    if typ.endswith('?') or (typ.startswith('Optional<') and typ.endswith('>')):
        inner = typ[:-1] if typ.endswith('?') else typ[9:-1]
        return f'({var}).map {{ String(describing: $0) }} ?? "nil"'
    return f'String(describing: {var})'

def harness(program):
    pid = program.pid
    enum_defs = program.enums
    struct_defs = program.structs
    lines = []
    lines.append(f'extension P{pid} {{')
    lines.append('  static func runHarness() -> String {')
    lines.append('    func canonDictKey<T>(_ value: T) -> String { String(describing: value) }')
    lines.append('    func canonDictValue<T>(_ value: T) -> String { String(describing: value) }')
    lines.append('    struct H {')
    for name, typ, init in program.vars:
        lines.append(f'      var {name}: {typ}')
    lines.append('    }')
    init_fields = ', '.join(f'{name}: {name}' for name, _, _ in program.vars)
    lines.append(f'    func snap() -> H {{ H({init_fields}) }}')
    lines.append('    func restore(_ s: H) {')
    for name, _, _ in program.vars:
        lines.append(f'      {name} = s.{name}')
    lines.append('    }')
    key_parts = ', '.join(canon_expr(f's.{name}', typ, enum_defs, struct_defs) for name, typ, _ in program.vars)
    lines.append(f'    func stateKey(_ s: H) -> String {{ [{key_parts}].joined(separator: "|") }}')
    lines.append('    let initialState = snap()')
    lines.append('    let initialKey = stateKey(initialState)')
    lines.append('    var queue: [H] = [initialState]')
    lines.append('    var depth: [String: Int] = [initialKey: 0]')
    lines.append('    var seen: Set<String> = [initialKey]')
    lines.append('    var idx = 0')
    lines.append('    var violationDepth: Int? = nil')
    lines.append('    while idx < queue.count {')
    lines.append('      let state = queue[idx]')
    lines.append('      idx += 1')
    lines.append('      restore(state)')
    lines.append('      let stateKeyValue = stateKey(state)')
    lines.append('      let d = depth[stateKeyValue]!')
    inv_expr = ' && '.join(f'{inv["name"]}()' for inv in program.invariants) if program.invariants else 'true'
    lines.append(f'      if violationDepth == nil && !({inv_expr}) {{ violationDepth = d }}')
    lines.append('      if violationDepth != nil { break }')
    # action loops
    for fidx, fn in enumerate(f for f in program.funcs if not f['private']):
        param_names = [f'v{fidx}_{i}' for i in range(len(fn['params']))]
        def emit_call(indent, call_expr):
            pad = ' ' * indent
            lines.append(pad + 'do {')
            inner = pad + '  '
            lines.append(inner + 'restore(state)')
            if fn['throws']:
                lines.append(inner + f'do {{ try {call_expr} }} catch {{}}')
            else:
                lines.append(inner + call_expr)
            lines.append(inner + 'let next = snap()')
            lines.append(inner + 'let nextKey = stateKey(next)')
            lines.append(inner + 'if seen.insert(nextKey).inserted { depth[nextKey] = d + 1; queue.append(next) }')
            lines.append(pad + '}')
        def rec(i, indent):
            pad = ' ' * indent
            if i == len(fn['params']):
                args = ', '.join(param_names)
                emit_call(indent, f"{fn['name']}({args})")
                return
            pname, ptype = fn['params'][i]
            vals = swift_values(ptype, enum_defs, struct_defs)
            name = f'v{fidx}_{i}'
            lines.append(pad + f'let vals{fidx}_{i}: [{ptype}] = [' + ', '.join(vals) + ']')
            lines.append(pad + f'for {name} in vals{fidx}_{i} {{')
            rec(i + 1, indent + 2)
            lines.append(pad + '}')
        rec(0, 6)
    lines.append('    }')
    lines.append('    let trace = violationDepth.map { $0 + 1 } ?? 0')
    lines.append('    return "{\\"states\\":\\(seen.count),\\"violates\\":\\(violationDepth != nil),\\"traceStates\\":\\(trace)}"')
    lines.append('  }')
    lines.append('}')
    return '\n'.join(lines) + '\n'

def build_program(pid, seed):
    r = random.Random(seed)
    choices = [
        'enum_associated', 'generic_box', 'protocol_any', 'extension_computed',
        'loops_control', 'set_dict_iter', 'nested_struct', 'closure_defer',
        'frontier', 'traps',
    ]
    family = r.choice(choices)
    p = Program(pid)
    p.family = family
    def fn(name, params=None, body=None, ret=None, private=False, throws=False, defaults=None):
        return {'name': name, 'params': params or [], 'body': body or [], 'ret': ret,
                'private': private, 'throws': throws, 'defaults': defaults or {}}

    if family == 'enum_associated':
        phase = f'Phase{pid}'
        job = f'Job{pid}'
        p.features = ['enum associated values', 'if case let', 'switch', 'for loop', 'optional if let', 'arrays']
        p.extra_top = [
            f'enum {phase} {{', '  case idle', '  case retrying(attempts: Int)', '  case done(String)', '}',
            f'struct {job} {{', '  var name: String', '  var attempts: Int', '}',
        ]
        p.vars = [('phase', phase, '.idle'), ('attempts', 'Int', '0'),
                  ('label', 'String', '"none"'), ('jobs', f'[{job}]', '[]'),
                  ('maybe', 'Int?', 'nil')]
        p.funcs = [
            fn('start', body=[
                'if case .idle = phase { phase = .retrying(attempts: 0); attempts = 0 }',
                'if case let .retrying(n) = phase { attempts = n }',
                'maybe = attempts > 0 ? attempts : nil',
            ]),
            fn('retry', params=[('n', 'Int')], body=[
                'if n <= 0 { return }',
                'switch phase {',
                'case .idle:',
                '  phase = .retrying(attempts: 1); attempts = 1',
                'case .retrying(let current):',
                '  if current < 2 { phase = .retrying(attempts: current + 1); attempts += 1 } else { phase = .done("ok") }',
                'case .done(let s):',
                '  label = s',
                '}',
                'if let v = maybe { if v > 2 { maybe = nil } }',
            ]),
            fn('finish', params=[('s', 'String')], body=[
                'phase = .done(s)',
                'label = s',
                'if label != "ok" { label = "ok" }',
            ]),
            fn('scan', params=[('n', 'Int')], body=[
                'if n <= 0 || jobs.count >= 2 { return }',
                'for i in 0..<2 {',
                '  if attempts < 3 { jobs.append(JobNAME(name: label, attempts: i)) }',
                '}',
            ]),
        ]
        p.funcs[3]['body'] = [line.replace('JobNAME', job) for line in p.funcs[3]['body']]
        p.invariants = [
            {'name': 'attemptsBounded', 'expr': 'attempts >= 0 && attempts <= 3'},
            {'name': 'labelKnown', 'expr': 'label == "none" || label == "ok"'},
            {'name': 'jobsBounded', 'expr': 'jobs.count <= 2'},
        ]

    elif family == 'generic_box':
        box = f'Box{pid}'
        pair = f'Pair{pid}'
        p.features = ['generic structs', 'two concrete generic types', 'default arguments', 'guard', 'arrays']
        p.extra_top = [
            f'struct {box}<T> {{', '  var value: T', '}',
            f'struct {pair}<A, B> {{', '  var first: A', '  var second: B', '}',
        ]
        p.vars = [
            ('box', f'{box}<Int>', f'{box}<Int>(value: 0)'),
            ('text', f'{box}<String>', f'{box}<String>(value: "a")'),
            ('pair', f'{pair}<Int, String>', f'{pair}<Int, String>(first: 0, second: "a")'),
            ('count', 'Int', '0'),
        ]
        p.funcs = [
            fn('addScore', params=[('value', 'Int')], defaults={'value': '1'}, ret='Int', private=True,
               body=['return value + 1']),
            fn('bump', params=[('n', 'Int')], body=[
                'if box.value >= 2 || n <= 0 { return }',
                'box.value += addScore()',
                'count = box.value',
            ]),
            fn('rename', params=[('s', 'String')], body=[
                'text.value = s',
                'pair.second = s',
                'if pair.first < 2 { pair.first += 1 }',
            ]),
            fn('advance', body=[
                'guard count < 3 else { return }',
                f'let a: {box}<Int> = box',
                f'let b: {box}<Int> = {box}<Int>(value: a.value)',
                f'box = {box}<Int>(value: b.value + 1)',
                'count += 1',
            ]),
        ]
        p.invariants = [
            {'name': 'boxBounded', 'expr': 'box.value >= 0 && box.value <= 4'},
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 3'},
            {'name': 'textKnown', 'expr': 'pair.second == "" || pair.second == "a" || pair.second == "b"'},
        ]

    elif family == 'protocol_any':
        proto = f'Counted{pid}'
        counter = f'Counter{pid}'
        beta = f'Beta{pid}'
        p.features = ['protocols', 'any Protocol', 'class conformance', 'helper with existential', 'if let', 'guard']
        p.extra_top = [
            f'protocol {proto} {{',
            '  var score: Int { get }',
            '  func bump()',
            '  func label() -> String',
            '}',
            f'final class {counter}: {proto} {{',
            '  var score: Int = 0',
            '  func bump() { if self.score < 2 { self.score += 1 } }',
            '  func label() -> String { return "counter" }',
            '}',
            f'final class {beta}: {proto} {{',
            '  var score: Int = 0',
            '  func bump() { if self.score < 1 { self.score += 1 } }',
            '  func label() -> String { return "beta" }',
            '}',
        ]
        p.vars = [('count', 'Int', '0'), ('flag', 'Bool', 'false'), ('maybe', 'Int?', 'nil')]
        p.funcs = [
            fn('describe', params=[('item', f'any {proto}')], ret='String', private=True,
               body=['return item.label()']),
            fn('promote', params=[('n', 'Int')], body=[
                'if count >= 2 || n < 0 { return }',
                f'let c = {counter}()',
                'c.bump()',
                'count = c.score',
                f'let s = describe({beta}())',
                'if s == "beta" { flag = true } else { flag = false }',
                'maybe = n > 0 ? n : nil',
            ]),
            fn('inspect', body=[
                'if count > 0 { count -= 1 }',
                'if let v = maybe { if v < count { count = v } }',
                f'let c = {counter}()',
                'if c.score < 2 { c.bump() }',
                'if c.label() == "counter" { flag = !flag }',
            ]),
        ]
        p.invariants = [
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 2'},
            {'name': 'flagBounded', 'expr': 'flag || !flag'},
        ]

    elif family == 'extension_computed':
        wallet = f'Wallet{pid}'
        p.features = ['structs', 'computed properties', 'mutating method', 'inout',
                      'default arguments', 'closures to helpers', 'optional if let']
        p.extra_top = [
            f'struct {wallet} {{',
            '  var coins: Int',
            '  var history: [Int]',
            '  var doubled: Int { return self.coins * 2 }',
            '}',
        ]
        p.vars = [('wallet', wallet, f'{wallet}(coins: 0, history: [])'),
                  ('count', 'Int', '0'), ('maybe', 'Int?', 'nil'), ('flag', 'Bool', 'false')]
        p.funcs = [
            fn('credit', params=[('value', 'inout Int'), ('delta', 'Int')],
               defaults={'delta': '1'}, private=True,
               body=['value += delta']),
            fn('twice', params=[('transform', '(Int) -> Int'), ('value', 'Int')], ret='Int', private=True,
               body=['let first: Int = transform(value)', 'return transform(first)']),
            fn('earn', params=[('n', 'Int')], body=[
                'if wallet.coins >= 2 || n <= 0 { return }',
                'wallet.coins += n',
                'wallet.history.append(n)',
                'count = wallet.doubled',
                'if count > 6 { count = 6 }',
            ]),
            fn('score', params=[('n', 'Int')], body=[
                'guard count < 4 else { return }',
                'var coins = wallet.coins',
                'credit(&coins)',
                'wallet.coins = coins',
                'count = twice({ $0 + n }, coins)',
                'if count > 6 { count = 6 }',
            ]),
            fn('optionalStep', body=[
                'if let v = maybe { if v > 0 { wallet.coins = v } } else { maybe = 1 }',
                'count = wallet.doubled',
                'flag = count > 2',
            ]),
        ]
        p.invariants = [
            {'name': 'coinsBounded', 'expr': 'wallet.coins >= 0 && wallet.coins <= 4'},
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 6'},
        ]

    elif family == 'loops_control':
        p.features = ['array iteration', 'runtime range', 'stride', 'enumerated',
                      'closures', 'guard', 'optionals']
        p.vars = [('xs', '[Int]', '[1, 0]'), ('total', 'Int', '0'),
                  ('count', 'Int', '0'), ('flag', 'Bool', 'false'), ('maybe', 'Int?', 'nil')]
        p.funcs = [
            fn('run', params=[('n', 'Int')], body=[
                'if n <= 0 || total >= 4 { return }',
                'for value in xs {',
                '  if value >= 0 { total += value }',
                '  if total > 5 { total = 5 }',
                '}',
                'for i in 0..<n {',
                '  if i <= 2 { count += i }',
                '}',
                'for i in xs.indices {',
                '  if i <= 1 { count += xs[i] }',
                '}',
                'for i in stride(from: 0, to: 4, by: 2) { count += i }',
                'flag = total >= 2',
                'maybe = flag ? total : nil',
            ]),
            fn('add', params=[('v', 'Int')], body=[
                'if xs.count >= 3 || v < 0 { return }',
                'xs.append(v)',
                'total = xs.reduce(0) { $0 + $1 }',
                'if total > 5 { total = 5 }',
            ]),
            fn('reset', body=[
                'guard let v = maybe else { return }',
                'if total >= 4 || v < 0 { xs = [0]; total = 0; count = 0; flag = false; maybe = nil }',
            ]),
        ]
        p.invariants = [
            {'name': 'totalBounded', 'expr': 'total >= 0 && total <= 5'},
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 12'},
            {'name': 'xsBounded', 'expr': 'xs.count <= 3'},
        ]

    elif family == 'set_dict_iter':
        p.features = ['Set insert', 'Dictionary subscripting', 'dictionary count', 'removeFirst',
                      'insert', 'firstIndex', 'if let', 'arrays']
        p.vars = [('flags', 'Set<Int>', '[0]'), ('buckets', '[String: Int]', '["": 0, "a": 0, "b": 0]'),
                  ('xs', '[Int]', '[0]'), ('count', 'Int', '0')]
        p.funcs = [
            fn('put', params=[('key', 'String'), ('value', 'Int')], body=[
                'if count > 6 { return }',
                'buckets[key] = buckets[key]! + 1',
                'if value > 0 { buckets[key] = value }',
                'flags.insert(value)',
                'count = buckets.count + flags.count',
            ]),
            fn('sweep', body=[
                'if count > 6 { return }',
                'if flags.contains(0) { count = flags.count }',
                'if buckets["a"]! > 2 { count = buckets.count }',
            ]),
            fn('mutate', params=[('n', 'Int')], body=[
                'if xs.isEmpty || count > 6 { return }',
                'xs.removeFirst()',
                'if n >= 0 { xs.append(n) }',
                'if xs.count > 0 { if xs[0] == n { count = 0 } else { count = -1 } }',
            ]),
        ]
        p.invariants = [
            {'name': 'flagsBounded', 'expr': 'flags.count <= 4'},
            {'name': 'bucketsBounded', 'expr': 'buckets.count <= 4'},
            {'name': 'countBounded', 'expr': 'count >= -1 && count <= 6'},
        ]

    elif family == 'nested_struct':
        book = f'Book{pid}'
        p.features = ['nested struct arrays in dictionaries', 'dictionary subscripting',
                      'if let', 'guard let', 'optional chaining', 'nil coalescing', 'optionals']
        p.extra_top = [
            f'struct {book} {{', '  var title: String', '  var pages: Int', '}',
        ]
        p.vars = [
            ('libraries', f'[String: [{book}]]', f'["": [], "a": [{book}(title: "a", pages: 1)], "b": []]'),
            ('count', 'Int', '0'), ('target', 'String', '"a"'),
            ('maybe', f'{book}?', f'{book}(title: "x", pages: 0)'),
        ]
        p.funcs = [
            fn('add', params=[('key', 'String'), ('pages', 'Int')], body=[
                'if count >= 3 || key != "a" { return }',
                f'let fresh = {book}(title: key, pages: pages)',
                'libraries[key] = [fresh]',
                'count += 1',
            ]),
            fn('read', params=[('key', 'String')], body=[
                'if key != "a" { return }',
                f'var books: [{book}] = libraries[key]!',
                'if books.count > 0 {',
                f'  let first = books[0]',
                '  maybe = first',
                '  if first.pages < 0 { count = 0 } else { count = first.pages }',
                '} else {',
                '  maybe = nil',
                '}',
            ]),
            fn('paginate', body=[
                'guard let book = maybe else { return }',
                f'if book.pages < 2 {{ maybe = {book}(title: book.title, pages: book.pages + 1); count += 1 }}',
                'if count > 3 { count = 3 }',
            ]),
            fn('chain', params=[('n', 'Int')], body=[
                'var p = 0',
                'if let book = maybe { p = book.pages }',
                'if p > 2 || n < 0 { maybe = nil }',
                'if n > 0 { target = "b" } else { target = "a" }',
            ]),
        ]
        p.invariants = [
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 3'},
            {'name': 'targetKnown', 'expr': 'target == "a" || target == "b"'},
        ]

    elif family == 'closure_defer':
        marker = f'Marker{pid}'
        p.features = ['closures to own helpers', 'inout', 'default arguments',
                      'computed property', 'optional if let', 'guard']
        p.extra_top = [
            f'struct {marker} {{',
            '  var value: Int',
            '  var doubled: Int { return self.value * 2 }',
            '}',
        ]
        p.vars = [('marker', marker, f'{marker}(value: 0)'), ('count', 'Int', '0'),
                  ('flag', 'Bool', 'false'), ('maybe', 'Int?', 'nil')]
        p.funcs = [
            fn('applyTwice', params=[('transform', '(Int) -> Int'), ('value', 'Int')], ret='Int', private=True,
               body=['let first: Int = transform(value)', 'return transform(first)']),
            fn('increment', params=[('value', 'inout Int'), ('by', 'Int')],
               defaults={'by': '1'}, private=True, body=['value += by']),
            fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count >= 4 { return }',
                'var local = count',
                'increment(&local)',
                'count = applyTwice({ $0 + n }, local)',
                'if count > 4 { count = 4 }',
                'maybe = count > 0 ? count : nil',
            ]),
            fn('mark', body=[
                'guard let v = maybe else { return }',
                'marker.value = v > 2 ? 2 : v',
                'flag = marker.doubled > 2',
            ]),
        ]
        p.invariants = [
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 4'},
            {'name': 'markerBounded', 'expr': 'marker.value >= 0 && marker.value <= 2'},
        ]

    elif family == 'frontier':
        frontier_names = ['dict_default', 'break_loop', 'continue_loop', 'while_loop',
                          'repeat_while', 'labeled_loop', 'long_while', 'long_while_step',
                          'nested_while', 'never_ending_while', 'defer_stmt',
                          'extension_computed', 'enumerated_loop',
                          'optional_chaining', 'set_iteration', 'dict_iteration',
                          'array_insert', 'first_index', 'struct_methods',
                          'extension_computed', 'generic_inferred', 'nested_optional_chain',
                          'optional_if_var', 'force_unwrap_field', 'field_subscript_assign',
                          'nested_type_qualify']
        frontier_weights = [1 if name != 'never_ending_while' else 0.15
                            for name in frontier_names]
        for new_name in ('struct_methods', 'extension_computed', 'generic_inferred',
                         'nested_optional_chain', 'optional_if_var', 'force_unwrap_field',
                         'field_subscript_assign', 'nested_type_qualify'):
            frontier_weights[frontier_names.index(new_name)] = 8
        frontier = r.choices(frontier_names, weights=frontier_weights)[0]
        p.family = 'frontier'
        p.features = ['loops', 'optional if let', 'guard', frontier]
        p.vars = [('count', 'Int', '0'), ('xs', '[Int]', '[1, 2]'),
                  ('buckets', '[String: Int]', '["": 0, "a": 0, "b": 0]'), ('maybe', 'Int?', 'nil')]
        if frontier == 'dict_default':
            body = [
                'if count > 4 { return }',
                'buckets["a", default: 0] += n',
                'if let v = maybe { count = v } else { maybe = n }',
                'count = buckets.count + count',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'break_loop':
            body = [
                'if n <= 0 || count > 4 { return }',
                'for value in xs {',
                '  if value > n { break }',
                '  count += value',
                '}',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'continue_loop':
            body = [
                'if n <= 0 || count > 4 { return }',
                'for value in xs {',
                '  if value < n { continue }',
                '  count += value',
                '}',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'enumerated_loop':
            body = [
                'if n <= 0 || count > 4 { return }',
                'for (idx, value) in xs.enumerated() {',
                '  if idx <= 1 { count += value + n }',
                '}',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'first_index':
            body = [
                'if n <= 0 || count > 4 { return }',
                'if let idx = xs.firstIndex(of: n) { count = idx } else { count = 0 }',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'array_insert':
            body = [
                'if n <= 0 || count > 4 { return }',
                'if xs.count >= 3 { return }',
                'xs.insert(n, at: 0)',
                'if let v = maybe { count += v } else { maybe = n }',
                'count += xs.count',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'set_iteration':
            body = [
                'if n <= 0 || count > 4 { return }',
                'var sum = 0',
                'for f in flags { if f > 0 { sum += f } }',
                'count = sum > 6 ? 6 : sum',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.vars = [('count', 'Int', '0'), ('flags', 'Set<Int>', '[0]'), ('maybe', 'Int?', 'nil')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'dict_iteration':
            body = [
                'if n <= 0 || count > 4 { return }',
                'var sum = 0',
                'for (k, v) in buckets { if k != "" { sum += v } }',
                'count = sum > 6 ? 6 : sum',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.vars = [('count', 'Int', '0'), ('buckets', '[String: Int]', '["a": 1, "b": 2]'), ('maybe', 'Int?', 'nil')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'optional_chaining':
            book = f'Book{pid}'
            p.extra_top = [f'struct {book} {{', '  var pages: Int', '}']
            p.vars = [('book', f'{book}?', f'{book}(pages: 1)'), ('count', 'Int', '0'), ('maybe', 'Int?', 'nil')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'guard n > 0 else { return }',
                'let p = book?.pages ?? 0',
                'if let v = maybe { count = v + p } else { maybe = n; count = p }',
            ])]
        elif frontier == 'while_loop':
            body = [
                'if n <= 0 || count > 4 { return }',
                'var i = 0',
                'while i < n {',
                '  i += 1',
                '  count += i',
                '}',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'repeat_while':
            body = [
                'if n <= 0 || count > 4 { return }',
                'var i = 0',
                'repeat {',
                '  i += 1',
                '  count += i',
                '} while i < n',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'labeled_loop':
            body = [
                'if n <= 0 || count > 4 { return }',
                'outer: for a in 1...2 {',
                '  for b in 1...2 {',
                '    if a + b > n { break outer }',
                '    count += a',
                '  }',
                '}',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'long_while':
            body = [
                'if count != 0 { return }',
                'var i = 0',
                'while i < 150 { i += 1 }',
                'count = i',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'long_while_step':
            body = [
                'if count != 0 { return }',
                'var i = 0',
                'while i < 90 { i += 3 }',
                'count = i',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'nested_while':
            body = [
                'if count != 0 { return }',
                'var i = 0',
                'var total = 0',
                'while i < 90 {',
                '  var j = 0',
                '  while j < 2 {',
                '    j += 1',
                '    total += 1',
                '  }',
                '  i += 1',
                '}',
                'count = total',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'struct_methods':
            struct = f'Meter{pid}'
            p.extra_top = [
                f'struct {struct} {{', '  var value: Int',
                '  var doubled: Int { return value * 2 }',
                '  mutating func bump() { if value < 2 { value += 1 } }',
                '  func score() -> Int { return value + 1 }', '}',
            ]
            p.vars = [('meter', struct, f'{struct}(value: 0)'), ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 8 { return }',
                'meter.bump()',
                'count = meter.score() + meter.doubled',
            ])]
        elif frontier == 'extension_computed':
            struct = f'Meter{pid}'
            p.extra_top = [
                f'struct {struct} {{', '  var value: Int', '}',
                f'extension {struct} {{', '  var doubled: Int { return value * 2 }',
                '  mutating func bump() { if value < 2 { value += 1 } }', '}',
            ]
            p.vars = [('meter', struct, f'{struct}(value: 0)'), ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 8 { return }',
                'meter.bump()',
                'count = meter.doubled',
            ])]
        elif frontier == 'generic_inferred':
            box = f'Box{pid}'
            p.extra_top = [f'struct {box}<T> {{', '  var value: T', '}']
            p.vars = [('box', f'{box}<Int>', f'{box}(value: 0)'), ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 4 { return }',
                'if box.value < 2 { box.value += 1 }',
                'count = box.value',
            ])]
        elif frontier == 'nested_optional_chain':
            city, address, user = f'City{pid}', f'Address{pid}', f'User{pid}'
            p.extra_top = [
                f'struct {city} {{', '  var zip: Int?', '}',
                f'struct {address} {{', f'  var city: {city}?', '}',
                f'struct {user} {{', f'  var address: {address}?', '}',
            ]
            p.vars = [('user', user, f'{user}(address: nil)'), ('count', 'Int', '0')]
            p.funcs = [
                fn('save', params=[('n', 'Int')], body=[
                    'if n <= 0 || count > 4 { return }',
                    f'user.address = {address}(city: {city}(zip: n))',
                ]),
                fn('read', params=[], body=[
                    'if let z = user.address?.city?.zip { count = z } else { count = 0 }',
                ]),
            ]
        elif frontier == 'optional_if_var':
            bucket = f'Bucket{pid}'
            p.extra_top = [f'struct {bucket} {{', '  var values: [Int]', '}']
            p.vars = [('buckets', f'[String: {bucket}]', '["x": Bucket(values: [])]'),
                      ('count', 'Int', '0')]
            bucket = bucket.replace('X', 'X')
            p.vars = [('buckets', '[String: Bucket]', '["x": Bucket(values: [])]'),
                      ('count', 'Int', '0')]
            # Use the generated type name in the state type.
            p.vars = [('buckets', f'[String: {bucket}]', f'["x": {bucket}(values: [])]'),
                      ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 4 { return }',
                'if var b = buckets["x"] {',
                '  if b.values.count < 2 {',
                '    b.values.append(n)',
                '    buckets["x"] = b',
                '    count = b.values.count',
                '  }',
                '}',
            ])]
        elif frontier == 'force_unwrap_field':
            item, cart = f'Item{pid}', f'Cart{pid}'
            p.extra_top = [
                f'struct {item} {{', '  var count: Int', '}',
                f'struct {cart} {{', f'  var item: {item}?', '}',
            ]
            p.vars = [('cart', cart, f'{cart}(item: {item}(count: 0))'), ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 4 { return }',
                'if cart.item!.count < 2 { cart.item!.count += 1 }',
                'count = cart.item!.count',
            ])]
        elif frontier == 'field_subscript_assign':
            record, registry = f'Record{pid}', f'Registry{pid}'
            p.extra_top = [
                f'struct {record} {{', '  var value: Int', '}',
                f'struct {registry} {{', f'  var records: [String: {record}]', '}',
            ]
            p.vars = [('registry', registry, f'{registry}(records: ["a": {record}(value: 0)])'),
                      ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 4 { return }',
                'if var r = registry.records["a"] {',
                '  if r.value < 2 {',
                '    r.value += 1',
                '    registry.records["a"] = r',
                '    count = r.value',
                '  }',
                '}',
            ])]
        elif frontier == 'nested_type_qualify':
            outer = f'Outer{pid}'
            p.extra_top = [
                f'struct {outer} {{', '  struct Inner { var x: Int }', '  var stats: Inner', '}',
            ]
            p.vars = [('outer', outer, f'{outer}(stats: {outer}.Inner(x: 0))'),
                      ('count', 'Int', '0')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'if n <= 0 || count > 4 { return }',
                'if outer.stats.x < 2 { outer.stats.x += 1 }',
                'count = outer.stats.x',
            ])]
        elif frontier == 'never_ending_while':
            p.vars = [('count', 'Int', '0')]
            body = [
                'while count >= 0 { count = 0 }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        elif frontier == 'defer_stmt':
            body = [
                'guard n > 0 else { return }',
                'if n > 2 { return }',
                'defer { count += 1 }',
                'if let v = maybe { count += v } else { maybe = n }',
            ]
            p.funcs = [fn('step', params=[('n', 'Int')], body=body)]
        else:
            wallet = f'Wallet{pid}'
            p.extra_top = [
                f'struct {wallet} {{', '  var coins: Int', '}',
                f'extension {wallet} {{', '  var doubled: Int { return coins * 2 }', '}',
            ]
            p.vars = [('wallet', wallet, f'{wallet}(coins: 0)'), ('count', 'Int', '0'),
                      ('maybe', 'Int?', 'nil')]
            p.funcs = [fn('step', params=[('n', 'Int')], body=[
                'guard n > 0 else { return }',
                'let c = wallet.coins',
                'if let v = maybe { count = v } else { maybe = n }',
                'wallet.coins = count > 2 ? 2 : count',
                'count = wallet.doubled + c',
            ])]
        bound = 200 if frontier in ('long_while', 'long_while_step', 'nested_while') else 10
        p.invariants = [
            {'name': 'countBounded', 'expr': f'count >= 0 && count <= {bound}'},
        ]

    else:  # traps
        cell = f'Cell{pid}'
        trap_kind = r.choice(['index', 'force', 'removeFirst', 'int8', 'divide', 'dictforce', 'precondition'])
        p.family = 'traps'
        p.features = ['loops', 'optional if let', 'dictionary access', trap_kind]
        p.extra_top = [
            f'struct {cell} {{', '  var value: Int', '  var note: String', '}',
        ]
        p.vars = [
            ('xs', '[Int]', '[1, 2]'), ('maybe', 'Int?', 'nil'),
            ('table', '[String: Int]', '["": 0, "a": 1, "b": 0]'), ('cell', cell, f'{cell}(value: 0, note: "x")'),
            ('count', 'Int', '0'), ('emptyList', '[Int]', '[]'), ('emptyValue', 'Int?', 'nil'),
        ]
        p.funcs = [
            fn('prepare', params=[('n', 'Int')], body=[
                'if n <= 0 || count >= 2 { return }',
                'for i in 0..<2 {',
                '  if i != n { count += i }',
                '}',
                'if let v = maybe { count = v } else { maybe = n }',
                'count += table["a"]!',
                'cell.value = count',
            ]),
            fn('trap', params=[('n', 'Int')], body=[
                'if n < 0 { return }',
                {
                    'index': 'let v = xs[5]; count = v',
                    'force': 'let v = emptyValue!; count = v',
                    'removeFirst': 'emptyList.removeFirst(); count = 1',
                    'int8': 'var small: Int8 = 120; small += Int8(n + 20); count = Int(small)',
                    'divide': 'let q = 10 / (n - n); count = q',
                    'dictforce': 'let v = table["missing"]!; count = v',
                    'precondition': 'precondition(n > 10); count += 1',
                }[trap_kind],
            ]),
        ]
        p.invariants = [
            {'name': 'countBounded', 'expr': 'count >= 0 && count <= 4'},
            {'name': 'xsBounded', 'expr': 'xs.count <= 2'},
        ]

    lines = p.tla_source().splitlines()
    while len(p.tla_source().splitlines()) < 20:
        p.extra_top.insert(0, f'// generated {family} program {pid}')
    return p

SWIFT_ENV = dict(os.environ)
WORK = Path(tempfile.mkdtemp(prefix='tla-swift-differential-'))

def parse_tla(status, out, err):
    text = out + '\n' + err
    if status == 0:
        m = re.search(r'(\d+) distinct states found', text)
        return {'kind':'ok', 'states': int(m.group(1)) if m else None, 'violates':False, 'trace':0}
    if status == 12:
        m = re.search(r'(\d+) distinct states found', text)
        states = int(m.group(1)) if m else None
        states_in_trace = len(re.findall(r'^State \d+:', text, re.M))
        return {'kind':'violation', 'states':states, 'violates':True, 'trace':states_in_trace}
    if status == 255:
        first = next((ln for ln in text.splitlines() if ln.startswith('Error:')), text.splitlines()[0] if text.splitlines() else '')
        return {'kind':'refused', 'reason': first[:300]}
    if status == 13:
        return {'kind':'temporal_fail'}
    if 'did not end after' in text:
        return {'kind':'loop_limit_error', 'status':status, 'tail': text[-400:]}
    return {'kind':'error', 'status':status, 'tail': text[-400:]}

def batch_swift(programs):
    parts = []
    for p in programs:
        parts.append(p.swift_program())
        parts.append(harness(p))
    cases = '\n'.join(f'  case {i}: print(P{p.pid}.runHarness())' for i, p in enumerate(programs))
    parts.append('let batchArgs = CommandLine.arguments\nlet batchIndex = Int(batchArgs[1])!\nswitch batchIndex {\n' + cases + '\n  default: break\n}\n')
    return '\n'.join(parts)

def run_batch(programs, tla_bin, keep=False):
    bd = WORK / f'batch_{programs[0].pid}_{programs[-1].pid}'
    bd.mkdir(parents=True, exist_ok=True)
    src = bd/'Batch.swift'
    src.write_text(batch_swift(programs))
    t0 = time.time()
    try:
        c = subprocess.run(['swiftc', str(src), '-o', str(bd/'batch')], capture_output=True, text=True, env=SWIFT_ENV, timeout=180)
    except subprocess.TimeoutExpired:
        return [{'pid':p.pid,'seed':None,'verdict':'harness_error','error':'batch_swiftc_timeout'} for p in programs]
    if c.returncode != 0:
        return [{'pid':p.pid,'seed':None,'verdict':'harness_error','error':'batch_swiftc_failed','stderr':c.stderr[-1200:]} for p in programs]
    results = []
    for i, p in enumerate(programs):
        d = bd/f'p{p.pid}'
        d.mkdir(exist_ok=True)
        (d/'prog.swift').write_text(p.tla_source())
        try:
            r = subprocess.run([tla_bin, str(d/'prog.swift')], capture_output=True, text=True, timeout=35)
            tla = parse_tla(r.returncode, r.stdout, r.stderr)
        except subprocess.TimeoutExpired:
            tla = {'kind':'timeout'}
        try:
            r = subprocess.run([str(bd/'batch'), str(i)], capture_output=True, text=True, timeout=10)
            if r.returncode != 0:
                swift = {'kind':'trap', 'status':r.returncode, 'tail': r.stderr[-300:]}
            else:
                line = r.stdout.strip().splitlines()[-1]
                val = json.loads(line)
                swift = {'kind':'ok', 'states':val['states'], 'violates':val['violates'], 'trace':val['traceStates']}
        except subprocess.TimeoutExpired:
            swift = {'kind':'timeout'}
        except Exception as e:
            swift = {'kind':'harness_error','tail':str(e)}
        res = {'pid':p.pid,'family':getattr(p,'family',''),'features':list(getattr(p,'features',[])),'tla':tla,'swift':swift}
        if tla['kind'] in ('ok','violation'):
            if swift['kind'] == 'trap':
                res['verdict'] = 'tla_missed_trap'
            elif swift['kind'] != 'ok':
                res['verdict'] = 'swift_nonok'
            elif tla['violates'] != swift['violates']:
                res['verdict'] = 'violation_mismatch'
            elif not tla['violates'] and tla['states'] != swift['states']:
                res['verdict'] = 'state_mismatch'
            elif tla['violates'] and tla['trace'] != swift['trace']:
                res['verdict'] = 'trace_mismatch'
            else:
                res['verdict'] = 'agree'
        elif tla['kind'] == 'refused':
            res['verdict'] = 'refused'
        elif swift['kind'] == 'trap' and tla['kind'] == 'error' and tla.get('status') == 75:
            res['verdict'] = 'both_stopped_trap'
        elif tla['kind'] == 'loop_limit_error' and swift['kind'] == 'timeout':
            res['verdict'] = 'both_loop_error'
        else:
            res['verdict'] = 'tla_error'
        results.append(res)
    if not keep:
        shutil.rmtree(bd, ignore_errors=True)
    return results


def main():
    total = int(sys.argv[1]) if len(sys.argv) > 1 else 50
    start = int(sys.argv[2]) if len(sys.argv) > 2 else 400000
    tla_bin = str(TLA)
    results = []
    for i in range(start, start + total, 25):
        programs = [build_program(pid, pid * 104729 + 97) for pid in range(i, min(start + total, i + 25))]
        results.extend(run_batch(programs, tla_bin))
    counts = Counter(r['verdict'] for r in results)
    failures = [r for r in results if r['verdict'] not in ('agree', 'refused', 'both_stopped_trap', 'both_loop_error')]
    for r in failures:
        print('FAIL', json.dumps(r)[:2000])
    print('SUMMARY', dict(counts))
    if failures:
        sys.exit(1)

if __name__ == '__main__':
    main()
