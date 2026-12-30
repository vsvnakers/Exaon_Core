"""Cross AMO operation, ordering, width and lane with a Python integer oracle."""
from itertools import product
import operator
import os
from pathlib import Path
import random
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "build/x1/act-fd"
prefix = os.getenv("RV_PREFIX") or str(root / "build/compare/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-")
ops = {"swap": lambda a, b: b, "add": operator.add, "xor": operator.xor, "or": operator.or_,
       "and": operator.and_, "min": min, "max": max, "minu": min, "maxu": max}
orders = ("", ".aq", ".rl", ".aqrl")


def signed(x, bits):
    return x - (1 << bits) if x >> (bits - 1) else x


def generate():
    rng = random.Random(1413)
    lines = [".section .text", ".globl _start", "_start:", "li s0,0x80300000"]
    count = 0
    for bits, offset in ((64, 0), (32, 0), (32, 4)):
        mask = (1 << bits) - 1
        shift = offset * 8
        width = "w" if bits == 32 else "d"
        lines.append(f"addi s1,s0,{offset}")
        for order, op, _ in product(orders, ops, range(8)):
            old, src = rng.getrandbits(64), rng.getrandbits(64)
            a, b = (old >> shift) & mask, src & mask
            if op in ("min", "max"):
                result = ops[op](signed(a, bits), signed(b, bits))
            else:
                result = ops[op](a, b)
            new = (old & ~(mask << shift)) | ((result & mask) << shift)
            # Check the sign-extended rd and both halves of the containing word.
            lines.extend([f"li t0,{signed(old, 64)}", "sd t0,0(s0)", f"li t1,{signed(src, 64)}",
                          f"amo{op}.{width}{order} t2,t1,(s1)", f"li t4,{signed(a, bits)}",
                          "beq t2,t4,1f", "j fail", "1: ld t3,0(s0)", f"li t4,{signed(new, 64)}",
                          "beq t3,t4,2f", "j fail", "2:"])
            count += 1
    lines.extend(["li t0,1", "j done", "fail: li t0,3", "done: li t1,0x80380000", "sd t0,0(t1)", "j ."])
    (out / "amo.S").write_text("\n".join(lines) + "\n")
    return count


if __name__ == "__main__":
    count = generate()
    subprocess.run([prefix+"gcc", "-march=rv64imac", "-mabi=lp64", "-nostdlib",
                    "-Wl,-Ttext=0x80000000,--no-relax", "amo.S", "-o", "amo.elf"], cwd=out, check=True)
    subprocess.run([prefix+"objcopy", "-O", "binary", "amo.elf", "amo.bin"], cwd=out, check=True)
    for variant in ("four", "six", "wide"):
        subprocess.run([out / variant / "Vcv", out / "amo.bin", "80380000"], timeout=60, check=True)
        print(f"X1 {variant} AMO matrix PASS ({count} cases)")
