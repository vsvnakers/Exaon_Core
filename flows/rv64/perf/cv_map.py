"""Prepare a disposable CVA6 synthesis file list and masked SRAM substitutions."""
from pathlib import Path
import os

root = Path(os.environ["CVA6_REPO_DIR"])
hp = Path(os.environ["HPDCACHE_DIR"])


def sources(path):
    for line in path.read_text().splitlines():
        item = os.path.expandvars(line.split("//")[0].strip())
        if item.startswith("-F "):
            yield from sources(Path(item[3:]))
        elif item:
            yield item.replace(str(root), "cva6").replace(str(hp), "hpdcache")


for name in ("1rw", "wmask_1rw", "wbyteenable_1rw"):
    path = hp / f"rtl/src/common/macros/behav/hpdcache_sram_{name}.sv"
    header = path.read_text().split(");", 1)[0] + ");\n"
    mask = {"1rw": "'1", "wmask_1rw": "wmask", "wbyteenable_1rw": "byte_mask"}[name]
    if name == "wbyteenable_1rw":
        header += """
    wire [NDATA*DATA_SIZE/8-1:0] enables=wbyteenable;
    wire [NDATA*DATA_SIZE-1:0] byte_mask;
    for(genvar b=0;b<NDATA*DATA_SIZE/8;b++) assign byte_mask[b*8+:8]={8{enables[b]}};
"""
    path.write_text(header + f"""
    macro_bank #(.A(ADDR_SIZE),.W(NDATA*DATA_SIZE)) bank(
        clk,cs,we,addr,wdata,{mask},rdata);
endmodule
""")

(hp.parent / "cv.f").write_text("\n".join(sources(root / "core/Flist.cva6")) + "\n")
