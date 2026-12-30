"""Check inferred SRAM shapes before technology mapping destroys the memories."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def check(directory, top, source, params, width, depth, tags=None, count=4, tag_depth=None):
    if source.endswith(".f"):
        files = (ROOT / "rtl" / source).read_text().split()
    else:
        files = ["rtl/cache/exn_sram_bank.v", "rtl/cache/exn_data_bank.v", f"rtl/{source}"]
    inputs = " ".join(f'"{ROOT / name}"' for name in files)
    configure = f"chparam {params} {top}; " if params else ""
    script = (f"read_verilog -sv {inputs}; {configure}hierarchy -check -top {top}; "
              "proc; flatten; opt; memory -nomap; opt; check -assert; write_json banks.json")
    subprocess.run([os.environ.get("YOSYS", "yosys"), "-q", "-p", script],
                   cwd=directory, check=True)
    modules = json.loads((directory / "banks.json").read_text())["modules"]
    if top == "exn_outer64":
        cells = modules[top]["cells"]
        for level, rows, tag in ((2, 4096, 46), (3, 32768, 43)):
            for name, bits in (("data", 512), ("tag", tag), ("v", 1)):
                cell = cells[f"{name}{level}"]
                keys = ("WIDTH", "SIZE", "RD_PORTS", "WR_PORTS", "RD_CLK_ENABLE", "WR_CLK_ENABLE")
                shape = tuple(int(cell["parameters"][key], 2) for key in keys)
                if cell["type"] != "$mem_v2" or shape != (bits, rows, 1, 1, 1, 1):
                    raise ValueError(f"Unexpected outer bank {name}{level} {shape}")
            print(f"PASS L{level} {rows} rows, synchronous data, tags and valid bits")
        return
    banks, tag_banks = [], []
    for module in modules.values():
        for name, cell in module["cells"].items():
            if cell["type"] != "$mem_v2" or not name.endswith((".ram", ".tags") if tags and not tag_depth else ".mem"):
                continue
            shape = tuple(int(cell["parameters"][key], 2) for key in
                          ("WIDTH", "SIZE", "RD_PORTS", "WR_PORTS", "RD_CLK_ENABLE", "WR_CLK_ENABLE"))
            is_tag = name.endswith(".tags") or (tag_depth and ".tag_" in name)
            if shape != (tags if is_tag else width, tag_depth if is_tag and tag_depth else depth, 1, 1, 1, 1):
                raise ValueError(f"Unexpected bank {name} {shape}")
            (tag_banks if is_tag else banks).append(name)
    if tags and len(tag_banks) != count:
        raise ValueError(f"Expected {count} tag banks in {top}, found {tag_banks}")
    if len(banks) != count:
        raise ValueError(f"Expected {count} banks in {top}, found {banks}")
    if tag_depth:
        print(f"PASS {top} tags {count} x {tag_depth} rows x {tags} bits")
    print(f"PASS {top} {count} x {depth} rows x {width} bits, synchronous read and write")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp), "exn_axi64", "rv64/filelist.f", "", 32, 1024, tags=32, count=8, tag_depth=128)
        check(Path(tmp), "exn_outer64", "rv64/exn_outer64.sv", "", 512, 4096)
        for bits in (7, 8):
            check(Path(tmp), "exn_icache", "cache/exn_icache.v",
                  f"-set INDEX_BITS {bits} -set BURST_ENABLE 1", 32, 2 << bits)
            check(Path(tmp), "exn_dcache", "cache/exn_dcache.v",
                  f"-set SET_BITS {bits}", 32, 4 << bits, count=2)
        check(Path(tmp), "exn_axi_arbiter", "bus/exn_axi_arbiter.v",
              "-set L2_INDEX_BITS 11", 145, 512)

        for bits in (12, 14):
            check(Path(tmp), "exn_line_store", "soc/exn_line_store.sv",
                  f"-set INDEX {bits}", 128, 1 << (bits - 2), tags=28-bits)
        check(Path(tmp), "exn_line_store", "soc/exn_line_store.sv",
              "-set INDEX 14 -set TWO_WAY 1", 128, 4096, tags=14, count=8)
