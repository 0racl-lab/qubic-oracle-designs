#!/bin/bash
# Build qubic-cli with patches/qubic-cli on top of its core submodule patched with patches/qubic-core, then
# round-trip ContentRead and HttpRead queries: CLI query string -> query bytes -> read_content / read_http
# (patched oracle-machine, mock sources) -> reply bytes -> CLI reply text.
#
# Usage: check/cli.sh        Env: CLI_SHA (default c584c9f, whose core submodule is v1.316.0), OM_SHA
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
WORK=$ROOT/.cli
CLI_SHA=${CLI_SHA:-c584c9f}
OM_SHA=${OM_SHA:-72192da}
rm -rf "$WORK"; mkdir -p "$WORK"

echo "== qubic-cli @ $CLI_SHA (core submodule + patches/qubic-core, + patches/qubic-cli)"
git clone -q https://github.com/qubic/qubic-cli.git "$WORK/cli"
git -C "$WORK/cli" checkout -q "$CLI_SHA"
git -C "$WORK/cli" -c url."https://github.com/".insteadOf="git@github.com:" submodule update -q --init submodules/core
for p in "$ROOT"/patches/qubic-core/*.patch; do git -C "$WORK/cli/submodules/core" apply --whitespace=nowarn "$p"; done
for p in "$ROOT"/patches/qubic-cli/*.patch; do git -C "$WORK/cli" apply --whitespace=nowarn "$p"; done
cmake -S "$WORK/cli" -B "$WORK/cli/build" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$WORK/cli/build" -j"$(nproc)" >/dev/null
echo "   qubic-cli built"
O=$WORK/cli/build/CMakeFiles/qubic-cli.dir
${CXX:-g++} -std=c++20 -mavx2 -mrdrnd -w -I "$WORK/cli" -I "$WORK/cli/submodules" -I "$WORK/cli/submodules/core" \
  -I "$WORK/cli/submodules/core/src" check/cli_roundtrip.cpp "$WORK/cli/qpi_adapter.cpp" "$O/key_utils.cpp.o" \
  "$WORK/cli/build/libfourq-qubic.so" -Wl,-rpath,"$WORK/cli/build" -lpthread -o "$WORK/cli_rt"

echo "== oracle-machine @ $OM_SHA + patches/oracle-machine/"
git clone -q https://github.com/qubic/oracle-machine.git "$WORK/om"
git -C "$WORK/om" checkout -q "$OM_SHA"
for p in "$ROOT"/patches/oracle-machine/*.patch; do git -C "$WORK/om" apply --whitespace=nowarn "$p"; done

PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT
O=$WORK/om/oracles
python3 "$O/read_http/test/mock_sources.py" --port 19045 & PIDS+=($!)
python3 "$O/read_http/test/mock_sources.py" --port 19046 --alt & PIDS+=($!)
python3 "$O/read_content/test/mock_gateway.py" --port 18845 & PIDS+=($!)
sleep 1
python3 check/cli_roundtrip.py "$WORK/cli_rt" "$O" 2>/dev/null
