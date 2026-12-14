#!/bin/bash
# Check devkit/ against aio-qubic-dev-kit at its pinned core-lite and oracle-machine:
#   1. install.sh applies, and a second run changes nothing;
#   2. the patched core-lite interface registry compiles and initialises with 10 interfaces;
#   3. the merged compose config routes slots 7 and 9 to oracle-content and oracle-http (if docker compose exists);
#   4. end to end without core-lite (it needs ~32 GB of RAM): the kit's patched oracle-machine node is built
#      natively, and devkit/test/fake_core_node.py sends HttpRead and ContentRead queries through it to the
#      read_http and read_content services and their mock sources;
#   5. install.sh --revert leaves both submodules clean.
# Needs: git, g++, cmake, libcurl4-openssl-dev, libyaml-cpp-dev, python3.  Env: KIT_SHA (default d3d900d)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
WORK=$ROOT/.devkit
KIT_SHA=${KIT_SHA:-d3d900d}
KIT=$WORK/kit
rm -rf "$WORK"; mkdir -p "$WORK"

echo "== aio-qubic-dev-kit @ $KIT_SHA"
git clone -q https://github.com/double-k-3033/aio-qubic-dev-kit.git "$KIT"
git -C "$KIT" checkout -q "$KIT_SHA"
git -C "$KIT" submodule update -q --init core-lite oracle-machine
git -C "$KIT/oracle-machine" submodule update -q --init --recursive

echo "== install (twice: the second run must change nothing)"
devkit/install.sh "$KIT" | sed -n '/^==/p;/applied/p;/added/p;/COMPOSE/p'
second=$(devkit/install.sh "$KIT")
grep -q "already applied (4 patches)" <<<"$second" && ! grep -q "   applied " <<<"$second" \
  || { echo "second install run was not a no-op"; echo "$second"; exit 1; }
echo "   second run: no changes"

C=$KIT/core-lite
${CXX:-g++} -std=c++20 -mavx2 -mrdrnd -w -I "$C" -I "$C/src" -I "$C/lib/platform_common" -I "$C/lib/platform_os" \
  check/devkit_registry.cpp -o "$WORK/registry"
"$WORK/registry"

if docker compose version >/dev/null 2>&1; then
  (cd "$KIT" && COMPOSE_PROFILES=oracle docker compose config) | python3 -c '
import sys, yaml
c = yaml.safe_load(sys.stdin)["services"]
e = c["oracle-machine"]["environment"]
assert e["READ_CONTENT_SERVICE_HOST"] == "oracle-content" and e["READ_HTTP_SERVICE_HOST"] == "oracle-http", e
assert c["oracle-http"]["command"][0] == "read_http_service" and c["oracle-content"]["command"][0] == "read_content_service"
print("   compose: slots 7 and 9 routed to oracle-content and oracle-http")'
else
  echo "   docker compose not installed: compose merge not checked"
fi

echo "== end to end: fake core node -> oracle_machine_node -> read_http / read_content -> mock sources"
cmake -S "$KIT/oracle-machine" -B "$WORK/om-build" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$WORK/om-build" -j"$(nproc)" --target oracle_machine_node >/dev/null
O=$KIT/oracle-machine/oracles
PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT
python3 "$O/read_http/test/mock_sources.py" --port 19045 & PIDS+=($!)
python3 "$O/read_http/test/mock_sources.py" --port 19046 --alt & PIDS+=($!)
python3 "$O/read_content/test/mock_gateway.py" --port 18845 & PIDS+=($!)
READ_HTTP_SERVICE_PORT=31852 HTTP_READ_ALLOW_LOCAL_HOSTS=1 \
  HTTP_READ_FRANKFURTER_HOSTS=http://127.0.0.1:19045,http://127.0.0.1:19046 \
  HTTP_READ_OPENMETEO_ARCHIVE_HOSTS=http://127.0.0.1:19045 \
  python3 "$O/read_http/read_http_service.py" >"$WORK/read_http.log" 2>&1 & PIDS+=($!)
READ_CONTENT_SERVICE_PORT=31850 CONTENT_MIRRORS='http://127.0.0.1:18845/sha256/{sha256}' \
  python3 "$O/read_content/read_content_service.py" >"$WORK/read_content.log" 2>&1 & PIDS+=($!)
sleep 1
OM_SERVER_PORT=31841 QUBIC_NODES=127.0.0.1 READ_HTTP_SERVICE_HOST=127.0.0.1 READ_HTTP_SERVICE_PORT=31852 \
  READ_CONTENT_SERVICE_HOST=127.0.0.1 READ_CONTENT_SERVICE_PORT=31850 \
  "$WORK/om-build/bin/oracle_machine_node" >"$WORK/om.log" 2>&1 & PIDS+=($!)
sleep 3
SHA=$(python3 -c "import sys, hashlib; sys.path.insert(0, '$O/read_content/test'); import mock_gateway as g; print(hashlib.sha256(g.LICENCE_DOC).hexdigest())")
F="python3 devkit/test/fake_core_node.py --om 127.0.0.1 --timeout-ms 15000"
fails=0
expect() {  # expect <what> <substring> <args...>
  local what=$1 want=$2; shift 2
  local got; got=$($F "$@" 2>&1 || true)
  if [[ "$got" == *"$want"* ]]; then echo "   [PASS] $what: $got"; else echo "   [FAIL] $what: $got"; fails=$((fails+1)); fi
}
expect "ECB EUR/USD (HttpRead, slot 9)" "intValue 1095600" http frankfurter 1 2024-01-02 rate decimal:6 EUR USD
expect "ERA5 rainfall" "intValue 32" http openmeteo_ar 1 2024-06-01 value decimal:1 51.5074 -0.1278 precipitation_sum
expect "ECB holiday" "NO_DATA" http frankfurter 1 2024-01-01 rate decimal:6 EUR USD
expect "day not closed" "NOT_FINAL" http frankfurter 1 2099-01-02 rate decimal:6 EUR USD
expect "JSON field (ContentRead, slot 7)" 'data "CC-BY-4.0"' content "$SHA" none json:meta.licence
expect "file size" "fileSize 880" content "$SHA" none size
[ "$fails" = 0 ] || { echo "-- om.log"; tail -20 "$WORK/om.log"; exit 1; }

echo "== revert"
devkit/install.sh "$KIT" --revert | sed -n '/reverted/p'
for d in core-lite oracle-machine; do
  [ -z "$(git -C "$KIT/$d" status --porcelain)" ] || { echo "$d not clean after --revert"; git -C "$KIT/$d" status --short; exit 1; }
done
[ ! -e "$KIT/docker-compose.oracles.yml" ] && [ ! -e "$KIT/docker/oracle-machine/Dockerfile" ] && ! grep -q oracles.yml "$KIT/.env"
echo "   core-lite and oracle-machine clean; override, Dockerfile and COMPOSE_FILE removed"
echo "== devkit checks passed"
