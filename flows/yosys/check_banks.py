"""Check inferred SRAM shapes before technology mapping destroys the memories."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def check(directory, top, source, params, width, depth):
    script = (f'read_verilog "{ROOT}/rtl/cache/exn_sram_bank.v" "{ROOT}/rtl/{source}"; '
              f"chparam {params} {top}; hierarchy -check -top {top}; "
              "proc; flatten; opt; memory -nomap; opt; check -assert; write_json banks.json")
    subprocess.run([os.environ.get("YOSYS", "yosys"), "-q", "-p", script],
                   cwd=directory, check=True)
    modules = json.loads((directory / "banks.json").read_text())["modules"]
    banks = []
    for module in modules.values():
        for name, cell in module["cells"].items():
            if cell["type"] != "$mem_v2" or not name.endswith(".mem"):
                continue
            shape = tuple(int(cell["parameters"][key], 2) for key in
                          ("WIDTH", "SIZE", "RD_PORTS", "WR_PORTS", "RD_CLK_ENABLE", "WR_CLK_ENABLE"))
            if shape != (width, depth, 1, 1, 1, 1):
                raise ValueError(f"Unexpected bank {name} {shape}")
            banks.append(name)
    if len(banks) != 4:
        raise ValueError(f"Expected four banks in {top}, found {banks}")
    print(f"PASS {top} 4 x {depth} rows x {width} bits, synchronous read and write")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp), "exn_icache", "cache/exn_icache.v",
              "-set INDEX_BITS 7 -set BURST_ENABLE 1", 32, 256)
        check(Path(tmp), "exn_axi_arbiter", "bus/exn_axi_arbiter.v",
              "-set L2_INDEX_BITS 11", 145, 512)
