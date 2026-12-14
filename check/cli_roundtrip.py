#!/usr/bin/env python3
"""Round trip: queries parsed by the patched qubic-cli -> read_http / read_content services (mock sources)
-> replies formatted by qubic-cli. Usage: cli_roundtrip.py <cli_rt binary> <patched oracle-machine/oracles dir>
(mocks on 19045, 19046 --alt and 18845 must be running)."""
import datetime, hashlib, os, subprocess, sys, urllib.request

CLI, ORACLES = sys.argv[1], sys.argv[2]
for d in ("read_http", "read_content", "read_content/test"):
    sys.path.insert(0, os.path.join(ORACLES, d))
import read_http_service as H, read_content_service as C, mock_gateway as gw

os.environ.update(HTTP_READ_FRANKFURTER_HOSTS="http://127.0.0.1:19045,http://127.0.0.1:19046",
                  HTTP_READ_OPENMETEO_ARCHIVE_HOSTS="http://127.0.0.1:19045", HTTP_READ_ALLOW_LOCAL_HOSTS="1",
                  HTTP_READ_MIN_INTERVAL_MS="0", CONTENT_IPFS_GATEWAYS="", CONTENT_ARWEAVE_GATEWAYS="",
                  CONTENT_MIRRORS="http://127.0.0.1:18845/sha256/{sha256}", CONTENT_FETCH_TIMEOUT_S="5")
urllib.request.install_opener(urllib.request.build_opener(urllib.request.ProxyHandler({})))
CONFIG = {H: H.load_config(), C: C.load_config()}
TODAY = datetime.date(2024, 7, 1)
failures = 0


def cli(iface, qs, reply=None):
    r = subprocess.run([CLI, iface, qs] + ([reply.hex()] if reply else []), capture_output=True, text=True)
    return (bytes.fromhex(r.stdout.strip()) if r.returncode == 0 else None), r.stderr.strip().splitlines()


def case(what, iface, qs, svc, expect):
    global failures
    q, _ = cli(iface, qs)
    flags, reply = svc.handle_query(CONFIG[svc], q, TODAY) if svc is H else svc.handle_query(CONFIG[svc], q)
    _, lines = cli(iface, qs, reply)
    good = q is not None and flags == 0 and expect in lines[-1]
    failures += not good
    print(f"  [{'PASS' if good else 'FAIL'}] {what}: {lines[-1]}")


sha = hashlib.sha256(gw.LICENCE_DOC).hexdigest()
case("ECB EUR/USD", "http", "frankfurter,1,2024-01-02,rate,decimal:4,EUR,USD", H, "intValue = 10956")
case("ERA5 rainfall", "http", "openmeteo_ar,1,2024-06-01,value,decimal:1,51.5074,-0.1278,precipitation_sum", H, "intValue = 32")
case("text field", "HttpRead", "frankfurter,1,2024-01-02,date,text,EUR,USD", H, 'text = "2024-01-02"')
case("holiday", "http", "frankfurter,1,2024-01-01,rate,decimal:4,EUR,USD", H, "3 NO_DATA")
case("file size", "content", f"{sha},none,size", C, f"fileSize = {len(gw.LICENCE_DOC)}")
case("JSON field", "content", f"{sha},none,json:meta.licence,4096", C, "CC-BY-4.0")
case("byte range", "ContentRead", f"{sha},none,range:0:8", C, "dataLen = 8")
bad, _ = cli("http", "frankfurter,1,2024-02-30,rate,decimal:4,EUR,USD")
failures += bad is not None
print(f"  [{'PASS' if bad is None else 'FAIL'}] CLI rejects 30 February before sending anything")
print(f"CLI ROUND TRIP {'PASSED' if not failures else 'FAILED'} ({failures} failure(s))")
sys.exit(1 if failures else 0)
