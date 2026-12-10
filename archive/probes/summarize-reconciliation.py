"""Validate probe outputs and summarize batch costs across both declaration orders."""
import json
import statistics
from pathlib import Path

root = Path(__file__).resolve().parents[2] / 'builds/reconciliation-probe'

def records(filename, prefix):
    result = []
    for line in (root / filename).read_text().splitlines():
        fields = line.split(',')
        if fields[0] == prefix:
            result.append({'scenario': fields[1], **dict(x.split('=', 1) for x in fields[2:])})
    return result

cases = records('results.csv', 'case')
controls = records('no-reconcile.csv', 'case')
assert len(cases) == 56 and len(controls) == 28
extra = {'bold-then-text': 0, 'text-then-bold': 1, 'apply-then-text': 1,
         'cancel-then-text': 1, 'two-escapes-then-text': 1,
         'open-type-apply-text': 2, 'two-bold-clicks': 0}
for r in cases + controls:
    assert int(r['failures']) == 0, r
    assert r['input'] == r['events'], r
    if int(r['always']):
        expected = int(r['events'])
    elif int(r['suppressed']):
        expected = int(r['scenario'] == 'text-then-bold')
    else:
        expected = extra[r['scenario']]
    assert int(r['reconcile']) == expected, r

samples = records('benchmark.csv', 'bench')
assert len(samples) == 252
out = []
for scenario in ['bold-then-text', 'apply-then-text', 'open-type-apply-text']:
    for mode in ['unconditional', 'conditional', 'suppressed']:
        cpu, wall, passes = [], [], []
        for trial in range(7):
            rs = [r for r in samples if r['scenario'] == scenario and int(r['trial']) == trial
                  and ('unconditional' if int(r['always']) else
                       'suppressed' if int(r['suppressed']) else 'conditional') == mode]
            assert len(rs) == 4
            assert {(r['toolbar_after'], r['dialog_first']) for r in rs} == {('0','0'),('0','1'),('1','0'),('1','1')}
            assert all(int(r['failures']) == 0 and int(r['batches']) == 100 for r in rs)
            n = sum(int(r['batches']) for r in rs)
            cpu.append(sum(float(r['cpu_ms']) for r in rs) * 1000 / n)
            wall.append(sum(float(r['wall_ms']) for r in rs) * 1000 / n)
            passes.append(sum(int(r['input']) + int(r['reconcile']) for r in rs) / n)
        assert len(set(passes)) == 1
        item = dict(scenario=scenario, mode=mode, passes_per_batch=passes[0],
                    median_cpu_us_per_batch=statistics.median(cpu),
                    median_wall_us_per_batch=statistics.median(wall),
                    min_trial_cpu_us_per_batch=min(cpu), max_trial_cpu_us_per_batch=max(cpu),
                    batches=2800)
        out.append(item)
        print(f"{scenario:24} {mode:13} passes={passes[0]:2.0f} CPU={item['median_cpu_us_per_batch']:.3f} us wall={item['median_wall_us_per_batch']:.3f} us")
(root / 'summary.json').write_text(json.dumps(out, indent=2) + '\n')
print('Validated 84 functional cases and 25,200 benchmark batches.')
