"""Check pre-mapping Yosys memory shapes in the banked core."""
from pathlib import Path
import re
import sys

target = sys.argv[1]
kind = "wide" if target == "wide-fd" else target
regs = {"wide": 256, "four": 128}[kind]
raw = Path("build/x1", target + "-mem.txt").read_text()
mem = {}
for block in raw.split("cell $mem_v2 ")[1:]:
    name = block.split()[0].lstrip("\\")
    fields = dict(re.findall(r"parameter \\(WIDTH|SIZE|RD_PORTS|WR_PORTS) (\d+)", block))
    mem[name] = tuple(int(fields[k]) for k in ("SIZE", "WIDTH", "RD_PORTS", "WR_PORTS"))

expected = {f"registers.bank[{bank}].storage.rows": (regs // 16, 64, 2, 1)
            for bank in range(16)}
if target == "wide-fd":
    # Each architectural register must have exactly one 64-bit Q driver.
    # The issue window observes the entire file, so Slang lowers it to DFFs.
    wire = Path("build/x1/fp-regs.txt").read_text()
    if not re.search(r"wire width 2048 \\serial_unit\.fpu\.regs$", wire, re.M):
        raise ValueError("Missing 32x64 FP commit file")
    drivers = Path("build/x1/fp-drivers.txt").read_text().split("cell $dff ")[1:]
    slices = []
    for block in drivers:
        q = re.search(r"connect \\Q \\serial_unit\.fpu\.regs \[(\d+):(\d+)\]", block)
        if not q or not re.search(r"parameter \\WIDTH 64$", block, re.M):
            raise ValueError("Unexpected FP commit file driver")
        slices.append(tuple(map(int, q.groups())))
    if sorted(slices) != [(i + 63, i) for i in range(0, 2048, 64)]:
        raise ValueError("Missing, overlapping or misaligned FP commit file drivers")
    print("FP commit file PASS: 32 x 64-bit DFFs")
# Slang emits one write enable per byte at a common address.
expected.update({f"cache.data_ways[{way}].banks[{bank}].words.rows": (256, 64, 1, 8)
                 for way in range(4) for bank in range(8)})
expected.update({f"cache.data_ways[{way}].lines.rows": (256, 512, 1, 64)
                 for way in range(4)})
banks = 8 if kind == "wide" else 4
depth = 32 if kind == "wide" else 16
expected.update({f"backing[{b}].rows": (depth, 237 if kind == "wide" else 233, 1, 1)
                 for b in range(banks)})
for name, shape in expected.items():
    if mem.get(name) != shape:
        raise ValueError(f"{kind} {name} expected {shape}, got {mem.get(name)}")
if set(mem) & {"prf", "cache.ddata", "cache.idata", "rob", "meta", "debug_values.shadow"}:
    raise ValueError("Unexpected monolithic array or retirement trace in hardware")
if mem["free_list"][3] > banks + 2:
    raise ValueError("Unexpected free-list reset write ports")
print(f"{target} PASS: 16 PRF banks (2R1W), 4 I and 32 D arrays, "
      f"{banks} ROB banks (1R1W), free list {mem['free_list']}")
