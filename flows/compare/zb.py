"""Compare two compiler targets on the same Zba/Zbb-capable RTL."""
import csv
import hashlib
import statistics
import subprocess
from concurrent.futures import ThreadPoolExecutor

from run import OUT, BUCKETS


def run(case):
    name = case['test']
    row = dict(test=name)
    for key, directory in (('base', 'images'), ('zb', 'images-zb')):
        image = OUT / directory / (name + '.bin')
        row[key + '_sha256'] = hashlib.sha256(image.read_bytes()).hexdigest()
        log = OUT / 'runs' / (name + '.zb-' + key)
        p = subprocess.run([OUT / 'zb/Vexn_axi4_top', image],
                           text=True, capture_output=True, timeout=300)
        log.write_text(p.stdout + p.stderr)
        d = dict(i.split('=') for line in p.stdout.splitlines()
                 if line.startswith(('issued=', 'status=')) for i in line.split())
        if (p.returncode or d['status'] != '0' or int(d['crc'], 16) != int(case['crc'], 16)
                or sum(int(d[k]) for k in BUCKETS) != int(d['cycles'])
                or int(d['issued']) + int(d['dual']) + 4 != int(d['retired'])):
            raise ValueError(log)
        row[key + '_cycles'] = int(d['cycles'])
        row[key + '_retired'] = int(d['retired'])
        if key == 'base' and (row['base_sha256'] != case['sha256']
                              or d['retired'] != case['retired'] or d['cycles'] != case['ex_cycles']):
            raise ValueError(f'Base binary or RTL mismatch for {name}')
    row['speedup'] = row['base_cycles'] / row['zb_cycles']
    return row


if __name__ == '__main__':
    with (OUT / 'results.csv').open() as f:
        cases = list(csv.DictReader(f))
    if len(cases) != 20 or cases[0]['test'] != 'coremark':
        raise ValueError('Run make compare first')
    with ThreadPoolExecutor(5) as pool:
        rows = list(pool.map(run, cases))
    with (OUT / 'zb.csv').open('w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=rows[0], lineterminator='\n')
        w.writeheader()
        w.writerows(rows)
    print('CoreMark', rows[0]['speedup'])
    print('Embench', statistics.geometric_mean(r['speedup'] for r in rows[1:]))
