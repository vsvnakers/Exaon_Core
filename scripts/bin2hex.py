"""Convert a little-endian binary to one zero-padded readmemh word per line."""
import struct
import sys
from pathlib import Path

data = Path(sys.argv[1]).read_bytes()
if not data:
    sys.exit("Empty program image")
data += bytes(-len(data) % 4)
Path(sys.argv[2]).write_text("".join(f"{word:08x}\n" for word, in struct.iter_unpack("<I", data)))
