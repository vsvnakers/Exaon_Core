"""Build or replay the pinned ACT4 RV32 Zve32x unprivileged test plan."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'build/zve'
ACT = OUT / 'riscv-arch-test-act4'
CFG = OUT / 'actcfg'
TESTS = OUT / 'sample'
SUITE = Path('rv32i/Zve32x')
WORK = OUT / 'work'
ELFS = WORK / 'sail-rv32-max/elfs' / SUITE
SIM = OUT / 'acttb'
JOBS = int(os.environ.get('JOBS', '4'))


def configure():
    """Generate the unprivileged test profile from upstream templates."""
    templates = ACT / 'config/sail'
    rv32 = templates / 'sail-rv32-max'
    CFG.mkdir(exist_ok=True)
    shutil.copyfile(rv32/'link.ld', CFG/'link.ld')
    config = (rv32/'test_config.yaml').read_text().replace('riscv64-unknown-elf', 'riscv-none-elf')
    (CFG/'test_config.yaml').write_text(re.sub(r'^objdump_exe:.*\n', '', config, flags=re.M))
    macros = (rv32/'rvmodel_macros.h').read_text()
    for status, code in [('PASS', 0), ('FAIL', 1)]:
        name = 'RVMODEL_HALT_'+status
        macros = re.sub('#define '+name+r'.*?\n\n', f'#define {name} li a0,{code}; ebreak;\n\n',
                        macros, flags=re.S)
    (CFG/'rvmodel_macros.h').write_text(macros)

    udb = (templates/'sail-RVI20U32/sail-RVI20U32.yaml').read_text()
    udb = udb.replace('sail-RVI20U32', 'exaon-zve')
    udb = re.sub(r'^  - \{ name: (F|D|Zcf|Zcd),.*$', '', udb, flags=re.M)
    additions = ''.join('  - { name: '+ext+', version: "= 1.0.0" }\n'
                        for ext in ['Zve32x', 'Zvl32b', 'Zvl64b', 'Zvl128b'])
    udb = udb.replace('params:', additions+'params:')
    udb = udb.replace('MSTATUS_FS_LEGAL_VALUES', 'MSTATUS_VS_LEGAL_VALUES')
    udb = udb.replace('  HW_MSTATUS_FS_DIRTY_UPDATE: precise', '')
    vector = (rv32/'sail-rv32-max.yaml').read_text().split('# Vector params\n')[1].split('  # H params')[0]
    vector = vector.replace('VLEN: 1024', 'VLEN: 128').replace('ELEN: 64', 'ELEN: 32')
    vector = vector.replace('INDEX_MAX_EEW: "64"', 'INDEX_MAX_EEW: "32"')
    vector = vector.replace('MISALIGNED_LEGAL: true', 'MISALIGNED_LEGAL: false')
    vector = vector.replace('VSSTATUS_VS_EXISTS: true', 'VSSTATUS_VS_EXISTS: false')
    udb = re.sub('^  MUTABLE_MISA_[FDV]: .*$', '', udb+'\n'+vector, flags=re.M)
    (CFG/'sail-rv32-max.yaml').write_text(udb)

    sail = (rv32/'sail.json').read_text().replace('"support_level": "Full"', '"support_level": "Integer"')
    sail = sail.replace('"vlen_exp": 10', '"vlen_exp": 7').replace('"elen_exp": 6', '"elen_exp": 5')
    sail = sail.replace('"max_index_eew_exp": 6', '"max_index_eew_exp": 5')
    sail = re.sub(r'("Zv\w+": \{[^}]*"supported": )true', r'\1false', sail)
    (CFG/'sail.json').write_text(sail)


def generate():
    configure()
    uv = ['uv', 'run', '--frozen', '--no-dev']
    options = ['--jobs', str(JOBS), '--extensions', 'Zve32x']
    subprocess.run(uv+['testgen', 'testplans', '-o', OUT/'actcases']+options, cwd=ACT, check=True)
    shutil.copytree(ACT/'tests/env', TESTS/'env', dirs_exist_ok=True)
    shutil.copytree(OUT/'actcases'/SUITE, TESTS/SUITE, dirs_exist_ok=True)
    subprocess.run(uv+['act', CFG/'test_config.yaml', '--workdir', WORK, '--test-dir', TESTS]+options,
                   cwd=ACT, check=True)


def replay(elf):
    path = OUT/'run'/elf.stem
    binary = str(path)+'.bin'
    image = str(path)+'.hex'
    subprocess.run(['riscv-none-elf-objcopy', '-O', 'binary', elf, binary], check=True)
    if Path(binary).stat().st_size > 16*1024*1024:
        raise RuntimeError(f'{elf.name} exceeds test RAM')
    subprocess.run([sys.executable, ROOT/'scripts/bin2hex.py', binary, image], check=True)
    result = subprocess.run([SIM/'Vexn_core_tb', '+HEX='+image, '+DIFFTEST=0',
                             '+MAX_CYCLES=5000000', '+SEED=0'], capture_output=True, text=True, timeout=120)
    print(result.stdout.strip(), flush=True)
    if result.returncode:
        print(result.stderr, file=sys.stderr)
    return result.returncode == 0 and 'PASS ' in result.stdout


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--replay', action='store_true', help='reuse already compiled self-checking ELFs')
    args = parser.parse_args()
    if not args.replay:
        generate()
    programs = sorted(ELFS.glob('*.elf'))
    expected = {p.stem for p in (TESTS/SUITE).glob('*.S')}
    if len(expected) != 528 or expected != {p.stem for p in programs}:
        sys.exit('Expected exactly the 528 pinned ACT4 program names')
    (OUT/'run').mkdir(exist_ok=True)
    subprocess.run(['verilator', '--cc', '--exe', '--build', '-j', str(JOBS), '-DEXN_VECTOR',
                    '--top-module', 'exn_core_tb', '-GMEM_WORDS=4194304', '-GICACHE_INDEX_BITS=7',
                    '-GDCACHE_INDEX_BITS=7', '--Mdir', SIM, '-CFLAGS', f'-I{ROOT}/tb -std=c++17',
                    '-f', 'rtl/filelist.f', 'tb/exn_core_tb.sv', ROOT/'tb/exn_core_main.cpp'],
                   cwd=ROOT, check=True)
    with ThreadPoolExecutor(JOBS) as pool:
        passed = sum(pool.map(replay, programs))
    print(f'ACT4 RV32 Zve32x passed {passed}/{len(programs)}')
    sys.exit(passed != len(programs))
