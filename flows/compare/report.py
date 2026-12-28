"""Join matching benchmark runs and optionally scale throughput by reported CTS clocks."""
import csv
from pathlib import Path
from statistics import geometric_mean
import sys

HERE = Path(__file__).resolve().parent
BUILD = HERE.parents[1] / 'build'


def read(path, key='test'):
    with path.open() as stream:
        rows = list(csv.DictReader(stream))
    records = {r[key]: r for r in rows}
    if len(records) != len(rows):
        raise ValueError(f"Duplicate {key} in {path}")
    return records


def combine():
    old = read(HERE / 'dual_issue.csv')
    previous = read(HERE / 'optimized.csv')
    new = read(BUILD / 'compare/dual_issue.csv')
    peers = read(BUILD / 'peers/peers.csv')
    zb = read(BUILD / 'compare/zb.csv')
    if len(old) != 20 or not old.keys() == previous.keys() == new.keys() == peers.keys() == zb.keys():
        raise ValueError('Expected 20 matching workloads')
    for name in old:
        a, b, p, z = old[name], new[name], peers[name], zb[name]
        for key in ('sha256', 'crc', 'cv_cycles', 'retired'):
            if not a[key] == previous[name][key] == b[key] == p[key]:
                raise ValueError(f'{name} reference mismatch in {key}')
        if (a['scalar_cycles'] != b['scalar_cycles'] or p['ex_cycles'] != b['ex_cycles']
                or z['base_sha256'] != b['sha256'] or z['base_cycles'] != b['ex_cycles']
                or z['base_retired'] != b['retired']):
            raise ValueError(f'{name} inconsistent Exaon results')
        yield dict(p, previous_cycles=previous[name]['ex_cycles'],
                   mispred=b['mispred'], mem_wait=b['mem_wait'], id_empty=b['id_empty'],
                   raw_wait=b['raw_wait'], dual=b['dual'], scalar_cycles=b['scalar_cycles'], old_dual_cycles=a['ex_cycles'],
                   width_one_cycles=b['width_one_cycles'], zb_sha256=z['zb_sha256'],
                   zb_retired=z['zb_retired'], zb_cycles=z['zb_cycles'])


def show(rows, base, target, factor=1):
    ratios = {r['test']: factor * int(r[base]) / int(r[target]) for r in rows}
    wins = sum(x > 1 for x in ratios.values())
    cm = ratios.pop('coremark')
    print(f'{target} vs {base}  CoreMark {cm:.5f}  Embench {geometric_mean(ratios.values()):.5f}  wins {wins}/20')


if __name__ == '__main__':
    rows = list(combine())
    with (BUILD / 'compare/optimized.csv').open('w', newline='') as stream:
        w = csv.DictWriter(stream, fieldnames=rows[0], lineterminator='\n')
        w.writeheader()
        w.writerows(rows)
    print('Equal clock')
    for base in ('scalar_cycles', 'old_dual_cycles', 'previous_cycles', 'width_one_cycles', 'cv_cycles',
                 'ibex', 'cv32e40p', 'cv32e40x', 'scr1'):
        show(rows, base, 'ex_cycles')
    show(rows, 'ex_cycles', 'zb_cycles')
    if len(sys.argv) == 2:
        ppa = read(Path(sys.argv[1]), 'variant')
        if any(float(r['hold_ns']) < 0 for r in ppa.values()):
            raise ValueError('Resolve hold violations before scaling clocks')
        if set(ppa) != {'previous', 'updated'}:
            raise ValueError('Expected matched previous and updated timing measurements')
        print('Previous and updated at estimated clocks after the same timing repair')
        factor = float(ppa['updated']['core_mhz']) / float(ppa['previous']['core_mhz'])
        show(rows, 'previous_cycles', 'ex_cycles', factor)
