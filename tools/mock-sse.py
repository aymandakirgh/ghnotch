#!/usr/bin/env python3
"""Tiny OpenAI-compatible mock for the AI command bar's streaming path.

POST /v1/chat/completions with "stream": true answers as server-sent events: a role chunk,
40 content deltas 50 ms apart, a finish chunk, then `data: [DONE]`. With "stream" false (or
absent) it answers once with the whole text as JSON. Every delta is logged to stdout with a
monotonic timestamp, so a run can be compared with what the app logged.

Usage: python3 tools/mock-sse.py [--port 8765] [--delay 0.05] [--deltas 40]
"""
import argparse
import json
import socket
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

WORDS = ("The notch streams every word of this mock answer as its own server sent event, "
         "fifty milliseconds apart, so the app can prove it renders tokens as they arrive "
         "instead of waiting for the whole reply.").split()


def pieces(count):
    return [WORDS[i % len(WORDS)] + " " for i in range(count)]


class Handler(BaseHTTPRequestHandler):
    # HTTP/1.0: the body ends when the connection closes, so no chunked framing is needed.
    protocol_version = "HTTP/1.0"
    delay = 0.05
    deltas = 40

    def setup(self):
        super().setup()
        # Without this, Nagle plus delayed ACKs hold each small event back by ~200 ms.
        self.request.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

    def log_message(self, fmt, *args):
        pass

    def do_POST(self):
        if self.path.rstrip("/") != "/v1/chat/completions":
            self.send_error(404)
            return
        length = int(self.headers.get("Content-Length") or 0)
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            self.send_error(400)
            return
        parts = pieces(self.deltas)
        if not body.get("stream"):
            payload = json.dumps({"choices": [{"message": {"role": "assistant", "content": "".join(parts).strip()}}]})
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(payload.encode())
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        self.event({"choices": [{"delta": {"role": "assistant"}}]})
        start = time.monotonic()
        for index, piece in enumerate(parts):
            self.event({"choices": [{"delta": {"content": piece}}]})
            print(f"delta {index + 1:02d} t={(time.monotonic() - start) * 1000:7.1f} ms", flush=True)
            # Spin to a deadline: on a throttled or timer-coalescing Mac, time.sleep(0.05) can
            # take 150 ms, which would make the mock slower than the spec it documents.
            deadline = start + (index + 1) * self.delay
            while time.monotonic() < deadline:
                pass
        self.event({"choices": [{"delta": {}, "finish_reason": "stop"}]})
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()
        print("done", flush=True)

    def event(self, obj):
        self.wfile.write(b"data: " + json.dumps(obj).encode() + b"\n\n")
        self.wfile.flush()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--delay", type=float, default=0.05)
    parser.add_argument("--deltas", type=int, default=40)
    args = parser.parse_args()
    Handler.delay, Handler.deltas = args.delay, args.deltas
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"mock-sse listening on http://127.0.0.1:{args.port}/v1", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        sys.exit(0)


if __name__ == "__main__":
    main()
