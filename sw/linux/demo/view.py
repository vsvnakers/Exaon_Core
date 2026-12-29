"""Local viewer for the RGB332 stream emitted by the RTL display controller."""
import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import signal
import struct
import time
import subprocess
import zlib

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "build/os"
HTML = Path(__file__).with_name("viewer.html")


def png(frame, scale=1):
    if len(frame) != 128*80:
        raise ValueError("incomplete RGB332 framebuffer")

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag+data))

    palette = bytes(channel for i in range(256) for channel in
                    ((i >> 5)*255//7, ((i >> 2) & 7)*255//7, (i & 3)*85))
    header = struct.pack(">2I5B", 128*scale, 80*scale, 8, 3, 0, 0, 0)
    rows = bytearray()
    for y in range(80):
        row = frame[y*128:y*128+128]
        rows.extend((b'\0' + b''.join(bytes([c])*scale for c in row))*scale)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'PLTE', palette)
            + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


class Screen(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        self.server.last_view = time.monotonic()
        if self.path == "/":
            body, kind = HTML.read_bytes(), "text/html; charset=utf-8"
        elif self.path == "/frame" and screen.exists():
            body, kind = png(screen.read_bytes()), "image/png"
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.headers.get("Origin") != origin or self.path not in ("/0","/1","/2","/3","/4"):
            self.send_error(403)
            return
        tmp = screen.with_suffix(".tmpkey")
        tmp.write_text(self.path[1])
        tmp.replace(key)
        self.send_response(204)
        self.end_headers()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--png", type=Path, help="export the captured smoke-test frame")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    if args.png:
        args.png.write_bytes(png((OUT/"screen").read_bytes(), 5))
    else:
        screen = OUT/"live"
        key = OUT/"live.key"
        origin = f"http://127.0.0.1:{args.port}"
        with HTTPServer(("127.0.0.1", args.port), Screen) as server:
            screen.unlink(missing_ok=True)
            key.write_text("0")
            print("Open", origin, "and wait for Linux to boot", flush=True)
            sim = subprocess.Popen([OUT/"soc/Vexn_linux_soc_tb", "--bios", ROOT/"build/sw/rustsbi-exaon.bin",
                                    "--kernel", OUT/"Image", "--dtb", OUT/"exaon.dtb",
                                    "--display", screen, "--live", "--max-cycles", str(1 << 48), "--quiet"])
            try:
                server.timeout = .25
                server.last_view = time.monotonic()
                paused = False
                while sim.poll() is None:
                    server.handle_request()
                    # Keep the booted guest ready without burning a CPU core
                    # after the browser closes.
                    idle = screen.exists() and time.monotonic() - server.last_view > 10
                    if idle != paused:
                        sim.send_signal(signal.SIGSTOP if idle else signal.SIGCONT)
                        paused = idle
                raise SystemExit(sim.returncode or "simulator stopped")
            except KeyboardInterrupt:
                pass
            finally:
                if sim.poll() is None:
                    sim.send_signal(signal.SIGCONT)
                    sim.terminate()
                sim.wait()
