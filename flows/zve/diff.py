"""Generate RV32 vector cases, evaluate with QEMU, replay on the RTL."""
from pathlib import Path
import os
import random
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / 'build/zve-diff'
out.mkdir(parents=True, exist_ok=True)
os.chdir(out)
llvm = Path(os.environ.get('LLVM_BIN', ''))
cc = [llvm/'clang', '--target=riscv32-unknown-elf', '-march=rv32imac_zicsr_zve32x_zvl128b',
      '-mabi=ilp32', '-nostdlib', '-static', '-Wl,--build-id=none']
sim = root / 'build/vector/core_d4_vector/Vexn_core_tb'
rng = random.Random(731)
records = []


def emit(op, mask=False, reduced=False):
    # A case writes at most eight registers. Compare only defined elements
    # for mask outputs and reductions. Other destinations use tu,mu.
    records.append((config, op, mask, reduced, rng.randrange(4)))


for bits in (8, 16, 32):
    for lm in (0.25, 0.5, 1, 2, 4, 8):
        vl = int(128*lm//bits)
        if vl < 4:
            continue
        config = (bits, f'm{lm}' if lm >= 1 else f'mf{int(1/lm)}', vl)
        for name in ('add sub rsub minu min maxu max and or xor sll srl sra '
                     'saddu sadd ssubu ssub aaddu aadd asubu asub smul ssrl ssra '
                     'divu div remu rem mul mulh mulhu mulhsu').split():
            emit(f'v{name}.vx v24,v8,t3,v0.t')
            if name != 'rsub':
                emit(f'v{name}.vv v24,v8,v16')
        for name in 'add rsub and or xor sll srl sra saddu sadd ssrl ssra'.split():
            emit(f'v{name}.vi v24,v8,3')
        for name in 'msgt msgtu'.split():
            emit(f'v{name}.vi v24,v8,-2', True)
        for name in 'madd nmsub macc nmsac'.split():
            emit(f'v{name}.vv v24,v16,v8')
            emit(f'v{name}.vx v24,t3,v8,v0.t')
        for name in 'redsum redand redor redxor redmin redminu redmax redmaxu'.split():
            emit(f'v{name}.vs v24,v8,v16,v0.t', reduced=True)
        for name in 'madc msbc'.split():
            emit(f'v{name}.vvm v24,v8,v16,v0', True)
            emit(f'v{name}.vv v24,v8,v16', True)
            emit(f'v{name}.vx v24,v8,t3', True)
            emit(f'v{name}.vxm v24,v8,t3,v0', True)
        for op in ('vadc.vim v24,v8,-2,v0', 'vmerge.vim v24,v8,-7,v0', 'vmerge.vxm v24,v8,t3,v0',
                   'vmv.v.v v24,v8', 'vmv.v.x v24,t3', 'vmv.v.i v24,3',
                   'vrgather.vx v24,v8,t3', 'vslideup.vx v24,v8,t3',
                   'vslidedown.vx v24,v8,t3', 'vmv1r.v v24,v8', 'vmv2r.v v24,v8',
                   'vmv4r.v v24,v8', 'vmv8r.v v24,v8'):
            emit(op)
        emit('vmadc.vim v24,v8,-2,v0', True)
        emit('vmadc.vi v24,v8,-2', True)
        for name in 'adc sbc'.split():
            emit(f'v{name}.vvm v24,v8,v16,v0')
            emit(f'v{name}.vxm v24,v8,t3,v0')
        for name in 'mslt msltu msle msleu mseq msne'.split():
            emit(f'v{name}.vv v24,v8,v16,v0.t', True)
        for name in 'mslt msltu msle msleu mseq msne msgt msgtu'.split():
            emit(f'v{name}.vx v24,v8,t3,v0.t', True)
            if name not in ('mslt', 'msltu'):
                emit(f'v{name}.vi v24,v8,-1', True)
        for name in 'mandn mand mor mxor morn mnand mnor mxnor'.split():
            emit(f'v{name}.mm v24,v8,v16', True)
        for name in 'msbf msof msif'.split():
            emit(f'v{name}.m v24,v8,v0.t', True)
        for op in ('viota.m v24,v8,v0.t', 'vid.v v24,v0.t', 'vcompress.vm v24,v8,v16',
                   'vslideup.vi v24,v8,3', 'vslidedown.vi v24,v8,2',
                   'vslide1up.vx v24,v8,t3', 'vslide1down.vx v24,v8,t3',
                   'vrgather.vv v24,v8,v16', 'vrgather.vi v24,v8,2',
                   'vmerge.vvm v24,v8,v16,v0', 'vmv.s.x v24,t3'):
            emit(op)
        if bits > 8 or lm < 8:
            emit('vrgatherei16.vv v24,v8,v16')
        if bits >= 16:
            for op in ('vsext', 'vzext'):
                emit(f'{op}.vf2 v24,v8')
                if bits == 32:
                    emit(f'{op}.vf4 v24,v8')
        if bits < 32 and lm <= 4:
            for name in 'waddu wadd wsubu wsub wmul wmulu wmulsu'.split():
                emit(f'v{name}.vv v24,v8,v16,v0.t')
                emit(f'v{name}.vx v24,v8,t3')
            for name in 'waddu wadd wsubu wsub'.split():
                emit(f'v{name}.wv v24,v8,v16')
                emit(f'v{name}.wx v24,v8,t3')
            for name in 'wmacc wmaccu wmaccus wmaccsu'.split():
                emit(f'v{name}.vx v24,t3,v8')
                if name != 'wmaccus':
                    emit(f'v{name}.vv v24,v16,v8')
            for name in 'nsrl nsra nclip nclipu'.split():
                emit(f'v{name}.wv v24,v8,v16')
                emit(f'v{name}.wx v24,v8,t3')
                emit(f'v{name}.wi v24,v8,3')
        if bits < 32:
            for name in ('wredsum', 'wredsumu'):
                emit(f'v{name}.vs v24,v8,v16', reduced=True)


def run(batch, number):
    # Identical arithmetic and operand images in both environments. Reserve
    # four extra bytes per case for the sticky saturation flag.
    body = ['la s0,inputs', 'la s1,results', 'li t3,-11']
    body += ['vsetivli zero,16,e8,m1,tu,mu']
    for reg in (0, 8, 16):
        body += [f'vl8re8.v v{reg},(s0)', 'addi s0,s0,128']
    for (bits, lm, vl), op, mask, reduced, rounding in batch:
        body += [f'vsetvli t0,zero,e{bits},{lm},tu,mu', 'vl8re8.v v24,(s0)',
                 f'csrwi vcsr,{2*rounding}', op, 'vs8r.v v24,(s1)', 'csrr t1,vxsat',
                 'sw t1,128(s1)', 'addi s1,s1,132']
    total = len(batch)*132
    inputs = ','.join(str(rng.randrange(256)) for _ in range(512))
    data = f'.data\n.balign 16\ninputs: .byte {inputs}\nresults: .zero {total}\n'
    start = '.section .text.init,"ax"\n.globl _start\n_start:\n'
    code = '\n'.join(body)+'\n'
    write = f'li a0,1\nla a1,results\nli a2,{total}\nli a7,64\necall\nli a0,0\nli a7,93\necall\n'
    Path('oracle.S').write_text(start+code+write+data)
    subprocess.run(cc+['oracle.S', '-o', 'oracle'], check=True)
    expected = subprocess.check_output(['qemu-riscv32', '-cpu',
        'rv32,v=true,vlen=128,elen=32,vext_spec=v1.0', './oracle'])
    if len(expected) != total:
        raise RuntimeError('short QEMU result')
    Path('expected.bin').write_bytes(expected)
    checks = ['la s1,results','la s2,expected']
    for i, ((bits, lm, vl), op, mask, reduced, _) in enumerate(batch):
        n = 128
        if mask:
            n = (vl+7)//8
        elif reduced:
            n = bits//4 if op.startswith("vwred") else bits//8
        checks += [f'li a0,{i+1}', f'li t0,{n}', '1: addi t0,t0,-1', 'add t1,s1,t0',
                   'add t2,s2,t0', 'lbu t1,0(t1)', 'lbu t2,0(t2)', 'xor t1,t1,t2']
        if mask and vl < 8:
            checks += [f'andi t1,t1,{(1<<vl)-1}']
        checks += ['bnez t1,fail', 'bnez t0,1b', 'lw t1,128(s1)', 'lw t2,128(s2)',
                   'bne t1,t2,fail', 'addi s1,s1,132', 'addi s2,s2,132']
    setup = 'li a0,255\nla t0,fail\ncsrw mtvec,t0\nli t0,512\ncsrs mstatus,t0\n'
    Path('rtl.S').write_text(start+setup+code+'\n'.join(checks)+'\nli a0,0\nfail: ebreak\n'+
                             data+'expected: .incbin "expected.bin"\n')
    subprocess.run(cc+['-Wl,-T,'+str(root/'tb/programs/link.ld'), 'rtl.S','-o','rtl'],check=True)
    subprocess.run([llvm/'llvm-objcopy','-O','binary','rtl','rtl.bin'],check=True)
    subprocess.run(['python3',root/'scripts/bin2hex.py','rtl.bin','rtl.hex'],check=True)
    Path('cases.txt').write_text(''.join(f'{i+1} {r}\n' for i,r in enumerate(batch)))
    subprocess.run([sim,'+HEX=rtl.hex','+DIFFTEST=0',f'+SEED={number}'], check=True)


for i in range(0,len(records),64):
    run(records[i:i+64], i//64)
print(f'PASS {len(records)} QEMU/RTL vector comparisons')
