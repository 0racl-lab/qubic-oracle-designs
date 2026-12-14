#!/usr/bin/env python3
"""Play the core node's side of the core <-> oracle-machine link: connect to an OM node, send one oracle
query frame, print the reply. Lets you test the OM node and its services without running core-lite
(which needs ~32 GB of RAM). The OM node only accepts connections from IPs in its QUBIC_NODES list.

  fake_core_node.py --om 10.77.0.20 http frankfurter 1 2024-01-02 rate decimal:6 EUR USD
  fake_core_node.py --om 10.77.0.20 content <sha256 hex> none json:meta.licence [--max 4096]

Frames (core's network_messages/header.h and oracle_core/core_om_network_messages.h):
  query  header 8B (size LE24 | type 190 | dejavu u32) | queryId u64 | interfaceIndex u32 | timeoutMs u32 | payload
  reply  header 8B (size LE24 | type 191 | dejavu)     | queryId u64 | errorFlags u16 | pad 6B | payload
"""

import argparse
import datetime
import os
import socket
import struct
import sys

HTTP_READ, CONTENT_READ = 9, 7
HTTP_CODES = ["SUCCESS", "BAD_QUERY", "SOURCE_UNSUPPORTED", "NO_DATA", "NOT_FINAL", "NO_FIELD", "TYPE_MISMATCH",
              "VALUE_TOO_LARGE"]
CONTENT_CODES = ["SUCCESS", "BAD_QUERY", "NOT_FOUND", "BAD_RANGE", "NOT_JSON", "NO_FIELD", "VALUE_TOO_LARGE"]


def http_query(source, endpoint, day, field, vtype, params):
    d = datetime.date.fromisoformat(day)
    stamp = (d.year << 46) | (d.month << 42) | (d.day << 37)
    if vtype.startswith("decimal:"):
        vt, dec = 1, int(vtype[8:])
    else:
        vt, dec = {"text": 2, "bool": 3}[vtype], 0
    raw = b"".join(p.encode().ljust(32, b"\0") for p in params).ljust(128, b"\0")
    return struct.pack("<32sQQ128s64sQQ", source.encode().ljust(32, b"\0"), int(endpoint), stamp, raw,
                       field.encode().ljust(64, b"\0"), vt, dec)


def content_query(sha_hex, locator, mode, max_size):
    kind, loc = 0, b""
    if locator.startswith("ipfs:"):
        kind, loc = 1, locator[5:].encode()
    elif locator.startswith("ar:"):
        kind, loc = 2, locator[3:].encode()
    offset = length = 0
    path = b""
    if mode == "size":
        m = 1
    elif mode.startswith("range:"):
        m = 2
        offset, length = (int(x) for x in mode[6:].split(":"))
    else:
        m, path = 3, mode[5:].encode()
    return struct.pack("<32sQQ64sQQQQ64s", bytes.fromhex(sha_hex), kind, len(loc), loc.ljust(64, b"\0"), max_size,
                       m, offset, length, path.ljust(64, b"\0"))


def ask(om_host, om_port, interface, payload, query_id=None, timeout_ms=30000):
    """Send one query frame, return (errorFlags, reply payload)."""
    query_id = query_id or int.from_bytes(os.urandom(6), "little")
    body = struct.pack("<QII", query_id, interface, timeout_ms) + payload
    size = 8 + len(body)
    frame = bytes([size & 0xFF, size >> 8 & 0xFF, size >> 16 & 0xFF, 190]) + os.urandom(4) + body
    with socket.create_connection((om_host, om_port), timeout=timeout_ms / 1000 + 10) as s:
        s.sendall(frame)
        while True:
            hdr = s.recv(8, socket.MSG_WAITALL)
            if len(hdr) < 8:
                raise ConnectionError("OM node closed the connection (is this IP in its QUBIC_NODES?)")
            n = hdr[0] | hdr[1] << 8 | hdr[2] << 16
            reply = s.recv(n - 8, socket.MSG_WAITALL)
            if hdr[3] != 191:
                continue
            qid, flags = struct.unpack("<QH", reply[:10])
            if qid == query_id:
                return flags, reply[16:]


def describe(interface, flags, payload):
    if flags:
        return f"abstained (oracle error flags 0x{flags:x})"
    if interface == HTTP_READ:
        code, vt, iv, tlen = struct.unpack("<QQqQ", payload[:32])
        name = HTTP_CODES[code] if code < len(HTTP_CODES) else "?"
        return (f"code {code} {name}, valueType {vt}, intValue {iv}"
                + (f", text {payload[32:32 + tlen].decode('utf-8', 'replace')!r}" if tlen else ""))
    code, size, dlen = struct.unpack("<QQQ", payload[:24])
    name = CONTENT_CODES[code] if code < len(CONTENT_CODES) else "?"
    data = payload[24:24 + dlen]
    shown = data.decode() if data.isascii() and data.decode().isprintable() else "0x" + data.hex()
    return f"code {code} {name}, fileSize {size}" + (f", data {shown}" if dlen else "")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--om", default="10.77.0.20")
    p.add_argument("--port", type=int, default=31841)
    p.add_argument("--timeout-ms", type=int, default=30000)
    sub = p.add_subparsers(dest="kind", required=True)
    h = sub.add_parser("http")
    for a in ("source", "endpoint", "day", "field", "vtype"):
        h.add_argument(a)
    h.add_argument("params", nargs="*")
    c = sub.add_parser("content")
    c.add_argument("sha256")
    c.add_argument("locator")
    c.add_argument("mode")
    c.add_argument("--max", type=int, default=1 << 20)
    a = p.parse_args()
    if a.kind == "http":
        iface, payload = HTTP_READ, http_query(a.source, a.endpoint, a.day, a.field, a.vtype, a.params)
    else:
        iface, payload = CONTENT_READ, content_query(a.sha256, a.locator, a.mode, a.max)
    flags, reply = ask(a.om, a.port, iface, payload, timeout_ms=a.timeout_ms)
    print(describe(iface, flags, reply))
    return 1 if flags else 0


if __name__ == "__main__":
    sys.exit(main())
