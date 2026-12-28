"""Check the four local-memory peer cores against the same RV32 binaries."""
import csv
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import statistics
import subprocess

peers = ['ibex', 'cv32e40p', 'cv32e40x', 'scr1']
with open('../compare/results.csv') as f:
    cases = list(csv.DictReader(f))
if len(cases) != 20 or cases[0]['test'] != 'coremark':
    raise ValueError('Run make compare first')


def run(case):
    name = case['test']
    binary = Path('../compare/images') / (name + '.bin')
    if sha256(binary.read_bytes()).hexdigest() != case['sha256']:
        raise ValueError('Image mismatch for ' + name)
    row = {k: case[k] for k in ['test', 'sha256', 'retired', 'crc', 'ex_cycles', 'cv_cycles']}
    for core in peers:
        p = subprocess.run([f'obj_{core}/Vpeer', binary], text=True, capture_output=True, timeout=300)
        log = Path('logs') / f'{name}.{core}'
        log.write_text(p.stdout + p.stderr)
        result = dict(x.split('=') for line in p.stdout.splitlines()
                      if line.startswith('status=') for x in line.split())
        if (p.returncode or result['status'] != '0' or int(result['cycles']) <= 0
                or result['retired'] != case['retired'] or int(result['crc'], 16) != int(case['crc'], 16)):
            raise ValueError(f'Check {log} against {case["retired"]} retired and CRC {case["crc"]}')
        row[core] = int(result['cycles'])
    print(name, flush=True)
    return row


Path('logs').mkdir(exist_ok=True)
with ThreadPoolExecutor(5) as pool:
    rows = list(pool.map(run, cases))
with open('peers.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
    w.writeheader()
    w.writerows(rows)
for name in ['cv_cycles'] + peers:
    ratios = [int(r[name]) / int(r['ex_cycles']) for r in rows]
    print(name, 'CoreMark', ratios[0], 'Embench', statistics.geometric_mean(ratios[1:]),
          'wins', sum(x > 1 for x in ratios))
