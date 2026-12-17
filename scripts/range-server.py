#!/usr/bin/env python3
"""Loopback file server for testing the music player offline: python3 -I scripts/range-server.py --file tone.m4a --port 8765

`python3 -m http.server` ignores Range, and the player's loader depends on it. Bounded ranges get 206 at --bounded-rate;
open-ended and no-Range requests get --open-rate (30 KB/s by default, to see what a slow open-ended read would do); suffix ranges get 416.
Every request is logged to stderr as one line: method, Range, status, bytes, ms, and t (when it started, in ms since the server did).
--status-for K limits --status-after to K requests, after which it serves again; --pad-free MIB serves the file followed by a made-up free box of that
size (under 4096), a file whose boxes the player's loader can still walk but that is too long to keep; --hold N SECONDS makes request N+1 wait before it is answered.
"""
import argparse
import re
import struct
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, urlsplit

args = None
data = b""
lock = threading.Lock()
count = 0
pad = 0
begun = time.monotonic()


def part(lo, hi):
    """Bytes lo..hi of the file followed by the --pad-free box."""
    out = data[lo:hi + 1]
    if pad and hi >= len(data):
        box = struct.pack(">I4s", pad, b"free")
        a, b = max(lo, len(data)) - len(data), hi - len(data)
        out += box[a:b + 1] + bytes(max(0, b + 1 - max(a, 8)))
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def handle(self):
        try:
            super().handle()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_GET(self):
        global count
        started = time.monotonic()
        with lock:
            count += 1
            number = count
        query = urlsplit(self.path).query
        rng = self.headers.get("Range")
        if args.hold and number == args.hold[0] + 1:
            time.sleep(args.hold[1])
        if args.redirect_first and ("r", "1") not in parse_qsl(query):
            return self.reply(302, b"", started, rng, {"Location": self.path + ("&" if query else "?") + "r=1"})
        if args.redirect_to and number == 1:
            return self.reply(302, b"", started, rng, {"Location": args.redirect_to})
        if args.status_after is not None and number > args.status_after[0] and (args.status_for is None or number <= args.status_after[0] + args.status_for):
            return self.reply(args.status_after[1], b"", started, rng)
        match = re.fullmatch(r"bytes=(\d*)-(\d*)", rng or "")
        size = len(data) + pad
        if rng and not (match and match.group(1)):
            return self.reply(416, b"", started, rng, {"Content-Range": f"bytes */{size}"})
        if not match:
            return self.reply(200, part(0, size - 1), started, rng, rate=args.open_rate)
        lo = int(match.group(1))
        hi = min(int(match.group(2)), size - 1) if match.group(2) else size - 1
        if lo >= size or lo > hi:
            return self.reply(416, b"", started, rng, {"Content-Range": f"bytes */{size}"})
        rate = args.bounded_rate if match.group(2) else args.open_rate
        self.reply(206, part(lo, hi), started, rng, {"Content-Range": f"bytes {lo}-{hi}/{size}"}, rate)

    def reply(self, status, body, started, rng, headers=None, rate=0):
        sent = 0
        try:
            self.send_response(status)
            self.send_header("Content-Type", "audio/mp4")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Accept-Ranges", "bytes")
            for name, value in (headers or {}).items():
                self.send_header(name, value)
            self.end_headers()
            step = max(int(rate / 20), 1) if rate else len(body) or 1
            for i in range(0, len(body), step):
                piece = body[i:i + step]
                self.wfile.write(piece)
                sent += len(piece)
                if rate:
                    time.sleep(len(piece) / rate)
        except (BrokenPipeError, ConnectionResetError):
            pass
        print(f"GET range={rng or '-'} -> {status} bytes={sent} ms={(time.monotonic() - started) * 1000:.0f} t={(started - begun) * 1000:.0f}", file=sys.stderr, flush=True)


def main():
    global args, data, pad
    parser = argparse.ArgumentParser()
    parser.add_argument("--file", required=True)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--bounded-rate", type=int, default=3_000_000, help="bytes/s for bounded ranges")
    parser.add_argument("--open-rate", type=int, default=30_000, help="bytes/s for open-ended or no-Range requests")
    parser.add_argument("--redirect-first", action="store_true", help="302 any request without r=1 to the same path with r=1")
    parser.add_argument("--redirect-to", metavar="URL", help="302 the first request to URL")
    parser.add_argument("--status-after", nargs=2, type=int, metavar=("N", "CODE"), help="answer every request after the first N with CODE")
    parser.add_argument("--status-for", type=int, metavar="K", help="with --status-after, answer CODE to K requests only, then serve again")
    parser.add_argument("--pad-free", type=int, default=0, metavar="MIB", help="serve the file followed by a free box of MIB MiB (under 4096), made up on the fly")
    parser.add_argument("--hold", nargs=2, type=int, metavar=("N", "SECONDS"), help="request N+1 waits SECONDS before it is answered")
    args = parser.parse_args()
    if not 0 <= args.pad_free < 4096:
        parser.error("--pad-free must be from 0 to 4095 MiB")
    pad = args.pad_free << 20
    with open(args.file, "rb") as f:
        data = f.read()
    ThreadingHTTPServer(("127.0.0.1", args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
