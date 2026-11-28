#!/usr/bin/env python3
"""Mutation test of the independent oracle: corrupt each engine answer in the battery and count how often the oracle
rejects the corrupted answer. Identity mutations (e.g. negating 0) are detected and not counted.
Usage: python3 tests/mutation.py [--json]   (needs bin/cli-anything-qoqoro-solve)"""
import json, subprocess, re, sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
Q = os.path.join(HERE, '..', 'bin', 'cli-anything-qoqoro-solve')
cases = json.load(open(os.path.join(HERE, 'battery.json')))
def run(*a):
    return json.loads(subprocess.run([Q, '--json', *a], capture_output=True, text=True).stdout)
stats, misses, rows = {}, [], []
for c in cases:
    ans = run('solve', c['input'], '--mode', c['mode'], '--no-check')['result']['answer']
    muts = []
    NEW = ('matrix-det', 'matrix-inv', 'matrix-transpose', 'matrix-rank', 'matrix-rref', 'matrix-nullspace', 'matrix-eigen',
           'matrix-arith', 'linear-system', 'sums', 'divergence', 'curl', 'laplacian')
    def bump(text, which):
        # add 1 to the which-th number that is not part of a name (x2, sqrt5 stay)
        nums = [m for m in re.finditer(r'(?<![A-Za-z_0-9.])(\d+)(?![0-9.]*[A-Za-z_(])', text)]
        if len(nums) <= which: return None
        m = nums[which]
        return text[:m.start()] + str(int(m.group(1)) + 1) + text[m.end():]
    if c['mode'] in NEW or (c['mode'] == 'gradient' and ';' not in c['input']):
        for kind, which in (('bump-first-number', 0), ('bump-second-number', 1)):
            mm = bump(ans, which)
            if mm and mm != ans: muts.append((kind, mm))
        if c['mode'] in ('sums', 'laplacian', 'divergence') and not ans.startswith('(') and ans.strip() != '0':
            muts.append(('scale', '1.01*(' + ans + ')'))
    elif c['mode'] in ('solve', 'critical-points'):
        m = re.search(r'x = (-?[0-9.]+(?:/[0-9]+)?)(?![0-9*/(])', ans)
        if m:
            muts.append(('shift-root', ans.replace(m.group(0), 'x = (' + m.group(1) + ') + 1/2', 1)))
        parts = ans.split(' or ')
        if len(parts) > 1: muts.append(('drop-root', ' or '.join(parts[1:])))
    elif c['mode'] != 'gradient':
        pre, rhs, tail = '', ans, ''
        if ' = ' in ans and c['mode'] in ('tangent-line', 'implicit', 'laplace-ode'): pre, rhs = ans.split(' = ', 1); pre += ' = '
        if rhs.endswith(' + C'): rhs, tail = rhs[:-4], ' + C'
        if '+ O(' in rhs: k = rhs.index('+ O('); rhs, tail = rhs[:k].strip(), ' ' + rhs[k:]
        if rhs.strip() not in ('0',):
            muts += [('scale', pre + '1.01*(' + rhs + ')' + tail), ('negate', pre + '-(' + rhs + ')' + tail)]
            if c['mode'] != 'integral': muts.append(('plus1', pre + '(' + rhs + ') + 1' + tail))
            sw = re.sub(r'\bsin\(', 'TMP(', rhs); sw = re.sub(r'\bcos\(', 'sin(', sw).replace('TMP(', 'cos(')
            if sw != rhs: muts.append(('swap-sin-cos', pre + sw + tail))
    for kind, m in muts:
        v = run('check', c['input'], '--mode', c['mode'], '--answer', m)['result']['check']
        s = stats.setdefault(kind, {'caught': 0, 'missed': 0, 'skipped': 0})
        key = {'fail': 'caught', 'pass': 'missed'}.get(v['status'], 'skipped'); s[key] += 1
        rows.append({'mode': c['mode'], 'input': c['input'], 'mutation': kind, 'answer': m, 'verdict': v['status']})
        if key == 'missed': misses.append(rows[-1])
tot = {k: sum(s[k] for s in stats.values()) for k in ('caught', 'missed', 'skipped')}
if '--json' in sys.argv: print(json.dumps({'by_kind': stats, 'total': tot, 'missed': misses}, indent=1))
else:
    for k, s in stats.items(): print(f'{k:13} {s}')
    print('total', tot)
    for m in misses: print('MISSED', m)
